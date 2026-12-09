import Foundation

/// A two-way inventory for the preview. It describes the contents of the files
/// independently of the merge engine's shared history and resolution policy.
struct TransferDifferences {
    enum Category: String, CaseIterable {
        case localOnly, incomingOnly, changed, unresolved
    }

    enum Component {
        case field(String)
        case name(String)
    }

    struct GameSummary {
        let completions: Int
        let copies: Int
        let photos: Int
        let hasReview: Bool

        fileprivate init?(_ value: Any?) {
            guard let game = value as? [String: Any], let runs = game["completions"] as? [[String: Any]] else { return nil }
            completions = runs.count
            let items = game["copies"] as? [[String: Any]] ?? []
            copies = items.count
            photos = items.reduce(0) { $0 + ($1["imageHashes"] as? [String] ?? []).count }
            hasReview = ["reviewBody", "reviewTitle"].contains { !(game[$0] as? String ?? "").isEmpty }
        }
    }

    enum Value {
        case text(String)
        case fields([(String, Value)])
        case list([Value])

        init(_ raw: Any, field: String? = nil) {
            if let object = raw as? [String: Any] {
                self = .fields(object.keys.sorted().compactMap { key in
                    object[key].map { (key, Value($0, field: key)) }
                })
            } else if let array = raw as? [Any] {
                self = .list(array.map { Value($0) })
            } else if let number = raw as? NSNumber,
                      field == "date" || field?.hasSuffix("Date") == true || field?.hasSuffix("At") == true {
                let date = Date(timeIntervalSinceReferenceDate: number.doubleValue)
                self = .text(date.formatted(.iso8601.time(includingFractionalSeconds: true)))
            } else if let text = raw as? String {
                self = .text(text)
            } else {
                self = .text((try? TransferDifferences.display(raw)) ?? String(describing: raw))
            }
        }
    }

    struct Entry: Identifiable {
        let id: Int
        let summary: GameSummary?
        let path: [Component]
        let local: Value?
        let incoming: Value?
    }

    private(set) var entries: [Category: [Entry]] = [:]
    private var names: [[String]: String] = [:]

    func displayPath(_ path: [String]) -> [Component] {
        path.indices.map { i in
            if let name = names[Array(path[...i])] { return .name(name) }
            return .field(path[i])
        }
    }

    init(local: BackupArchiveV2.LibraryPayloadV2, incoming: BackupArchiveV2.LibraryPayloadV2) throws {
        func object(_ payload: BackupArchiveV2.LibraryPayloadV2) throws -> Object {
            var contents = payload
            contents.history = nil
            let data = try JSONEncoder().encode(contents)
            guard let root = try JSONSerialization.jsonObject(with: data) as? Object else {
                throw CocoaError(.coderInvalidValue)
            }
            return root
        }
        let left = try object(local)
        let right = try object(incoming)
        for field in ["games", "groups", "accounts", "records"] {
            try compareRows(left[field] as? [Object] ?? [], right[field] as? [Object] ?? [], path: [field])
        }
        for field in ["customization", "preferences"] {
            try compareFields(left[field] as? Object ?? [:], right[field] as? Object ?? [:], path: [field])
        }
    }

    private typealias Object = [String: Any]

