import Foundation
import Security
import TDLibFramework
import UIKit

/// Owns a single TDLib client and manages the Telegram authorization lifecycle.
/// The TDLib database encryption key is stored in the iOS Keychain.
final class TelegramAuthManager: ObservableObject {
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
    @Published var authErrorMessage: String?

    private let stateLock = NSLock()
    private var clientId: Int32?
    private var isReceiveLoopActive = false
    private let receiveQueue = DispatchQueue(label: "com.medvault.tdlib.receive", qos: .userInitiated)

    private var callbacks: [String: ([String: Any]) -> Void] = [:]
    private var updateObservers: [UUID: ([String: Any]) -> Void] = [:]
    private var pendingRequests: [([String: Any], ([String: Any]) -> Void)] = []

    private init() {}

    // MARK: - Credentials

    private static func loadTelegramAPIID() -> Int {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "TelegramAPIID") else {
            return 0
        }
        if let intVal = raw as? Int {
            return intVal
        }
        if let numVal = raw as? NSNumber {
            return numVal.intValue
        }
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
        stateLock.lock()
        if let existingClient = clientId {
            stateLock.unlock()
            if case .failed = state {
                sendRaw(clientId: existingClient, payload: ["@type": "getAuthorizationState"])
            }
            return
        }

        let apiId = Self.loadTelegramAPIID()
        let apiHash = Self.loadTelegramAPIHash()
        guard apiId > 0, !apiHash.isEmpty else {
            stateLock.unlock()
            publishState(.failed("Telegram API credentials are missing from this build."))
            return
        }

        let newClientId = td_create_client_id()
        clientId = newClientId
        isReceiveLoopActive = true
        stateLock.unlock()

        publishError(nil)
        publishState(.starting)
        configureLogVerbosity()
        startReceiveLoop()

