import Foundation
import Security

/// Same unqualified Security API surface as production, linked only into tests.
/// Nothing in this file is in the app target or touches a real keychain.
enum MemorySecurity {
    static var items: [String: Data] = [:]
    static var deniedAdds = false
    static var deniedUpdates = false
    static var deniedDeletes: Set<String> = []
    static var deniedReads: Set<String> = []

    static func account(_ query: CFDictionary) -> String {
        (query as NSDictionary)[kSecAttrAccount] as? String ?? ""
    }

    static func reset() {
        items = [:]; deniedAdds = false; deniedUpdates = false
        deniedDeletes = []; deniedReads = []
    }
}

func SecItemCopyMatching(_ query: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
    let key = MemorySecurity.account(query)
    if MemorySecurity.deniedReads.contains(key) { return errSecInteractionNotAllowed }
    guard let data = MemorySecurity.items[key] else { return errSecItemNotFound }
    result?.pointee = data as CFData
    return errSecSuccess
}

func SecItemAdd(_ query: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
    if MemorySecurity.deniedAdds { return errSecInteractionNotAllowed }
    let key = MemorySecurity.account(query)
    if MemorySecurity.items[key] != nil { return errSecDuplicateItem }
    MemorySecurity.items[key] = (query as NSDictionary)[kSecValueData] as? Data
    return errSecSuccess
}

func SecItemUpdate(_ query: CFDictionary, _ values: CFDictionary) -> OSStatus {
    if MemorySecurity.deniedUpdates { return errSecInteractionNotAllowed }
    let key = MemorySecurity.account(query)
    guard MemorySecurity.items[key] != nil else { return errSecItemNotFound }
    MemorySecurity.items[key] = (values as NSDictionary)[kSecValueData] as? Data
    return errSecSuccess
}

func SecItemDelete(_ query: CFDictionary) -> OSStatus {
    let key = MemorySecurity.account(query)
    if MemorySecurity.deniedDeletes.contains(key) { return errSecInteractionNotAllowed }
    return MemorySecurity.items.removeValue(forKey: key) == nil ? errSecItemNotFound : errSecSuccess
}
