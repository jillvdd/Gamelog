import Foundation
import SwiftData

var passed = 0
var failed = 0

func check(_ cond: @autoclosure () -> Bool, _ msg: String) {
    if cond() {
        passed += 1
        print("PASS: \(msg)")
    } else {
        failed += 1
        fputs("FAIL: \(msg)\n", stderr)
    }
}

let tempRoot = FileManager.default.temporaryDirectory
    .appendingPathComponent("BackupArchiveV2Test-\(UUID().uuidString)", isDirectory: true)
try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
defer {
    MediaStore.overrideRoot = nil
    try? FileManager.default.removeItem(at: tempRoot)
}

// 1. ZipArchiveWriter / ZipArchiveReader STORE & DEFLATE round-trip
let zipURL = tempRoot.appendingPathComponent("test.zip")
let storePayload = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + Array(repeating: 0x42, count: 256))
let deflatePayload = Data(String(repeating: "GameLog-JSON-Entry-", count: 120).utf8)

let writer = try ZipArchiveWriter(url: zipURL)
try writer.addData(storePayload, name: "media/sample.png", compress: false)
try writer.addData(deflatePayload, name: "library.json", compress: true)
try writer.finish()

let reader = try ZipArchiveReader(url: zipURL)
check(reader.contains("media/sample.png"), "ZIP reader contains media/sample.png")
check(reader.contains("library.json"), "ZIP reader contains library.json")
check((try? reader.readEntry(named: "media/sample.png")) == storePayload, "STORE round-trip matches byte-for-byte")
check((try? reader.readEntry(named: "library.json")) == deflatePayload, "DEFLATE round-trip matches byte-for-byte")

let truncatedURL = tempRoot.appendingPathComponent("truncated.zip")
try Data(Data(contentsOf: zipURL).dropLast(12)).write(to: truncatedURL)
check((try? ZipArchiveReader(url: truncatedURL)) == nil, "incomplete archive is rejected")

let duplicateURL = tempRoot.appendingPathComponent("duplicate.zip")
let duplicateWriter = try ZipArchiveWriter(url: duplicateURL)
try duplicateWriter.addData(storePayload, name: "media/sample.png", compress: false)
try duplicateWriter.addData(storePayload, name: "media/sample.png", compress: false)
try duplicateWriter.finish()
check((try? ZipArchiveReader(url: duplicateURL)) == nil, "ambiguous duplicate archive entries are rejected")


// 2. BackupArchiveV2 export + summary preview + dedup + import into isolated container
let mediaRoot1 = tempRoot.appendingPathComponent("Media1", isDirectory: true)
MediaStore.overrideRoot = mediaRoot1

let schema = Schema([
    Game.self, Completion.self, GameGroup.self,
    PhysicalCopy.self, LinkedAccount.self, ExternalGameRecord.self
])
let sourceStore = tempRoot.appendingPathComponent("Source.store")
let sourceContainer = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: sourceStore)])

let pngA = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data((0..<512).map { UInt8($0 % 251) })
let jpgB = Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data((0..<384).map { UInt8(($0 * 7) % 251) })

await MainActor.run {
    let ctx = ModelContext(sourceContainer)
    let group = GameGroup(name: "Favorites", review: "Top picks")
    ctx.insert(group)

    let g1 = Game(name: "Chrono Trigger", platform: "SNES", reviewTitle: "Timeless", status: .completed, isFavorite: true)
    g1.setArtwork(.poster, pngA)
    g1.setArtwork(.hero, jpgB)
    g1.groups = [group]

    let copy1 = PhysicalCopy(version: "JP", count: 1, notes: "CIB")
    copy1.setImages([pngA, jpgB])
    copy1.game = g1
    ctx.insert(copy1)
    ctx.insert(g1)

    let g2 = Game(name: "Chrono Cross", platform: "PS1", status: .playing)
    // Intentionally reuse pngA to verify SHA-256 deduplication across games
    g2.setArtwork(.poster, pngA)
    ctx.insert(g2)

    let acc = LinkedAccount(provider: .playstation, externalAccountId: "76561198000000001", displayName: "PlayerOne")
    ctx.insert(acc)
    let rec = ExternalGameRecord(provider: .playstation, externalAccountId: "76561198000000001",
                                 titleId: "12345", titleName: "Chrono Trigger", platform: "PS5")
    rec.account = acc
    rec.game = g1
    ctx.insert(rec)

    try! ctx.save()
}

