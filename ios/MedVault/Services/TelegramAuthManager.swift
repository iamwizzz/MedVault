import Foundation
import OSLog
import Security
import TDLibFramework
import UIKit

/// Opaque handle for cancelling an in-flight TDLib request on the client side.
/// Note: TDLib's `td_send` JSON interface does not support server-side cancellation
/// of arbitrary RPCs (only `cancelDownloadFile` for file transfers). Cancelling a
/// handle removes its callback immediately, invokes completion once with code 499,
/// and guarantees any late TDLib response is ignored without side effects.
final class TDLibRequestHandle: @unchecked Sendable {
    let id: String
    private weak var manager: TelegramAuthManager?
    private let cancelAction: (() -> Void)?

    init(id: String, manager: TelegramAuthManager) {
        self.id = id
        self.manager = manager
        self.cancelAction = nil
    }

    init(id: String, onCancel: @escaping () -> Void) {
        self.id = id
        self.manager = nil
        self.cancelAction = onCancel
    }

    func cancel() {
        if let cancelAction {
            cancelAction()
        } else {
            manager?.cancelRequest(id: id)
        }
    }
}

protocol TDLibClientProtocol: AnyObject {
    @discardableResult
    func sendRequest(
        _ request: [String: Any],
        timeoutSeconds: TimeInterval,
        completion: @escaping ([String: Any]) -> Void
    ) -> TDLibRequestHandle?
}

