import Foundation
import Security
import SwiftUI
import UIKit

@MainActor
final class TelegramService: ObservableObject {
    enum State: Equatable {
        case idle
        case starting
        case waitingForPhone
        case waitingForCode
        case waitingForPassword
        case ready
        case failed(String)

        var label: String {
            switch self {
            case .idle: return "Not connected"
            case .starting: return "Starting Telegram…"
            case .waitingForPhone: return "Enter your Telegram phone number"
            case .waitingForCode: return "Enter the Telegram login code"
            case .waitingForPassword: return "Enter your two-step verification password"
            case .ready: return "Telegram connected"
            case .failed(let message): return message
            }
        }
    }

    @Published private(set) var state: State = .idle

    private var client: UnsafeMutableRawPointer?
    private let receiveQueue = DispatchQueue(label: "com.medvault.telegram.receive")
    private var receiveLoopRunning = false
    private var databasePath = ""
    private var filesPath = ""

    func start() {
        guard client == nil else { return }
        state = .starting

        guard let apiIDString = Bundle.main.object(forInfoDictionaryKey: "TelegramAPIID") as? String,
              let apiID = Int(apiIDString), apiID > 0,
              let apiHash = Bundle.main.object(forInfoDictionaryKey: "TelegramAPIHash") as? String,
              !apiHash.isEmpty else {
            state = .failed("Telegram API credentials are missing from this build.")
            return
        }

        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MedVaultTelegram", isDirectory: true)
        databasePath = root.appendingPathComponent("database", isDirectory: true).path
        filesPath = root.appendingPathComponent("files", isDirectory: true).path

        do {
            try FileManager.default.createDirectory(atPath: databasePath, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(atPath: filesPath, withIntermediateDirectories: true)
        } catch {
            state = .failed("Could not create Telegram storage: \\(error.localizedDescription)")
            return
        }

        guard let created = td_json_client_create() else {
            state = .failed("TDLib could not create a client.")
            return
        }
        client = created
        receiveLoopRunning = true

        receiveQueue.async { [weak self] in
            guard let self, let activeClient = self.client else { return }
            while self.receiveLoopRunning {
                guard let response = td_json_client_receive(activeClient, 0.8) else { continue }
                let json = String(cString: response)
                Task { @MainActor [weak self] in self?.consume(json) }
            }
        }
    }

    func submitPhoneNumber(_ phone: String) {
        let value = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: "^\\+[1-9][0-9]{7,14}$", options: .regularExpression) != nil else {
            state = .failed("Enter a valid phone number with country code.")
            return
        }
        send(["@type": "setAuthenticationPhoneNumber", "phone_number": value])
    }

    func submitCode(_ code: String) {
        let value = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { state = .failed("Enter the Telegram login code."); return }
        send(["@type": "checkAuthenticationCode", "code": value])
    }

    func submitPassword(_ password: String) {
        guard !password.isEmpty else { state = .failed("Enter your Telegram two-step verification password."); return }
        send(["@type": "checkAuthenticationPassword", "password": password])
    }

    func close() {
        guard client != nil else { return }
        send(["@type": "close"])
        receiveLoopRunning = false
        state = .idle
    }

    private func send(_ object: [String: Any]) {
        guard let client else {
            state = .failed("Telegram client is not running.")
            return
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            guard let json = String(data: data, encoding: .utf8) else {
                state = .failed("Could not encode Telegram request.")
                return
            }
            json.withCString { td_json_client_send(client, $0) }
        } catch {
            state = .failed("Could not encode Telegram request: \\(error.localizedDescription)")
        }
    }

    private func consume(_ json: String) {
        guard let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = object["@type"] as? String else { return }

        if type == "error" {
            let message = object["message"] as? String ?? "Telegram request failed."
            state = .failed(message)
            return
        }

        guard type == "updateAuthorizationState",
              let auth = object["authorization_state"] as? [String: Any],
              let authType = auth["@type"] as? String else { return }

        switch authType {
        case "authorizationStateWaitTdlibParameters":
            let apiID = Int(Bundle.main.object(forInfoDictionaryKey: "TelegramAPIID") as? String ?? "") ?? 0
            let apiHash = Bundle.main.object(forInfoDictionaryKey: "TelegramAPIHash") as? String ?? ""
            send([
                "@type": "setTdlibParameters",
                "database_directory": databasePath,
                "files_directory": filesPath,
                "database_encryption_key": Self.databaseKey(),
                "use_file_database": true,
                "use_chat_info_database": true,
                "use_message_database": true,
                "use_secret_chats": false,
                "api_id": apiID,
                "api_hash": apiHash,
                "system_language_code": Locale.current.language.languageCode?.identifier ?? "en",
                "device_model": UIDevice.current.model,
                "system_version": UIDevice.current.systemVersion,
                "application_version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
                "enable_storage_optimizer": true,
                "ignore_file_names": false
            ])
        case "authorizationStateWaitPhoneNumber":
            state = .waitingForPhone
        case "authorizationStateWaitCode":
            state = .waitingForCode
        case "authorizationStateWaitPassword":
            state = .waitingForPassword
        case "authorizationStateReady":
            state = .ready
        case "authorizationStateLoggingOut", "authorizationStateClosing", "authorizationStateClosed":
            state = .idle
        default:
            break
        }
    }

    private static func databaseKey() -> String {
        let service = "com.medvault.telegram.database"
        let account = "tdlib-encryption-key"
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data {
            return data.base64EncodedString()
        }

        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let data = Data(bytes)
        var add = query
        add.removeValue(forKey: kSecReturnData as String)
        add.removeValue(forKey: kSecMatchLimit as String)
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
        return data.base64EncodedString()
    }
}
