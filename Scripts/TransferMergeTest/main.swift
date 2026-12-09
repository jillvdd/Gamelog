// Run with python3 Scripts/verify.py --suite transfer-merge
import Foundation

typealias Payload = BackupArchiveV2.LibraryPayloadV2
typealias Object = [String: Any]
let gameID = UUID().uuidString
let completionID = UUID().uuidString
let copyID = UUID().uuidString
let sourceAccountID = UUID().uuidString
let peerAccountID = UUID().uuidString

func payload(_ games: [Object], accounts: [Object]? = nil, records: [Object]? = nil,
             username: String? = nil) throws -> Payload {
    var json: Object = ["version": 2, "exportedAt": 100, "groups": [], "games": games,
                        "customization": username.map { ["username": $0] } ?? [:]]
    json["accounts"] = accounts
    json["records"] = records
    return try JSONDecoder().decode(Payload.self, from: JSONSerialization.data(withJSONObject: json))
}

func check(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
    guard try condition() else { fatalError("FAIL " + label) }
    print("PASS " + label)
}

let completion: Object = ["localId": completionID, "platform": "PC", "degree": "finished", "notes": "original"]
let copy: Object = ["localId": copyID, "version": "A", "count": 1, "images": [], "imageHashes": ["photo"]]
let game: Object = ["localId": gameID, "name": "Game", "aliases": [], "groupNames": [],
                    "completions": [completion], "copies": [copy], "reviewTitle": "Title",
                    "reviewBody": "Body", "updatedAt": 5]
let account: Object = ["providerRaw": "playstation", "externalAccountId": "remote", "displayName": "A",
                       "localId": sourceAccountID]
let record: Object = ["providerRaw": "playstation", "externalAccountId": "remote", "titleId": "a/b~c",
                      "titleName": "Game", "platform": "PS5", "versionTypeRaw": "full", "gameLocalId": gameID]
func replacing(_ row: Object, _ changes: Object) -> Object { row.merging(changes) { _, new in new } }

let base = try payload([game], accounts: [account], records: [record], username: "original")
var history = TransferHistory()
try history.record(TransferMerge.fieldDigests(base))
let macGame = replacing(game, ["reviewBody": "Mac review", "updatedAt": 15, "copies": []])
let mac = try payload([macGame], accounts: [account], records: [record], username: "mac")
let added = replacing(completion, ["localId": UUID().uuidString])
let phoneGame = replacing(game, ["updatedAt": 30, "completions": [added, completion, added]])
let peerAccount = replacing(account, ["localId": peerAccountID, "displayName": "renamed"])
let phone = try payload([phoneGame], accounts: [peerAccount], records: [replacing(record, ["titleName": "changed"])], username: "original")
var macHistory = history
try macHistory.record(TransferMerge.fieldDigests(mac))
var phoneHistory = history
try phoneHistory.record(TransferMerge.fieldDigests(phone))
let plan = try TransferMerge.compare(local: mac, incoming: phone, localHistory: macHistory, incomingHistory: phoneHistory)
let merged = try plan.resolved([:])
try check(plan.conflicts.isEmpty && merged.games[0].reviewBody == "Mac review", "independent review and nested edits")
try check(merged.games[0].updatedAt == Date(timeIntervalSinceReferenceDate: 30), "latest modification timestamp")
try check(merged.games[0].completions.count == 2 && merged.games[0].copies?.isEmpty == true, "deduplicated children and offline deletion")
try check(merged.accounts?.count == 1 && merged.accounts?.first?.localId.uuidString == sourceAccountID &&
          merged.accounts?.first?.displayName == "renamed", "local credential ID and incoming account edit")
try check(merged.records?.first?.titleName == "changed" && merged.customization.username == "mac", "source record and library customization")
let reverse = try TransferMerge.compare(local: phone, incoming: mac, localHistory: phoneHistory, incomingHistory: macHistory).resolved([:])
try check(try TransferMerge.fieldDigests(reverse) == TransferMerge.fieldDigests(merged) &&
          reverse.accounts?.first?.localId.uuidString == peerAccountID, "reverse direction preserves peer credentials and converges")
var joined = macHistory.joined(with: phoneHistory)
try joined.record(TransferMerge.fieldDigests(merged))
let returned = try TransferMerge.compare(local: phone, incoming: merged, localHistory: phoneHistory, incomingHistory: joined).resolved([:])
try check(try TransferMerge.fieldDigests(returned) == TransferMerge.fieldDigests(merged), "merged data returns to original source with deletion intact")
let replay = try TransferMerge.compare(local: merged, incoming: phone, localHistory: joined, incomingHistory: phoneHistory).resolved([:])
try check(try TransferMerge.fieldDigests(replay) == TransferMerge.fieldDigests(merged), "reimport old file cannot resurrect deleted copy")