/// Owns a single TDLib client and manages the authorization lifecycle.
/// All internal state is serialized on `syncQueue`; `@Published` properties are
/// dispatched to `DispatchQueue.main` for SwiftUI observation.
final class TelegramAuthManager: ObservableObject, TDLibClientProtocol {
    enum AuthState: Equatable {
        case starting
        case waitingForPhone
        case waitingForCode
        case waitingForPassword
        case ready(userId: Int64)
        case failed(String)
        case closed

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }
    }

    static let shared = TelegramAuthManager()

    @Published private(set) var state: AuthState = .closed
    @Published private(set) var chatFolders: [TelegramChatFolderInfo] = []
    @Published var authErrorMessage: String?

    private static let logger = Logger(subsystem: "com.medvault.app", category: "tdlib-auth")
    private let syncQueue = DispatchQueue(label: "com.medvault.tdlib.auth.sync")
    private let receiveQueue = DispatchQueue(label: "com.medvault.tdlib.receive", qos: .userInitiated)

    private var internalState: AuthState = .closed
    private var internalChatFolders: [TelegramChatFolderInfo] = []
    private let foldersLock = NSLock()
    private var internalChatsById: [Int64: [String: Any]] = [:]
    private var internalSupergroupsById: [Int64: [String: Any]] = [:]
    private let metadataCacheLock = NSLock()
    private var clientId: Int32?
    private var isReceiveLoopActive = false

    func currentChatFolders() -> [TelegramChatFolderInfo] {
        foldersLock.lock()
        defer { foldersLock.unlock() }
        return internalChatFolders
    }

    func cachedChat(id: Int64) -> [String: Any]? {
        metadataCacheLock.lock()
        defer { metadataCacheLock.unlock() }
        return internalChatsById[id]
    }

    func cachedSupergroup(id: Int64) -> [String: Any]? {
        metadataCacheLock.lock()
        defer { metadataCacheLock.unlock() }
        return internalSupergroupsById[id]
    }

    private struct InflightEntry {
        let completion: ([String: Any]) -> Void
        let timeoutWorkItem: DispatchWorkItem
    }

    private var callbacks: [String: InflightEntry] = [:]
    private var updateObservers: [UUID: ([String: Any]) -> Void] = [:]
    private var pendingRequests: [(id: String, request: [String: Any], timeoutSeconds: TimeInterval, completion: ([String: Any]) -> Void)] = []

    private init() {}

    // MARK: - Credentials

    private static func loadTelegramAPIID() -> Int {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "TelegramAPIID") else {
            return 0
        }
        if let intVal = raw as? Int { return intVal }
        if let numVal = raw as? NSNumber { return numVal.intValue }
        if let strVal = raw as? String {
            return Int(strVal.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        }
        return 0
    }

    private static func loadTelegramAPIHash() -> String {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "TelegramAPIHash") as? String else {
            return ""
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "your_telegram_api_hash_here" || trimmed.hasPrefix("$(") {
            return ""
        }
        return trimmed
    }

    // MARK: - Lifecycle

    func startIfNeeded() {
        syncQueue.async { [weak self] in
            guard let self else { return }
            if let existingClient = self.clientId {
                if case .failed = self.internalState {
                    self.sendRaw(clientId: existingClient, payload: ["@type": "getAuthorizationState"])
                }
                return
            }

            let apiId = Self.loadTelegramAPIID()
            let apiHash = Self.loadTelegramAPIHash()
            guard apiId > 0, !apiHash.isEmpty else {
                self.transitionState(.failed("Content API credentials are missing from this build."))
                return
            }

            let newClientId = td_create_client_id()
            self.clientId = newClientId
            self.isReceiveLoopActive = true
            self.transitionState(.starting)
            self.configureLogVerbosity()
            self.startReceiveLoop()

            self.sendRaw(clientId: newClientId, payload: ["@type": "getAuthorizationState"])
        }
    }

    func submitPhoneNumber(_ phoneNumber: String) {
        let normalized = phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^\+[1-9][0-9]{7,14}$"#
        guard normalized.range(of: pattern, options: .regularExpression) != nil else {
            publishError("Enter a valid phone number with country code, e.g. +919876543210.")
            return
        }
        publishError(nil)
        sendAuthInputRequest([
            "@type": "setAuthenticationPhoneNumber",
            "phone_number": normalized
        ])
    }

    func submitCode(_ code: String) {
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            publishError("Enter the login code.")
            return
        }
        publishError(nil)
        sendAuthInputRequest([
            "@type": "checkAuthenticationCode",
            "code": normalized
        ])
    }

    func submitPassword(_ password: String) {
        guard !password.isEmpty else {
            publishError("Enter your two-step verification password.")
            return
        }
        publishError(nil)
        sendAuthInputRequest([
            "@type": "checkAuthenticationPassword",
            "password": password
        ])
    }

    func logOut() {
        publishError(nil)
        syncQueue.async { [weak self] in
            guard let self, let activeClientId = self.clientId else {
                self?.transitionState(.closed)
                return
            }
            _ = self.sendWithCallbackOnSyncQueue(clientId: activeClientId, payload: ["@type": "logOut"], timeoutSeconds: 15) { [weak self] response in
                if (response["@type"] as? String) == "error" {
                    let message = response["message"] as? String ?? "Account request failed."
                    self?.syncQueue.async {
                        self?.transitionState(.failed(message))
                    }
                }
            }
        }
    }

    @discardableResult
    func addUpdateObserver(_ observer: @escaping ([String: Any]) -> Void) -> UUID {
        let token = UUID()
        syncQueue.async { [weak self] in
            self?.updateObservers[token] = observer
        }
        return token
    }

    func removeUpdateObserver(_ token: UUID) {
        syncQueue.async { [weak self] in
            self?.updateObservers.removeValue(forKey: token)
        }
    }

    /// Sends non-authentication TDLib requests once authorized (queues while connecting).
    @discardableResult
    func sendRequest(
        _ request: [String: Any],
        timeoutSeconds: TimeInterval = 20,
        completion: @escaping ([String: Any]) -> Void
    ) -> TDLibRequestHandle? {
        let requestId = UUID().uuidString
        let handle = TDLibRequestHandle(id: requestId, manager: self)

        syncQueue.async { [weak self] in
            guard let self else {
                completion(["@type": "error", "code": 503, "message": "Library client deallocated."])
                return
            }
            if let activeClientId = self.clientId, self.internalState.isReady {
                self.sendWithCallbackOnSyncQueue(
                    extraId: requestId,
                    clientId: activeClientId,
                    payload: request,
                    timeoutSeconds: timeoutSeconds,
                    completion: completion
                )
                return
            }

            switch self.internalState {
            case .starting, .waitingForPhone, .waitingForCode, .waitingForPassword:
                if self.pendingRequests.count >= 64 {
                    let dropped = self.pendingRequests.removeFirst()
                    dropped.completion(["@type": "error", "code": 503, "message": "Too many pending requests while connecting."])
                }
                self.pendingRequests.append((requestId, request, timeoutSeconds, completion))
            case .failed(let message):
                completion(["@type": "error", "code": 503, "message": message])
            case .closed:
                completion(["@type": "error", "code": 503, "message": "Library connection is closed."])
            case .ready:
                completion(["@type": "error", "code": 503, "message": "Library connection is not ready."])
            }
        }
        return handle
    }

    func cancelRequest(id: String) {
        syncQueue.async { [weak self] in
            guard let self else { return }
            if let idx = self.pendingRequests.firstIndex(where: { $0.id == id }) {
                let removed = self.pendingRequests.remove(at: idx)
                removed.completion(["@type": "error", "code": 499, "message": "Request cancelled."])
                return
            }
            if let entry = self.callbacks.removeValue(forKey: id) {
                entry.timeoutWorkItem.cancel()
                entry.completion(["@type": "error", "code": 499, "message": "Request cancelled."])
            }
        }
    }

    // MARK: - Internal TDLib Loop

    private func configureLogVerbosity() {
        let request: [String: Any] = [
            "@type": "setLogVerbosityLevel",
            "new_verbosity_level": 1
        ]
        if let json = Self.jsonString(from: request) {
            _ = td_execute(json)
        }
    }

    private func startReceiveLoop() {
        receiveQueue.async { [weak self] in
            while let self {
                let active = self.syncQueue.sync { self.isReceiveLoopActive }
                if !active { break }

                guard let rawPointer = td_receive(1.0) else {
                    continue
                }
                let jsonString = String(cString: rawPointer)
                guard let object = Self.jsonObject(from: jsonString) else {
                    continue
                }
                self.syncQueue.async {
                    self.handleIncomingObjectOnSyncQueue(object)
                }
            }
        }
    }

    private func handleIncomingObjectOnSyncQueue(_ object: [String: Any]) {
        // If @extra is not in `callbacks` (already timed out or cancelled), ignore it safely.
        if let extra = object["@extra"] as? String,
           let entry = callbacks.removeValue(forKey: extra) {
            entry.timeoutWorkItem.cancel()
            entry.completion(object)
        }

        if let typeName = object["@type"] as? String {
            switch typeName {
            case "updateNewChat":
                if let chat = object["chat"] as? [String: Any],
                   let chatId = (chat["id"] as? NSNumber)?.int64Value {
                    metadataCacheLock.lock()
                    internalChatsById[chatId] = chat
                    metadataCacheLock.unlock()
                }
            case "updateChatTitle":
                if let chatId = (object["chat_id"] as? NSNumber)?.int64Value,
                   let title = object["title"] as? String {
                    metadataCacheLock.lock()
                    if var existing = internalChatsById[chatId] {
                        existing["title"] = title
                        internalChatsById[chatId] = existing
                    }
                    metadataCacheLock.unlock()
                }
            case "updateSupergroup":
                if let sg = object["supergroup"] as? [String: Any],
                   let sgId = (sg["id"] as? NSNumber)?.int64Value {
                    metadataCacheLock.lock()
                    internalSupergroupsById[sgId] = sg
                    metadataCacheLock.unlock()
                }
            case "updateFile":
                if let file = object["file"] as? [String: Any] {
                    TelegramTdLibGuard.shared.recordTransferUpdate(file)
                }
            case "updateChatFolders":
                if let rawFolders = object["chat_folders"] as? [[String: Any]] {
                    let parsed = rawFolders.compactMap { TelegramLibraryRepository.parseChatFolderInfo($0) }
                    foldersLock.lock()
                    internalChatFolders = parsed
                    foldersLock.unlock()
                    DispatchQueue.main.async {
                        self.chatFolders = parsed
                    }
                }
            default:
                break
            }
        }

        let observers = Array(updateObservers.values)
        for observer in observers {
            observer(object)
        }

        guard (object["@type"] as? String) == "updateAuthorizationState",
              let authState = object["authorization_state"] as? [String: Any],
              let authType = authState["@type"] as? String else {
            return
        }

        switch authType {
        case "authorizationStateWaitTdlibParameters":
            sendTdlibParametersOnSyncQueue()
        case "authorizationStateWaitPhoneNumber":
            transitionState(.waitingForPhone)
        case "authorizationStateWaitCode":
            transitionState(.waitingForCode)
        case "authorizationStateWaitPassword":
            transitionState(.waitingForPassword)
        case "authorizationStateReady":
            fetchCurrentUserAndMarkReadyOnSyncQueue()
        case "authorizationStateLoggingOut", "authorizationStateClosing":
            transitionState(.starting)
        case "authorizationStateClosed":
            clientId = nil
            isReceiveLoopActive = false
            foldersLock.lock()
            internalChatFolders = []
            foldersLock.unlock()
            metadataCacheLock.lock()
            internalChatsById.removeAll()
            internalSupergroupsById.removeAll()
            metadataCacheLock.unlock()
            DispatchQueue.main.async {
                self.chatFolders = []
            }
            failPendingAndCallbacksOnSyncQueue(code: 503, message: "Library connection is closed.")
            transitionState(.closed)
        default:
            break
        }
    }

    private func sendTdlibParametersOnSyncQueue() {
        guard let activeClientId = clientId else { return }
        let apiId = Self.loadTelegramAPIID()
        let apiHash = Self.loadTelegramAPIHash()
        let (dbPath, filesPath) = tdlibDirectories()
        let keyData: Data
        do {
            keyData = try databaseEncryptionKey()
        } catch {
            transitionState(.failed(error.localizedDescription))
            return
        }
        let keyBase64 = keyData.base64EncodedString()

        let deviceModel = UIDevice.current.model
        let systemVersion = UIDevice.current.systemVersion
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"

        let parameters: [String: Any] = [
            "@type": "setTdlibParameters",
            "use_test_dc": false,
            "database_directory": dbPath,
            "files_directory": filesPath,
            "database_encryption_key": keyBase64,
            "use_file_database": true,
            "use_chat_info_database": true,
            "use_message_database": true,
            "use_secret_chats": false,
            "api_id": apiId,
            "api_hash": apiHash,
            "system_language_code": Locale.preferredLanguages.first ?? "en",
            "device_model": deviceModel.isEmpty ? "iPhone" : deviceModel,
            "system_version": systemVersion.isEmpty ? "iOS" : systemVersion,
            "application_version": appVersion
        ]

        _ = sendWithCallbackOnSyncQueue(clientId: activeClientId, payload: parameters, timeoutSeconds: 20) { [weak self] response in
            if (response["@type"] as? String) == "error" {
                let message = response["message"] as? String ?? "Account setup failed."
                self?.syncQueue.async {
                    self?.transitionState(.failed(message))
                }
            }
        }
    }

    private func fetchCurrentUserAndMarkReadyOnSyncQueue() {
        guard let activeClientId = clientId else { return }

        _ = sendWithCallbackOnSyncQueue(clientId: activeClientId, payload: ["@type": "getMe"], timeoutSeconds: 15) { [weak self] response in
            guard let self else { return }
            self.syncQueue.async {
                if (response["@type"] as? String) == "error" {
                    let message = response["message"] as? String ?? "Failed to verify account."
                    self.failPendingAndCallbacksOnSyncQueue(code: 503, message: message)
                    self.transitionState(.failed(message))
                    return
                }
                let userId = (response["id"] as? NSNumber)?.int64Value ?? 0
                self.transitionState(.ready(userId: userId))
                self.drainPendingRequestsOnSyncQueue()
            }
        }
    }

    private func drainPendingRequestsOnSyncQueue() {
        guard let activeClientId = clientId, internalState.isReady else { return }
        let queued = pendingRequests
        pendingRequests.removeAll()

        for item in queued {
            sendWithCallbackOnSyncQueue(
                extraId: item.id,
                clientId: activeClientId,
                payload: item.request,
                timeoutSeconds: item.timeoutSeconds,
                completion: item.completion
            )
        }
    }

    private func failPendingAndCallbacksOnSyncQueue(code: Int, message: String) {
        let errorPayload: [String: Any] = ["@type": "error", "code": code, "message": message]
        let queued = pendingRequests
        pendingRequests.removeAll()
        for item in queued {
            item.completion(errorPayload)
        }
        let inflight = callbacks
        callbacks.removeAll()
        for (_, entry) in inflight {
            entry.timeoutWorkItem.cancel()
            entry.completion(errorPayload)
        }
    }

    private func sendAuthInputRequest(_ payload: [String: Any]) {
        syncQueue.async { [weak self] in
            guard let self else { return }
            guard let activeClientId = self.clientId else {
                self.transitionState(.failed("Library client is not running."))
                return
            }
            _ = self.sendWithCallbackOnSyncQueue(clientId: activeClientId, payload: payload, timeoutSeconds: 20) { [weak self] response in
                if (response["@type"] as? String) == "error" {
                    let code = (response["code"] as? NSNumber)?.intValue ?? -1
                    let rawMsg = response["message"] as? String ?? "Account request failed."
                    if code == 429 || rawMsg.uppercased().contains("FLOOD_WAIT") {
                        let digits = rawMsg.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
                        let secs = max(Int(digits) ?? 5, 1)
                        self?.publishError("Too many attempts. Please wait \(secs)s and try again.")
                    } else {
                        self?.publishError(rawMsg)
                    }
                }
            }
        }
    }

    @discardableResult
    private func sendWithCallbackOnSyncQueue(
        extraId: String = UUID().uuidString,
        clientId: Int32,
        payload: [String: Any],
        timeoutSeconds: TimeInterval,
        completion: @escaping ([String: Any]) -> Void
    ) -> String {
        var mutablePayload = payload
        mutablePayload["@extra"] = extraId

        let lock = NSLock()
        var completed = false
        let exactOnceCompletion: ([String: Any]) -> Void = { response in
            lock.lock()
            guard !completed else {
                lock.unlock()
                return
            }
            completed = true
            lock.unlock()
            completion(response)
        }

        let requestType = payload["@type"] as? String ?? "unknown"
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if let timedOut = self.callbacks.removeValue(forKey: extraId) {
                Self.logger.error("TDLib RPC timed out type=\(requestType, privacy: .public) after=\(timeoutSeconds, privacy: .public)s")
                timedOut.completion(["@type": "error", "code": 408, "message": "Request timed out."])
            }
        }

        callbacks[extraId] = InflightEntry(completion: exactOnceCompletion, timeoutWorkItem: workItem)
        sendRaw(clientId: clientId, payload: mutablePayload)
        syncQueue.asyncAfter(deadline: .now() + timeoutSeconds, execute: workItem)
        return extraId
    }

    private func sendRaw(clientId: Int32, payload: [String: Any]) {
        guard let json = Self.jsonString(from: payload) else { return }
        td_send(clientId, json)
    }

    private func transitionState(_ newState: AuthState) {
        internalState = newState
        DispatchQueue.main.async {
            self.authErrorMessage = nil
            self.state = newState
        }
    }

    private func publishError(_ message: String?) {
        DispatchQueue.main.async {
            self.authErrorMessage = message
        }
    }

    // MARK: - Storage & Keychain

    private func tdlibDirectories() -> (String, String) {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let root = baseURL.appendingPathComponent("MedVaultTDLib", isDirectory: true)
        let dbURL = root.appendingPathComponent("db", isDirectory: true)
        let filesURL = root.appendingPathComponent("files", isDirectory: true)
        try? FileManager.default.createDirectory(at: dbURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: filesURL, withIntermediateDirectories: true)
        return (dbURL.path, filesURL.path)
    }

    enum KeychainKeyError: LocalizedError {
        case readFailed(OSStatus)
        case invalidStoredKey
        case randomGenerationFailed(OSStatus)
        case writeFailed(OSStatus)

        var errorDescription: String? {
            switch self {
            case .readFailed(let status):
                return "Unable to unlock secure storage (code \(status)). Please unlock your device and retry."
            case .invalidStoredKey:
                return "Secure database key is corrupted. Existing library data was preserved."
            case .randomGenerationFailed(let status):
                return "Secure random key generation failed (code \(status))."
            case .writeFailed(let status):
                return "Unable to save secure database key (code \(status))."
            }
        }
    }

    private func databaseEncryptionKey() throws -> Data {
        let service = "com.medvault.app.tdlib"
        let account = "database_encryption_key"

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let readStatus = SecItemCopyMatching(query as CFDictionary, &result)
        if readStatus == errSecSuccess {
            guard let data = result as? Data, data.count == 32 else {
                throw KeychainKeyError.invalidStoredKey
            }
            return data
        }

        // Never overwrite or rotate the key on transient errors (e.g. device locked).
        guard readStatus == errSecItemNotFound else {
            throw KeychainKeyError.readFailed(readStatus)
        }

        var bytes = [UInt8](repeating: 0, count: 32)
        let randStatus = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard randStatus == errSecSuccess else {
            throw KeychainKeyError.randomGenerationFailed(randStatus)
        }
        let newKey = Data(bytes)

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: newKey,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if addStatus == errSecDuplicateItem {
            var retryResult: AnyObject?
            let retryStatus = SecItemCopyMatching(query as CFDictionary, &retryResult)
            if retryStatus == errSecSuccess, let existing = retryResult as? Data, existing.count == 32 {
                return existing
            }
            throw KeychainKeyError.readFailed(retryStatus)
        }
        guard addStatus == errSecSuccess else {
            throw KeychainKeyError.writeFailed(addStatus)
        }
        return newKey
    }

    // MARK: - JSON Helpers

    private static func jsonString(from dict: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(dict),
              let data = try? JSONSerialization.data(withJSONObject: dict) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func jsonObject(from string: String) -> [String: Any]? {
        guard let data = string.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }
}