let archiveURL = tempRoot.appendingPathComponent("export.gamelogbackup")
let exportResult = try await Task { @MainActor in
    try await BackupArchiveV2.export(to: archiveURL, context: ModelContext(sourceContainer), atomic: true)
}.value
check(exportResult.bytes > 0, "v2 export wrote non-empty archive")
check(BackupArchiveV2.isV2Archive(at: archiveURL), "isV2Archive detects PK header")
let nonArchiveURL = tempRoot.appendingPathComponent("not-an-archive.json")
try Data("{}".utf8).write(to: nonArchiveURL)
check(!BackupArchiveV2.isV2Archive(at: nonArchiveURL), "v2 detection excludes legacy JSON")

let preview = try BackupArchiveV2.inspect(at: archiveURL)
check(preview.manifest.formatVersion == 2, "manifest.formatVersion == 2")
check(preview.manifest.gameCount == 2, "manifest.gameCount == 2")
check(preview.manifest.groupCount == 1, "manifest.groupCount == 1")
check(preview.manifest.accountCount == 1, "manifest.accountCount == 1")
check(preview.manifest.recordCount == 1, "manifest.recordCount == 1")
// pngA referenced 3 times + jpgB referenced 2 times => only 2 unique media entries!
check(preview.manifest.mediaCount == 2, "SHA-256 dedup yields mediaCount == 2 (got \(preview.manifest.mediaCount))")

// Import into fresh isolated MediaStore & ModelContainer
let mediaRoot2 = tempRoot.appendingPathComponent("Media2", isDirectory: true)
MediaStore.overrideRoot = mediaRoot2
let staging1 = tempRoot.appendingPathComponent("stage1", isDirectory: true)
try FileManager.default.createDirectory(at: staging1, withIntermediateDirectories: true)

let staged1 = try BackupArchiveV2.stageAndValidate(from: archiveURL, stagingDir: staging1)
check(staged1.reusedMediaCount == 0, "fresh MediaStore reuses 0 media")
let importedMediaCount = try BackupArchiveV2.commitStagedMedia(staged1.mediaMap)
check(importedMediaCount == 2, "committed 2 unique media files")

let (dto, _) = try BackupArchiveV2.toBackupDTO(payload: staged1.payload, mediaMap: staged1.mediaMap)
let targetStore = tempRoot.appendingPathComponent("Target.store")
let targetContainer = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: targetStore)])
try await BackupImporter(modelContainer: targetContainer).applyDTO(dto, onProgress: { _, _ in }, coordinated: false)

await MainActor.run {
    let ctx = ModelContext(targetContainer)
    let games = (try? ctx.fetch(FetchDescriptor<Game>(sortBy: [SortDescriptor(\.name)]))) ?? []
    check(games.count == 2, "imported 2 games")
    if let ct = games.first(where: { $0.name == "Chrono Trigger" }) {
        check(ct.artwork(.poster) == pngA, "poster artwork lossless byte-for-byte")
        check(ct.artwork(.hero) == jpgB, "hero artwork lossless byte-for-byte")
        check(ct.copies.first?.resolvedImages == [pngA, jpgB], "physical copy photos lossless byte-for-byte")
    } else {
        check(false, "Chrono Trigger missing after import")
    }
    let accounts = (try? ctx.fetch(FetchDescriptor<LinkedAccount>())) ?? []
    let records = (try? ctx.fetch(FetchDescriptor<ExternalGameRecord>())) ?? []
    check(accounts.count == 1, "imported 1 account")
    check(records.count == 1 && records.first?.game?.name == "Chrono Trigger", "external record binding preserved")
}

// Re-stage against populated MediaStore -> should reuse both media files without rewriting
let staging2 = tempRoot.appendingPathComponent("stage2", isDirectory: true)
try FileManager.default.createDirectory(at: staging2, withIntermediateDirectories: true)
let staged2 = try BackupArchiveV2.stageAndValidate(from: archiveURL, stagingDir: staging2)
check(staged2.reusedMediaCount == 2, "populated MediaStore reuses 2 media files")

let damagedHash = MediaStore.sha256Hex(pngA)
let damagedURL = MediaStore.url(for: damagedHash)!
try Data("damaged local image".utf8).write(to: damagedURL)
let stagingRepair = tempRoot.appendingPathComponent("repair", isDirectory: true)
try FileManager.default.createDirectory(at: stagingRepair, withIntermediateDirectories: true)
let stagedRepair = try BackupArchiveV2.stageAndValidate(from: archiveURL, stagingDir: stagingRepair)
check(stagedRepair.reusedMediaCount == 1, "restore only reuses media with intact bytes")
let repairedCount = try BackupArchiveV2.commitStagedMedia(stagedRepair.mediaMap)
check(repairedCount == 1 && MediaStore.data(for: damagedHash) == pngA, "restore repairs the damaged local image from the archive")

