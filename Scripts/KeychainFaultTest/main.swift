import Foundation

var failures = 0
func check(_ name: String, _ value: Bool) {
    print("\(value ? "PASS" : "FAIL") \(name)")
    if !value { failures += 1 }
}
let owner = "test-owner"
let kind = ExternalCredentialKind.psnNPSSO.rawValue
let legacy = owner + "." + kind

MemorySecurity.reset()
MemorySecurity.items[legacy] = Data("old".utf8)
MemorySecurity.deniedAdds = true
do { _ = try KeychainStore.get(owner: owner, kind: kind); check("failed add is reported", false) }
catch { check("failed add is reported", true) }
check("failed migration preserves old credential", MemorySecurity.items[legacy] == Data("old".utf8))
MemorySecurity.deniedAdds = false
check("migration retry reads original credential", try KeychainStore.get(owner: owner, kind: kind) == "old")
check("successful migration removes legacy only after commit", MemorySecurity.items[legacy] == nil && MemorySecurity.items[owner] != nil)

MemorySecurity.deniedDeletes = [owner]
do { try KeychainStore.deleteAll(owner: owner, kinds: ExternalCredentialKind.allCases.map(\.rawValue)); check("erase failure propagates", false) }
catch { check("erase failure propagates", true) }
check("failed erase retains credential", MemorySecurity.items[owner] != nil)
MemorySecurity.deniedDeletes = []
try KeychainStore.deleteAll(owner: owner, kinds: ExternalCredentialKind.allCases.map(\.rawValue))
check("erase retry clears credential", MemorySecurity.items.isEmpty)

MemorySecurity.items[legacy] = Data("source".utf8)
MemorySecurity.deniedReads = [legacy]
do { _ = try KeychainStore.get(owner: owner, kind: kind); check("read denial is not missing", false) }
catch { check("read denial is not missing", true) }
check("read denial never deletes source", MemorySecurity.items[legacy] != nil)
MemorySecurity.deniedReads = []
MemorySecurity.deniedDeletes = [legacy]
do { _ = try KeychainStore.get(owner: owner, kind: kind); check("legacy erase failure propagates", false) }
catch { check("legacy erase failure propagates", true) }
check("partial cleanup keeps both recoverable copies", MemorySecurity.items[legacy] != nil && MemorySecurity.items[owner] != nil)
MemorySecurity.deniedDeletes = []
try KeychainStore.deleteAll(owner: owner, kinds: [kind])
check("unbind clears partial migration leftovers", MemorySecurity.items.isEmpty)

try KeychainStore.set("before", owner: owner, kind: kind)
MemorySecurity.deniedUpdates = true
do { try KeychainStore.set("after", owner: owner, kind: kind); check("failed update propagates", false) }
catch { check("failed update propagates", true) }
check("failed update preserves old bundle", try KeychainStore.get(owner: owner, kind: kind) == "before")
MemorySecurity.deniedUpdates = false
try KeychainStore.set("after", owner: owner, kind: kind)
check("update retry works", try KeychainStore.get(owner: owner, kind: kind) == "after")
print("KEYCHAIN FAULT TEST \(failures == 0 ? "PASSED" : "FAILED")")
exit(failures == 0 ? 0 : 1)
