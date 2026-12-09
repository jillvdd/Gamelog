import Foundation
import CryptoKit

/// Pure comparison of portable payloads. Paths contain field names and stable row keys,
/// never array offsets. Neither comparison nor resolution writes history or model data.
enum TransferMerge {
    typealias Payload = BackupArchiveV2.LibraryPayloadV2
    typealias Object = [String: Any]

    enum Side: Equatable { case local, incoming, custom(String) }

    struct Conflict: Identifiable {
        enum Kind { case value, deleteEdit }
        let path: [String]
        let kind: Kind
        let baseDigest: String?
        let local: Any?
        let incoming: Any?
        var id: String { TransferMerge.key(path) }
        var allowsCustomText: Bool {
            kind == .value && ["reviewTitle", "reviewBody", "review", "notes"].contains(path.last)
                && (local == nil || local is String) && (incoming == nil || incoming is String)
        }
    }

    enum MergeError: Error {
        case malformed(String), duplicateIdentity(String), missingChoice(String), invalidChoice(String)
        case unresolvedRelationship(String)
    }

    struct Plan {
        let conflicts: [Conflict]
        /// Shared checkpoint authorizing absence-based decisions, if supplied by both histories.
        fileprivate(set) var commonBaseID: UUID?
        fileprivate let result: Node

        func resolved(_ choices: [String: Side]) throws -> Payload {
            if let unknown = Set(choices.keys).subtracting(conflicts.map(\.id)).sorted().first {
                throw MergeError.invalidChoice(unknown)
            }
            guard let object = try result.value(choices) as? Object else { throw MergeError.malformed("/") }
            let payload = try JSONDecoder().decode(Payload.self, from: JSONSerialization.data(withJSONObject: object))
            try validateRelationships(payload)
            return payload
        }
    }

    /// The importer silently skips orphaned source records, detaches missing games,
    /// and deduplicates on these DB keys. Detect those outcomes before handing off.
    private static func validateRelationships(_ payload: Payload) throws {
        let games = Set(payload.games.compactMap(\.localId))
        let groupIDs = Set(payload.groups.compactMap(\.localId))
        let groupNames = Set(payload.groups.map { $0.name.trimmingCharacters(in: .whitespaces) })
        guard groupNames.count == payload.groups.count else { throw MergeError.duplicateIdentity("/groups") }
        for game in payload.games {
            if let ids = game.groupLocalIds {
                guard Set(ids).isSubset(of: groupIDs) else { throw MergeError.unresolvedRelationship(game.name) }
            } else if !game.groupNames.allSatisfy({ groupNames.contains($0.trimmingCharacters(in: .whitespaces)) }) {
                throw MergeError.unresolvedRelationship(game.name)
            }
        }
        var owners = Set<[String]>()
        var credentialIDs = Set<UUID>()
        var importerKeys = Set<String>()
        for account in payload.accounts ?? [] {
            let owner = [account.providerRaw, account.externalAccountId]
            guard AccountProvider(rawValue: account.providerRaw) != nil else {
                throw MergeError.malformed(key(["accounts"] + owner))
            }
            guard credentialIDs.insert(account.localId).inserted,
                  importerKeys.insert(owner.joined(separator: "|")).inserted else {
                throw MergeError.duplicateIdentity(key(["accounts"] + owner))
            }
            owners.insert(owner)
        }
        importerKeys.removeAll()
        for record in payload.records ?? [] {
            let owner = [record.providerRaw, record.externalAccountId]
            let identity = owner + [record.titleId]
            guard owners.contains(owner), record.gameLocalId.map(games.contains) ?? true else {
                throw MergeError.unresolvedRelationship(key(["records"] + identity))
            }
            guard importerKeys.insert(identity.joined(separator: "|")).inserted else {
                throw MergeError.duplicateIdentity(key(["records"] + identity))
            }
        }
    }

    fileprivate indirect enum Node {
        case fixed(Any?), object([String: Node]), rows([Node]), choice(Conflict)

        func value(_ choices: [String: Side]) throws -> Any? {
            switch self {
            case .fixed(let json): return json
            case .object(let fields): return try fields.compactMapValues { try $0.value(choices) }
            case .rows(let rows): return try rows.compactMap { try $0.value(choices) }
            case .choice(let conflict):
                guard let side = choices[conflict.id] else { throw MergeError.missingChoice(conflict.id) }
                switch side {
                case .local: return conflict.local
                case .incoming: return conflict.incoming
                case .custom(let text):
                    guard conflict.allowsCustomText else { throw MergeError.invalidChoice(conflict.id) }
                    return text
                }
            }
        }
    }

