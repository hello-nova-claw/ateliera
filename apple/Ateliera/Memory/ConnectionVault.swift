import Foundation
import Security

/// Where the memory connection is kept. A protocol, so tests never touch a real keychain.
protocol ConnectionVault {
  func read() throws -> MemoryConnection?
  func save(_ connection: MemoryConnection) throws
  func delete() throws
}

// The connection, key included, as one keychain item. It never syncs, can't be restored
// to another device from a backup, and can't be read while the device is locked.
struct KeychainConnectionVault: ConnectionVault {
  struct Failure: Error { let status: OSStatus }

  static let item: [CFString: Any] = [
    kSecClass: kSecClassGenericPassword,
    kSecAttrService: "au.com.annamcphee.ateliera.memory",
    kSecAttrAccount: "connection",
    kSecAttrSynchronizable: false,
    kSecUseDataProtectionKeychain: true,
  ]
  static let protection = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

  func read() throws -> MemoryConnection? {
    var query = Self.item
    query[kSecReturnData] = true
    var found: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = found as? Data else { throw Failure(status: status) }
    return try JSONDecoder().decode(MemoryConnection.self, from: data)
  }

  func save(_ connection: MemoryConnection) throws {
    try delete()
    var item = Self.item
    item[kSecAttrAccessible] = Self.protection
    item[kSecValueData] = try JSONEncoder().encode(connection)
    let status = SecItemAdd(item as CFDictionary, nil)
    guard status == errSecSuccess else { throw Failure(status: status) }
  }

  func delete() throws {
    let status = SecItemDelete(Self.item as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw Failure(status: status)
    }
  }
}