let oldArchive = try Data(contentsOf: archiveURL)
try Data("damaged source image".utf8).write(to: damagedURL)
do {
    _ = try await BackupArchiveV2.export(to: archiveURL, context: ModelContext(targetContainer))
    check(false, "export must reject damaged original media")
} catch {
    check((try? Data(contentsOf: archiveURL)) == oldArchive, "a failed export preserves the previous backup")
}
try pngA.write(to: damagedURL)


// 3. v1 JSON compatibility check (encode -> decode -> applyDTO)
let v1Data = try await MainActor.run {
    let ctx = ModelContext(sourceContainer)
    let games = try ctx.fetch(FetchDescriptor<Game>())
    let groups = try ctx.fetch(FetchDescriptor<GameGroup>())
    return try BackupManager.encode(games: games, groups: groups)
}
let v1DTO = try BackupManager.decode(v1Data)
let v1Store = tempRoot.appendingPathComponent("V1Target.store")
let v1Container = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: v1Store)])
try await BackupImporter(modelContainer: v1Container).applyDTO(v1DTO, onProgress: { _, _ in }, coordinated: false)
await MainActor.run {
    let ctx = ModelContext(v1Container)
    let games = (try? ctx.fetch(FetchDescriptor<Game>())) ?? []
    check(games.count == 2, "v1 JSON compatibility imported 2 games")
}

// Optional I/O benchmark with 1 GiB of distinct synthetic media. Run the
// compiled test with GAMELOG_TEST_LARGE_BACKUP=1 and an isolated test home.
if ProcessInfo.processInfo.environment["GAMELOG_TEST_LARGE_BACKUP"] == "1" {
    guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
          home.contains("isolated-home"),
          URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath()
            == URL(fileURLWithPath: home).resolvingSymlinksInPath() else {
        fatalError("large backup benchmark requires an isolated test home")
    }
    UserDefaults.standard.set(false, forKey: UserCustomization.autoBackupKey)
    AutoBackup.recoveredBackupDirectory = tempRoot.appendingPathComponent("LargeBackups")
    defer { AutoBackup.recoveredBackupDirectory = nil }
    MediaStore.overrideRoot = tempRoot.appendingPathComponent("LargeMediaSource")
    let largeSource = try ModelContainer(for: schema, configurations: [
        ModelConfiguration(url: tempRoot.appendingPathComponent("LargeSource.store"))
    ])
    let largeSourceContext = ModelContext(largeSource)
    let mediaCount = 64
    let mediaSize = 16 * 1024 * 1024
    var expectedHashes = Set<String>()
    for index in 0..<mediaCount {
        try autoreleasepool {
            let game = Game(name: "Synthetic game \(index)", reviewBody: "Review \(index)")
            let bytes = Data(repeating: UInt8(index), count: mediaSize)
            let hash = try MediaStore.put(bytes)
            game.coverHash = hash
            largeSourceContext.insert(game)
            expectedHashes.insert(hash)
        }
    }
    try largeSourceContext.save()
    let largeArchive = tempRoot.appendingPathComponent("Large.gamelogbackup")
    let start = ContinuousClock.now
    let result = try await BackupArchiveV2.export(to: largeArchive, context: largeSourceContext)
    let exported = ContinuousClock.now
    MediaStore.overrideRoot = tempRoot.appendingPathComponent("LargeMediaTarget")
    let largeTarget = try ModelContainer(for: schema, configurations: [
        ModelConfiguration(url: tempRoot.appendingPathComponent("LargeTarget.store"))
    ])
    try await AutoBackup().importBackup(fromFile: largeArchive, into: ModelContext(largeTarget), requestAccess: false)
    let restored = ContinuousClock.now
    let restoredGames = try ModelContext(largeTarget).fetch(FetchDescriptor<Game>())
    let restoredHashes = Set(restoredGames.compactMap(\.coverHash))
    check(restoredGames.count == mediaCount && restoredHashes == expectedHashes
          && restoredGames.allSatisfy { $0.reviewBody.hasPrefix("Review ") },
          "large archive restores all games, reviews and media references")
    for hash in expectedHashes {
        let intact = autoreleasepool {
            MediaStore.data(for: hash).map { MediaStore.sha256Hex($0) == hash } ?? false
        }
        check(intact, "large archive restores bytes for \(hash.prefix(12))")
    }
    print("Large archive bytes: \(result.bytes); export: \(start.duration(to: exported)); restore: \(exported.duration(to: restored))")
}

print("BackupArchiveV2Test: \(passed) PASS / \(failed) FAIL")
if failed > 0 { exit(1) }