let editedCopy = replacing(copy, ["count": 2])
let changed = try payload([replacing(game, ["reviewBody": "Phone review", "copies": [editedCopy]])], username: "original")
let conflicting = try TransferMerge.compare(local: mac, incoming: changed, localHistory: history, incomingHistory: history)
let deletion = conflicting.conflicts.first { $0.kind == .deleteEdit }!
let review = conflicting.conflicts.first { $0.allowsCustomText }!
try check(conflicting.conflicts.count == 2 && deletion.local == nil && deletion.path.last == copyID, "edit/delete and review conflicts have stable paths")
do {
    _ = try conflicting.resolved([review.id: .local])
    fatalError("FAIL unresolved choice accepted")
} catch TransferMerge.MergeError.missingChoice { print("PASS requires every decision") }
let picked = try conflicting.resolved([review.id: .custom("both"), deletion.id: .incoming])
try check(picked.games[0].reviewBody == "both" && picked.games[0].copies?.first?.count == 2, "custom text and whole-row restoration")
let removed = try conflicting.resolved([review.id: .incoming, deletion.id: .local])
try check(removed.games[0].copies?.isEmpty == true, "explicit deletion wins")
var legacyGame = game
legacyGame.removeValue(forKey: "localId")
let legacy = try payload([legacyGame])
let unrelated = try TransferMerge.compare(local: base, incoming: legacy, localHistory: history, incomingHistory: nil).resolved([:])
try check(unrelated.games.count == 2 && unrelated.records?.count == 1, "unknown identity and omitted legacy sections retain data")
let empty = try payload([])
let deleted = try TransferMerge.compare(local: base, incoming: try payload([], records: []), localHistory: history, incomingHistory: history).resolved([:])
try check(deleted.games.isEmpty && deleted.records?.isEmpty == true, "shared history permits whole-game and record deletion")
let independent = try TransferMerge.compare(local: base, incoming: empty, localHistory: history, incomingHistory: nil).resolved([:])
try check(independent.games.count == 1, "missing history prevents deletion by absence")

let accountDeleted = try payload([game], accounts: [], records: [], username: "original")
for sourceRow in [replacing(record, ["titleName": "edited title"]), replacing(record, ["titleId": "brand new"])] {
    let survivor = try payload([game], accounts: [account], records: [sourceRow], username: "original")
    let race = try TransferMerge.compare(local: accountDeleted, incoming: survivor, localHistory: history, incomingHistory: history)
    let owner = race.conflicts.first { $0.path.first == "accounts" }!
    let row = race.conflicts.first { $0.path.first == "records" }!
    let kept = try race.resolved([owner.id: .incoming, row.id: .incoming])
    try check(kept.records?.count == 1 && kept.accounts?.count == 1, "retain account and concurrent source row")
    do {
        _ = try race.resolved([owner.id: .local, row.id: .incoming])
        fatalError("FAIL allowed orphaned record")
    } catch TransferMerge.MergeError.unresolvedRelationship { print("PASS rejects inconsistent account and record choices") }
    let discarded = try race.resolved([owner.id: .local, row.id: .local])
    try check(discarded.records?.isEmpty == true && discarded.accounts?.isEmpty == true, "explicitly delete both records")
}

var alteredHistory = try JSONSerialization.jsonObject(with: JSONEncoder().encode(history)) as! Object
var checkpoints = alteredHistory["checkpoints"] as! [Object]
checkpoints[0]["fieldDigests"] = ["/games": "inconsistent"]
alteredHistory["checkpoints"] = checkpoints
let mismatched = try JSONDecoder().decode(TransferHistory.self, from: JSONSerialization.data(withJSONObject: alteredHistory))
let untrusted = try TransferMerge.compare(local: base, incoming: empty, localHistory: history, incomingHistory: mismatched)
try check(untrusted.commonBaseID == nil && (try untrusted.resolved([:])).games.count == 1, "divergent checkpoint contents prevent deletion")
try check(plan.commonBaseID == history.checkpoints.first?.id && review.baseDigest != nil, "checkpoint and conflict digest provenance exposed")
let inconsistentDuplicate = try payload([game, replacing(game, ["name": "different"])])
do {
    _ = try TransferMerge.fieldDigests(inconsistentDuplicate)
    fatalError("FAIL ambiguous duplicate identity was accepted")
} catch TransferMerge.MergeError.duplicateIdentity { print("PASS ambiguous duplicate identity rejected") }

let unbound = try payload([], accounts: [account], records: [])
let duplicateChildren = try payload([phoneGame], accounts: [account], records: [record], username: "original")
let lostGame = try TransferMerge.compare(local: unbound, incoming: duplicateChildren, localHistory: history, incomingHistory: history)
let keepGame = lostGame.conflicts.first { $0.path.first == "games" }!
let rescued = try lostGame.resolved([keepGame.id: .incoming])
try check(rescued.games[0].completions.count == 2, "whole-game conflict choices also deduplicate child IDs")