        // Trigger WaitTdlibParameters by querying authorization state.
        sendRaw(clientId: newClientId, payload: ["@type": "getAuthorizationState"])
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
            publishError("Enter the Telegram login code.")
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
            publishError("Enter your Telegram two-step verification password.")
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
        sendAuthRequest(["@type": "logOut"])
    }

    @discardableResult
    func addUpdateObserver(_ observer: @escaping ([String: Any]) -> Void) -> UUID {
        let token = UUID()
        stateLock.lock()
        updateObservers[token] = observer
        stateLock.unlock()
        return token
    }

    func removeUpdateObserver(_ token: UUID) {
        stateLock.lock()
        updateObservers.removeValue(forKey: token)
        stateLock.unlock()
    }

    /// Sends non-authentication TDLib requests once authorized (queues while connecting).
    func sendRequest(_ request: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        stateLock.lock()
        let activeClientId = clientId
        let isReady = state.isReady
        if let activeClientId, isReady {
            stateLock.unlock()
            sendWithCallback(clientId: activeClientId, payload: request, completion: completion)
            return
        }

        switch state {
        case .starting, .waitingForPhone, .waitingForCode, .waitingForPassword:
            pendingRequests.append((request, completion))
            stateLock.unlock()
        case .failed(let message):
            stateLock.unlock()
            completion(["@type": "error", "code": 503, "message": message])
        case .closed:
            stateLock.unlock()
            completion(["@type": "error", "code": 503, "message": "Library connection is closed."])
        case .ready:
            stateLock.unlock()
            completion(["@type": "error", "code": 503, "message": "Library connection is not ready."])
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
                self.stateLock.lock()
                let active = self.isReceiveLoopActive
                self.stateLock.unlock()
                if !active { break }

                guard let rawPointer = td_receive(1.0) else {
                    continue
                }
                let jsonString = String(cString: rawPointer)
                guard let object = Self.jsonObject(from: jsonString) else {
                    continue
                }
                self.handleIncomingObject(object)
            }
        }
    }

    private func handleIncomingObject(_ object: [String: Any]) {
        if let extra = object["@extra"] as? String {
            stateLock.lock()
            let callback = callbacks.removeValue(forKey: extra)
            stateLock.unlock()
            callback?(object)
        }

        stateLock.lock()
        let observers = Array(updateObservers.values)
        stateLock.unlock()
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
            sendTdlibParameters()
        case "authorizationStateWaitPhoneNumber":
            publishState(.waitingForPhone)
        case "authorizationStateWaitCode":
            publishState(.waitingForCode)
        case "authorizationStateWaitPassword":
            publishState(.waitingForPassword)
        case "authorizationStateReady":
            fetchCurrentUserAndMarkReady()
        case "authorizationStateLoggingOut", "authorizationStateClosing":
            publishState(.starting)
        case "authorizationStateClosed":
            stateLock.lock()
            clientId = nil
            isReceiveLoopActive = false
            stateLock.unlock()
            publishState(.closed)
        default:
            break
        }
    }

    private func sendTdlibParameters() {
        let apiId = Self.loadTelegramAPIID()
        let apiHash = Self.loadTelegramAPIHash()
        let (dbPath, filesPath) = tdlibDirectories()
        let keyBase64 = databaseEncryptionKey().base64EncodedString()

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

        sendAuthRequest(parameters)
    }

    private func fetchCurrentUserAndMarkReady() {
        stateLock.lock()
        guard let activeClientId = clientId else {
            stateLock.unlock()
            return
        }
        stateLock.unlock()

        sendWithCallback(clientId: activeClientId, payload: ["@type": "getMe"]) { [weak self] response in
            guard let self else { return }
            if (response["@type"] as? String) == "error" {
                let message = response["message"] as? String ?? "Failed to verify Telegram user."
                self.publishState(.failed(message))
                return
            }
            let userId = (response["id"] as? NSNumber)?.int64Value ?? 0
            self.publishState(.ready(userId: userId))
            self.drainPendingRequests()
        }
    }

    private func drainPendingRequests() {
        stateLock.lock()
        guard let activeClientId = clientId, state.isReady else {
            stateLock.unlock()
            return
        }
        let queued = pendingRequests
        pendingRequests.removeAll()
        stateLock.unlock()

        for (request, completion) in queued {
            sendWithCallback(clientId: activeClientId, payload: request, completion: completion)
        }
    }

    private func sendAuthInputRequest(_ payload: [String: Any]) {
        stateLock.lock()
        guard let activeClientId = clientId else {
            stateLock.unlock()
            publishState(.failed("Telegram client is not running."))
            return
        }
        stateLock.unlock()

        sendWithCallback(clientId: activeClientId, payload: payload) { [weak self] response in
            if (response["@type"] as? String) == "error" {
                let message = response["message"] as? String ?? "Telegram request failed."
                self?.publishError(message)
            }
        }
    }

    private func sendAuthRequest(_ payload: [String: Any]) {
        stateLock.lock()
        guard let activeClientId = clientId else {
            stateLock.unlock()
            publishState(.failed("Telegram client is not running."))
            return
        }
        stateLock.unlock()

        sendWithCallback(clientId: activeClientId, payload: payload) { [weak self] response in
            if (response["@type"] as? String) == "error" {
                let message = response["message"] as? String ?? "Telegram request failed."
                self?.publishState(.failed(message))
            }
        }
    }

    private func sendWithCallback(
        clientId: Int32,
        payload: [String: Any],
        completion: @escaping ([String: Any]) -> Void
    ) {
        let extra = UUID().uuidString
        var mutablePayload = payload
        mutablePayload["@extra"] = extra

        stateLock.lock()
        callbacks[extra] = completion
        stateLock.unlock()

        sendRaw(clientId: clientId, payload: mutablePayload)
    }

    private func sendRaw(clientId: Int32, payload: [String: Any]) {
        guard let json = Self.jsonString(from: payload) else { return }
        td_send(clientId, json)
    }

    private func publishState(_ newState: AuthState) {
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

    private func databaseEncryptionKey() -> Data {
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
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data,
           data.count == 32 {
            return data
        }

        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let newKey = Data(bytes)

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: newKey,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemDelete(addQuery as CFDictionary)
        SecItemAdd(addQuery as CFDictionary, nil)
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