    private mutating func compareRows(_ left: [Object], _ right: [Object], path: [String]) throws {
        let section = path.last ?? ""
        let l = Dictionary(grouping: left, by: { Self.identity($0, section: section) })
        let r = Dictionary(grouping: right, by: { Self.identity($0, section: section) })
        for id in Set(l.keys).union(r.keys).compactMap({ $0 }).sorted() {
            let ls = l[id] ?? []
            let rs = r[id] ?? []
            let rowPath = path + [id]
            let title = (ls.first ?? rs.first).flatMap(Self.title) ?? id
            names[rowPath] = title
            if ls.count > 1 || rs.count > 1 {
                try add(.unresolved, path: rowPath, local: ls.isEmpty ? nil : ls, incoming: rs.isEmpty ? nil : rs)
            } else if let a = ls.first, let b = rs.first {
                try compareFields(a, b, path: rowPath)
            } else {
                try add(ls.isEmpty ? .incomingOnly : .localOnly, path: rowPath, local: ls.first, incoming: rs.first)
            }
        }
        // An archive without an ID cannot prove that a similarly named local
        // record is the same item. Keep the source side and every occurrence.
        for (rows, isLocal) in [(l[nil] ?? [], true), (r[nil] ?? [], false)] {
            for (index, row) in rows.enumerated() {
                let rowPath = path + ["legacy-\(isLocal)-\(index)"]
                names[rowPath] = Self.title(row) ?? "#\(index + 1)"
                try add(.unresolved, path: rowPath, local: isLocal ? row : nil, incoming: isLocal ? nil : row)
            }
        }
    }

    private mutating func compareFields(_ left: Object, _ right: Object, path: [String]) throws {
        for field in Set(left.keys).union(right.keys).sorted() {
            let a = left[field], b = right[field]
            let fieldPath = path + [field]
            if ["completions", "copies"].contains(field) {
                try compareRows(a as? [Object] ?? [], b as? [Object] ?? [], path: fieldPath)
            } else if field == "imageHashes" {
                let local = a as? [String] ?? [], incoming = b as? [String] ?? []
                guard local != incoming else { continue }
                let localCounts = Dictionary(grouping: local, by: { $0 }).mapValues(\.count)
                let incomingCounts = Dictionary(grouping: incoming, by: { $0 }).mapValues(\.count)
                for hash in Set(localCounts.keys).union(incomingCounts.keys).sorted() {
                    let delta = localCounts[hash, default: 0] - incomingCounts[hash, default: 0]
                    guard delta != 0 else { continue }
                    let photos = Array(repeating: hash, count: abs(delta))
                    try add(delta > 0 ? .localOnly : .incomingOnly, path: fieldPath,
                            local: delta > 0 ? photos : nil, incoming: delta < 0 ? photos : nil)
                }
                if localCounts == incomingCounts {
                    try add(.changed, path: fieldPath, local: local, incoming: incoming)
                }
            } else if let lhs = a as? Object, let rhs = b as? Object {
                try compareFields(lhs, rhs, path: fieldPath)
            } else {
                if let lhs = a as? NSObject, let b, lhs.isEqual(b) { continue }
                try add(a == nil ? .incomingOnly : b == nil ? .localOnly : .changed,
                        path: fieldPath, local: a, incoming: b)
            }
        }
    }

    private static func identity(_ row: Object, section: String) -> String? {
        if ["accounts", "records"].contains(section) {
            let keys = section == "accounts" ? ["providerRaw", "externalAccountId"] : ["providerRaw", "externalAccountId", "titleId"]
            let parts = keys.compactMap { row[$0] as? String }
            guard parts.count == keys.count, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
            return "/" + parts.map { $0.replacingOccurrences(of: "~", with: "~0")
                .replacingOccurrences(of: "/", with: "~1") }.joined(separator: "/")
        }
        if let id = row["localId"] as? String, !id.isEmpty { return id }
        if section == "groups", let name = row["name"] as? String, !name.isEmpty { return "name:" + name }
        return nil
    }

    private static func title(_ row: Object) -> String? {
        for key in ["name", "titleName", "displayName", "version", "platform", "degree"] {
            if let value = row[key] as? String, !value.isEmpty { return value }
        }
        return nil
    }

    private mutating func add(_ category: Category, path: [String], local: Any?, incoming: Any?) throws {
        try Task.checkCancellation()
        let entry = Entry(id: entries[category]?.count ?? 0, summary: GameSummary(local ?? incoming),
                          path: displayPath(path), local: local.map { Value($0, field: path.last) },
                          incoming: incoming.map { Value($0, field: path.last) })
        entries[category, default: []].append(entry)
    }

    static func display(_ value: Any?) throws -> String? {
        guard let value else { return nil }
        if let value = value as? String { return value }
        let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
}
