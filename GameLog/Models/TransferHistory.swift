import CryptoKit
import Foundation
import SwiftData

/// Independent of the lifetime of any game, including the final deleted game.
@Model
final class TransferHistoryRecord {
    var contents: Data

    init(contents: Data) { self.contents = contents }
}

struct TransferCheckpoint: Codable, Sendable, Equatable {
    let id: UUID
    var generation: Int = 0
    let parents: [UUID]
    let fieldDigests: [String: String]
}

struct TransferHistory: Codable, Sendable {
    private(set) var checkpoints: [TransferCheckpoint] = []

    // Keep recent common bases through ordinary offline edits. A peer older than
    // the retained window falls back to comparison without deletion by absence.
    static let retentionLimit = 32

    init(checkpoints: [TransferCheckpoint] = []) {
        self.checkpoints = checkpoints
    }

    private enum CodingKeys: String, CodingKey { case checkpoints }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        var entries = try values.nestedUnkeyedContainer(forKey: .checkpoints)
        var seen = Set<UUID>()
        while !entries.isAtEnd {
            guard checkpoints.count < Self.retentionLimit else {
                throw DecodingError.dataCorruptedError(in: entries, debugDescription: "Too many transfer checkpoints")
            }
            let checkpoint = try entries.decode(TransferCheckpoint.self)
            guard (0 ..< Int.max - 1).contains(checkpoint.generation), seen.insert(checkpoint.id).inserted,
                  checkpoint.parents.count <= Self.retentionLimit, !checkpoint.parents.contains(checkpoint.id) else {
                throw DecodingError.dataCorruptedError(in: entries, debugDescription: "Invalid transfer checkpoint")
            }
            checkpoints.append(checkpoint)
        }
    }

    private var heads: Set<UUID> {
        Set(checkpoints.map(\.id)).subtracting(checkpoints.flatMap(\.parents))
    }

    func joined(with other: Self) -> Self {
        var result = self
        var seen = Set(checkpoints.map(\.id))
        result.checkpoints += other.checkpoints.filter { seen.insert($0.id).inserted }
        result.checkpoints.sort { ($0.generation, $0.id.uuidString) < ($1.generation, $1.id.uuidString) }
        result.trim()
        return result
    }

    /// Topological depth orders ancestors without relying on either device's clock.
    func commonBase(with other: Self) -> TransferCheckpoint? {
        let candidates = Dictionary(grouping: other.checkpoints, by: \.id)
        var best: TransferCheckpoint?
        for item in checkpoints {
            guard let matches = candidates[item.id], matches.count == 1, matches[0] == item else { continue }
            if let current = best,
               (current.generation, current.id.uuidString) >= (item.generation, item.id.uuidString) { continue }
            best = item
        }
        return best
    }

    mutating func record(_ fields: [String: String]) {
        let parents = heads
        if parents.count == 1, let head = checkpoints.last(where: { parents.contains($0.id) }),
           head.fieldDigests == fields { return }
        let generation = (checkpoints.map(\.generation).max() ?? -1) + 1
        checkpoints.append(TransferCheckpoint(id: UUID(), generation: generation, parents: parents.sorted { $0.uuidString < $1.uuidString },
                                              fieldDigests: fields))
        trim()
    }

    private mutating func trim() {
        if checkpoints.count > Self.retentionLimit {
            checkpoints.removeFirst(checkpoints.count - Self.retentionLimit)
        }
    }

    /// Two reads of the same pre-history archive must agree on its baseline.
    /// The digest describes the full portable state; it never matches rows by date.
    static func legacyRoot(_ fields: [String: String]) throws -> Self {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let bytes = Array(SHA256.hash(data: try encoder.encode(fields)).prefix(16))
        let id = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5],
                             (bytes[6] & 0x0f) | 0x80, bytes[7], (bytes[8] & 0x3f) | 0x80, bytes[9],
                             bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
        return Self(checkpoints: [TransferCheckpoint(id: id, parents: [], fieldDigests: fields)])
    }

    static func load(in context: ModelContext) throws -> Self? {
        guard let row = try context.fetch(FetchDescriptor<TransferHistoryRecord>()).first else { return nil }
        return try JSONDecoder().decode(Self.self, from: row.contents)
    }

    static func replace(_ history: Self?, in context: ModelContext) throws {
        let rows = try context.fetch(FetchDescriptor<TransferHistoryRecord>())
        if let history {
            let data = try JSONEncoder().encode(history)
            if let first = rows.first {
                first.contents = data
                for row in rows.dropFirst() { context.delete(row) }
            } else {
                context.insert(TransferHistoryRecord(contents: data))
            }
        } else {
            for row in rows { context.delete(row) }
        }
    }
}