    private static func key(_ path: [String]) -> String {
        "/" + path.map { $0.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1") }
            .joined(separator: "/")
    }

    private static let hexDigits = Array("0123456789abcdef".utf8)

    private static func digest(_ json: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: json, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes])
        var bytes: [UInt8] = []
        bytes.reserveCapacity(64)
        for byte in SHA256.hash(data: data) {
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 15)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func json(_ payload: Payload) throws -> Object {
        var content = payload
        content.history = nil
        guard let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(content)) as? Object else {
            throw MergeError.malformed("/")
        }
        return object
    }

    private static func isCollection(_ path: [String]) -> Bool {
        if path.count == 1 { return ["games", "groups", "accounts", "records"].contains(path[0]) }
        return path.count == 3 && path[0] == "games" && ["completions", "copies"].contains(path[2])
    }

    private struct Rows {
        var order: [String] = []
        var byID: [String: Object] = [:]

        init(_ json: Any?, at path: [String]) throws {
            guard let json else { return }
            guard let rows = json as? [Object] else { throw MergeError.malformed(key(path)) }
            var occurrences: [String: Int] = [:]
            for row in rows {
                let id: String
                if let stable = identity(row, section: path.last!) {
                    id = stable
                } else {
                    // Exact matching is the only safe evidence for rows lacking an identity.
                    // Preserve legitimate identical legacy siblings using their multiplicity.
                    let hash = try digest(row)
                    occurrences[hash, default: 0] += 1
                    id = "legacy:" + hash + "#" + String(occurrences[hash]!)
                }
                if let existing = byID[id] {
                    guard try digest(existing) == digest(row) else { throw MergeError.duplicateIdentity(key(path + [id])) }
                    continue
                }
                order.append(id)
                byID[id] = row
            }
        }
    }

    private static func identity(_ row: Object, section: String) -> String? {
        func string(_ key: String) -> String? {
            guard let s = row[key] as? String, !s.isEmpty else { return nil }
            return s
        }
        switch section {
        case "accounts", "records":
            let keys = section == "accounts" ? ["providerRaw", "externalAccountId"] : ["providerRaw", "externalAccountId", "titleId"]
            let parts = keys.compactMap(string)
            guard parts.count == keys.count else { return nil }
            return key(parts)
        default: return string("localId")
        }
    }

    // Archive transport metadata comes from the local capture. History advancement is
    // owned by the caller and only occurs after the transaction succeeds.
    private static let sections = ["games", "groups", "accounts", "records", "customization", "preferences"]

    static func fieldDigests(_ payload: Payload) throws -> [String: String] {
        try fieldDigests(json(payload))
    }

    private static func fieldDigests(_ root: Object) throws -> [String: String] {
        var fields: [String: String] = [:]
        // Normalize keyed array order and identical duplicate IDs before hashing a parent,
        // so reordering a child's rows cannot turn a parent deletion into an edit.
        func visit(_ value: Any, _ path: [String]) throws -> String {
            let hash: String
            if isCollection(path) {
                let rows = try Rows(value, at: path)
                var children: [String: String] = [:]
                for id in rows.order { children[id] = try visit(rows.byID[id]!, path + [id]) }
                hash = try digest(["rows", children] as [Any])
            } else if let object = value as? Object {
                var children: [String: String] = [:]
                for (field, child) in object {
                    // Device-specific credential attachment keys do not describe account content.
                    if path.count == 2 && path[0] == "accounts" && field == "localId" { continue }
                    children[field] = try visit(child, path + [field])
                }
                hash = try digest(["object", children] as [Any])
            } else {
                hash = try digest(value)
            }
            fields[key(path)] = hash
            return hash
        }
        for field in sections {
            if let value = root[field] { _ = try visit(value, [field]) }
        }
        return fields
    }

    static func compare(local: Payload, incoming: Payload, localHistory: TransferHistory?,
                        incomingHistory: TransferHistory?) throws -> Plan {
        var checkpoint: TransferCheckpoint?
        if let localHistory, let incomingHistory {
            checkpoint = localHistory.commonBase(with: incomingHistory)
        }
        var plan = try compare(local: local, incoming: incoming, baseFieldDigests: checkpoint?.fieldDigests)
        plan.commonBaseID = checkpoint?.id
        return plan
    }

    static func compare(local: Payload, incoming: Payload, baseFieldDigests: [String: String]?) throws -> Plan {
        let left = try json(local)
        let right = try json(incoming)
        let localDigests = try fieldDigests(left)
        let incomingDigests = try fieldDigests(right)
        // A newly added/edited binding can race a parent deletion. Make both ends
        // selectable, including a new record which would otherwise be unconditional.
        var dependentConflicts = Set<String>()
        func checkBindings(_ records: [ExternalRecordDTO], own: [String: String], peer: [String: String]) {
            for record in records {
                let owner = [record.providerRaw, record.externalAccountId]
                let recordPath = key(["records", key(owner + [record.titleId])])
                var parents: [String] = []
                if peer["/accounts"] != nil { parents.append(key(["accounts", key(owner)])) }
                if let id = record.gameLocalId { parents.append(key(["games", id.uuidString])) }
                for parent in parents where baseFieldDigests?[parent] != nil && own[parent] != nil && peer[parent] == nil {
                    if own[recordPath] != baseFieldDigests?[recordPath] {
                        dependentConflicts.insert(parent)
                        dependentConflicts.insert(recordPath)
                    }
                }
            }
        }
        checkBindings(local.records ?? [], own: localDigests, peer: incomingDigests)
        checkBindings(incoming.records ?? [], own: incomingDigests, peer: localDigests)
        var conflicts: [Conflict] = []

        func conflict(_ path: [String], _ kind: Conflict.Kind, _ a: Any?, _ b: Any?) throws -> Node {
            let item = try Conflict(path: path, kind: kind, baseDigest: baseFieldDigests?[key(path)],
                                    local: normalize(a, at: path).value([:]),
                                    incoming: normalize(b, at: path).value([:]))
            conflicts.append(item)
            return .choice(item)
        }

        func merge(_ a: Any?, _ b: Any?, at path: [String]) throws -> Node {
            let address = key(path)
            let base = baseFieldDigests?[address]

            if dependentConflicts.contains(address) && (a == nil || b == nil) {
                return try conflict(path, .deleteEdit, a, b)
            }

            if isCollection(path) {
                // An omitted legacy section supplies no observation about its members.
                if a == nil && b == nil { return .fixed(nil) }
                let leftRows = try Rows(a, at: path)
                let rightRows = try Rows(b, at: path)
                let ids = leftRows.order + rightRows.order.filter { leftRows.byID[$0] == nil }
                return .rows(try ids.map { id in
                    let l = leftRows.byID[id], r = rightRows.byID[id]
                    if a == nil || b == nil || (id.hasPrefix("legacy:") && (l == nil || r == nil)) {
                        return try normalize(l ?? r, at: path + [id])
                    }
                    return try merge(l, r, at: path + [id])
                })
            }

            if let l = a as? Object, let r = b as? Object {
                var fields: [String: Node] = [:]
                for field in Set(l.keys).union(r.keys).sorted() {
                    fields[field] = try merge(l[field], r[field], at: path + [field])
                }
                return .object(fields)
            }

            if path.count == 3 && path[0] == "accounts" && path[2] == "localId" {
                return .fixed(a ?? b)
            }
            if path.count == 3 && path[0] == "games" && path[2] == "updatedAt" {
                if let first = a as? NSNumber, let second = b as? NSNumber {
                    return .fixed(first.compare(second) == .orderedAscending ? second : first)
                }
                return .fixed(a ?? b)
            }
            if localDigests[address] == incomingDigests[address] { return .fixed(a) }
            if let base {
                if localDigests[address] == base { return try normalize(b, at: path) }
                if incomingDigests[address] == base { return try normalize(a, at: path) }
                if a == nil || b == nil { return try conflict(path, .deleteEdit, a, b) }
            } else if a == nil || b == nil {
                return try normalize(a ?? b, at: path)
            }
            return try conflict(path, .value, a, b)
        }

        func normalize(_ value: Any?, at path: [String]) throws -> Node {
            if isCollection(path), let value {
                let rows = try Rows(value, at: path)
                return .rows(try rows.order.map { try normalize(rows.byID[$0], at: path + [$0]) })
            }
            if let object = value as? Object {
                var fields: [String: Node] = [:]
                for (key, child) in object { fields[key] = try normalize(child, at: path + [key]) }
                return .object(fields)
            }
            return .fixed(value)
        }

        var fields = left.mapValues { Node.fixed($0) }
        for field in sections {
            if field == "preferences" && (left[field] == nil || right[field] == nil) {
                fields[field] = .fixed(left[field] ?? right[field])
            } else {
                fields[field] = try merge(left[field], right[field], at: [field])
            }
        }
        return Plan(conflicts: conflicts, result: .object(fields))
    }
}
