import Foundation

enum BackupValidation {
    static func hasContent(games: Int, groups: [GroupDTO], accounts: [LinkedAccountDTO]?,
                           records: [ExternalRecordDTO]?) -> Bool {
        games > 0 || groups.contains { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            || !(accounts ?? []).isEmpty || !(records ?? []).isEmpty
    }

    static func fail(_ field: String) -> DecodingError {
        .dataCorrupted(.init(codingPath: [], debugDescription: "GameLog backup: invalid \(field)"))
    }

    static func image(_ value: String?, field: String) throws {
        if let value, Data(base64Encoded: value) == nil { throw fail(field) }
    }

    static func customization(_ value: BackupCustomization) throws {
        try image(value.avatarBase64, field: "avatarBase64")
        try image(value.iconBase64, field: "iconBase64")
        try image(value.bannerBackgroundBase64, field: "bannerBackgroundBase64")
    }

    static func game(_ value: GameDTO) throws {
        for (name, imageValue) in [("cover", value.coverBase64), ("square", value.squareBase64),
                                   ("landscape", value.landscapeBase64), ("hero", value.heroBase64), ("logo", value.logoBase64)] {
            try image(imageValue, field: name)
        }
        for completion in value.completions {
            if let playtime = completion.playtime, !NumericInput.isValid(playtime) { throw fail("playtime") }
            let scores = [completion.scoreGameplay, completion.scoreDesign, completion.scoreStory,
                          completion.scoreArt, completion.scoreMusic, completion.scorePerformance].compactMap { $0 }
            guard scores.allSatisfy({ $0.isFinite && (1...10).contains($0) }) else { throw fail("scores") }
        }
        for copy in value.copies ?? [] {
            for imageValue in copy.images { try image(imageValue, field: "copy image") }
            let prices = [copy.priceZh, copy.priceJa, copy.priceEn, copy.estValueZh, copy.estValueJa, copy.estValueEn].compactMap { $0 }
            guard prices.allSatisfy(NumericInput.isValid) else { throw fail("price") }
        }
    }

    /// Decode every game before permitting destructive replacement. Memory remains
    /// bounded by one game's data; malformed late elements cannot clear a good library.
    static func file(at url: URL, scan: BackupScanResult, header: BackupHeaderData) throws {
        try customization(header.customization)
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let decoder = StreamingBackupReader.decoder()
        for range in scan.gameRanges {
            try autoreleasepool { try game(StreamingBackupReader.game(from: file, decoder: decoder, range: range)) }
        }
    }
}
