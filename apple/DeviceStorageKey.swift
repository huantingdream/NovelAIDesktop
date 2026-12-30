import Foundation
import Security
#if os(macOS)
import FlutterMacOS
#else
import Flutter
#endif

/// Recovery can provision a separate Keychain account without changing or
/// deleting an earlier key, including a temporarily inaccessible one.
enum DeviceStorageKey {
  private static let queue = DispatchQueue(label: "novelai.keychain")

  private static func boolean(_ value: Any?) -> Bool? {
    guard let number = value as? NSNumber,
          CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
    return number.boolValue
  }

  static func handle(_ argument: Any?, result: @escaping FlutterResult) {
    let create: Bool
    let account: String
    if let legacy = boolean(argument) {
      create = legacy
      account = "storage-v1"
    } else if let fields = argument as? [String: Any], fields.count == 2,
              let flag = boolean(fields["create"]), let id = fields["keyId"] as? String,
              id.utf8.count == 32,
              id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) {
      create = flag
      account = "storage-v1-" + id
    } else {
      result(FlutterError(code: "storage_key", message: "Invalid key request", details: nil))
      return
    }
    queue.async {
      let key = readOrCreate(create, account: account)
      DispatchQueue.main.async {
        result(key.map { FlutterStandardTypedData(bytes: $0) })
      }
    }
  }

  private static func readOrCreate(_ create: Bool, account: String) -> Data? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "novelai") + ".state",
      kSecAttrAccount as String: account,
    ]
    var search = query
    search[kSecReturnData as String] = true
    search[kSecMatchLimit as String] = kSecMatchLimitOne
    var value: CFTypeRef?
    let status = SecItemCopyMatching(search as CFDictionary, &value)
    if status == errSecSuccess {
      guard let key = value as? Data, key.count == 32 else { return nil }
      return key
    }
    guard status == errSecItemNotFound, create else { return nil }
    var bytes = [UInt8](repeating: 0, count: 32)
    defer {
      bytes.withUnsafeMutableBytes { buf in
        guard let base = buf.baseAddress else { return }
        memset_s(base, buf.count, 0, buf.count)
      }
    }
    guard SecRandomCopyBytes(kSecRandomDefault, 32, &bytes) == errSecSuccess else { return nil }
    let data = Data(bytes)
    var item = query
    item[kSecValueData as String] = data
    #if os(iOS)
    item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    #endif
    let added = SecItemAdd(item as CFDictionary, nil)
    if added == errSecDuplicateItem { return readOrCreate(false, account: account) }
    return added == errSecSuccess ? data : nil
  }
}
