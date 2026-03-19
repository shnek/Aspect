import Foundation
import Security

// MARK: - KeychainError

enum KeychainError: LocalizedError {
    case unhandledError(status: OSStatus)
    case itemNotFound
    case unexpectedDataFormat
    case duplicateItem

    var errorDescription: String? {
        switch self {
        case .unhandledError(let status):
            if let message = SecCopyErrorMessageString(status, nil) {
                return "Keychain error: \(message)"
            }
            return "Keychain error with OSStatus \(status)"
        case .itemNotFound:
            return "Keychain item not found"
        case .unexpectedDataFormat:
            return "Keychain item data was not in the expected format"
        case .duplicateItem:
            return "A keychain item with this key already exists"
        }
    }
}

// MARK: - KeychainService

/// Thread-safe wrapper around the Security framework for persisting OAuth tokens.
///
/// All items are stored as `kSecClassGenericPassword` under the service name
/// `com.aspect.app`. The account key is formed from the accountID UUID
/// and the TokenType raw value, separated by a period.
final class KeychainService: @unchecked Sendable {

    // MARK: - Shared Instance

    static let shared = KeychainService()

    // MARK: - Constants

    private let serviceName = "com.aspect.app"

    // MARK: - Init

    private init() {}

    // MARK: - TokenType

    enum TokenType: String, CaseIterable {
        case accessToken
        case refreshToken
    }

    // MARK: - Public API

    /// Stores `token` in the keychain for the given account and token type.
    ///
    /// If an item already exists it is updated in-place rather than throwing.
    func saveToken(_ token: String, forAccount accountID: UUID, tokenType: TokenType) throws {
        guard let tokenData = token.data(using: .utf8) else {
            throw KeychainError.unexpectedDataFormat
        }

        let accountKey = makeAccountKey(accountID: accountID, tokenType: tokenType)

        // Attempt update first; if nothing exists, add.
        let updateQuery = baseQuery(accountKey: accountKey)
        let attributes: [CFString: Any] = [kSecValueData: tokenData]

        let updateStatus = SecItemUpdate(updateQuery as CFDictionary, attributes as CFDictionary)

        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            // Item does not exist yet — fall through to add.
            break
        default:
            throw KeychainError.unhandledError(status: updateStatus)
        }

        var addQuery = baseQuery(accountKey: accountKey)
        addQuery[kSecValueData] = tokenData

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)

        switch addStatus {
        case errSecSuccess:
            return
        case errSecDuplicateItem:
            // Extremely unlikely race between update and add; retry as update.
            let retryStatus = SecItemUpdate(baseQuery(accountKey: accountKey) as CFDictionary,
                                            attributes as CFDictionary)
            guard retryStatus == errSecSuccess else {
                throw KeychainError.unhandledError(status: retryStatus)
            }
        default:
            throw KeychainError.unhandledError(status: addStatus)
        }
    }

    /// Retrieves the stored token for the given account and token type.
    ///
    /// Returns `nil` when no item exists rather than throwing.
    func getToken(forAccount accountID: UUID, tokenType: TokenType) throws -> String? {
        let accountKey = makeAccountKey(accountID: accountID, tokenType: tokenType)

        var query = baseQuery(accountKey: accountKey)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let token = String(data: data, encoding: .utf8) else {
                throw KeychainError.unexpectedDataFormat
            }
            return token
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unhandledError(status: status)
        }
    }

    /// Deletes the stored token for the given account and token type.
    ///
    /// Succeeds silently when no item exists.
    func deleteToken(forAccount accountID: UUID, tokenType: TokenType) throws {
        let accountKey = makeAccountKey(accountID: accountID, tokenType: tokenType)
        let query = baseQuery(accountKey: accountKey)

        let status = SecItemDelete(query as CFDictionary)

        switch status {
        case errSecSuccess, errSecItemNotFound:
            return
        default:
            throw KeychainError.unhandledError(status: status)
        }
    }

    /// Deletes all tokens stored for the given account.
    ///
    /// Iterates `TokenType.allCases` so newly added cases are automatically included.
    func deleteAllTokens(forAccount accountID: UUID) throws {
        for tokenType in TokenType.allCases {
            try deleteToken(forAccount: accountID, tokenType: tokenType)
        }
    }

    // MARK: - Private Helpers

    private func makeAccountKey(accountID: UUID, tokenType: TokenType) -> String {
        "\(accountID.uuidString).\(tokenType.rawValue)"
    }

    private func baseQuery(accountKey: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: serviceName,
            kSecAttrAccount: accountKey,
            // Store in the default keychain; accessible after first device unlock
            // so background token refreshes work even when the screen is locked.
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
    }
}
