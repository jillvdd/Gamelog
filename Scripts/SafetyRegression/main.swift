import Foundation
import AppKit
import Combine
import SwiftData
import SQLite3

// Runs against the real app sources, including AutoBackup; Security is replaced
// by MemorySecurity at link time. No production store, preferences or keys.
guard let suiteID = ProcessInfo.processInfo.environment["GAMELOG_TEST_BUNDLE_ID"],
      suiteID.hasPrefix("org.gamelog.safetytest."), Bundle.main.bundleIdentifier == suiteID,
      let fixedHome = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
      fixedHome.contains("isolated-home"),
      URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath() == URL(fileURLWithPath: fixedHome).resolvingSymlinksInPath() else {
    print("Refusing to run outside the isolated home and preferences domain created by Scripts/verify.py")
    exit(2)
}
let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Fixtures", isDirectory: true)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
UserDefaults.standard.set(false, forKey: UserCustomization.autoBackupKey)
let schema = Schema([Game.self, Completion.self, GameGroup.self, PhysicalCopy.self, LinkedAccount.self, ExternalGameRecord.self])
func memory() throws -> ModelContainer {
    try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
}
func disk(_ name: String) throws -> ModelContainer {
    let dir = root.appendingPathComponent(name, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return try ModelContainer(for: schema, configurations: [ModelConfiguration(url: dir.appendingPathComponent("GameLog.store"))])
}
var failures = 0
func check(_ name: String, _ value: Bool) {
    print("\(value ? "PASS" : "FAIL") \(name)")
    if !value { failures += 1 }
}
func games(_ container: ModelContainer) throws -> [Game] { try ModelContext(container).fetch(FetchDescriptor<Game>()) }

// A real process exit after a committed batch leaves the app's durable journal.
if let mode = CommandLine.arguments.dropFirst().first, mode.hasPrefix("crash-") {
    let db = try disk("interrupted")
    let context = ModelContext(db)
    if mode == "crash-setup" {
        for i in 0..<3 { context.insert(Game(name: "ORIGINAL-\(i)")) }
        try context.save()
        let backup = AutoBackup()
        let snapshot = try await backup.writeSnapshot(context: context)!
        let input = root.appendingPathComponent("incoming.json")
        try BackupManager.encode(games: (0..<60).map { Game(name: "NEW-\($0)") }, groups: []).write(to: input)
        let pinned = try ImportTransaction.stage(source: input, requestAccess: false, in: AutoBackup.backupDir)
        try ImportTransaction(id: UUID(), snapshot: snapshot, sourceDirectory: pinned.deletingLastPathComponent(), phase: .applying)
            .save(in: AutoBackup.backupDir)
    } else if mode == "crash-stop" {
        let transaction = try ImportTransaction.load(in: AutoBackup.backupDir)!
        let source = transaction.sourceDirectoryURL(in: AutoBackup.backupDir).appendingPathComponent("source.json")
        let scan = try StreamingBackupReader.scan(url: source)
        let header = try StreamingBackupReader.header(of: scan, url: source)
        try await BackupImporter(modelContainer: db).applyStreaming(url: source, requestAccess: false,
            scan: scan, groups: header.groups, accounts: header.accounts, records: header.records,
            onProgress: { done, _ in if done == 25 { _exit(73) } })
    } else {
        check("interrupted fixture contains committed partial library", try games(db).count == 25)
        let recovered = await AutoBackup().recoverIfNeeded(context: context)
        check("startup recovery succeeds for a nonempty partial library", recovered)
        check("startup restores all original games", try games(db).count == 3 && games(db).allSatisfy { $0.name.hasPrefix("ORIGINAL-") })
        check("recovered transaction is no longer pending", try ImportTransaction.load(in: AutoBackup.backupDir) == nil)
    }
    exit(failures == 0 ? 0 : 1)
}

// App language must control preformatted dates even when the host uses another language.
let uiDate = Date(timeIntervalSince1970: 1_780_300_800) // 2026-06-01, independent of test data
check("English UI dates use month names", L10n.date(uiDate, date: .long, language: "en").contains("June"))
check("Chinese UI dates use localized month", L10n.date(uiDate, date: .long, language: "zh-Hans").contains("6月"))
check("Japanese UI dates use localized month", L10n.date(uiDate, date: .long, language: "ja").contains("6月"))
check("Activity cards follow app language", PlayActivity.dayText(uiDate, language: "zh-Hans").contains("月"))

do {
    let db = try memory()
    let context = ModelContext(db)
    let game = Game(name: "Cross-version Switch library", platform: "Switch")
    context.insert(game)
    for (platform, value) in [("Switch", 10.0), ("Nintendo Switch", 20.0), ("", 30.0)] {
        let copy = PhysicalCopy(version: platform, platform: platform, estValueEn: value)
        context.insert(copy)
        copy.game = game
    }
    try context.save()
    let ranks = ValueRankings.byPlatform(games: [game], language: "en")
    check("collectible estimates on old and current Switch names share one ranking row",
          ranks.count == 1 && ranks.first?.label == "Nintendo Switch" && ranks.first?.value == 60)
}


// Only app-owned abandoned sessions may be removed; active and foreign files survive.
do {
    let parent = root.appendingPathComponent("cache-fixture", isDirectory: true)
    let owned = parent.appendingPathComponent("com.abcleg.GameLog", isDirectory: true)
    let active = owned.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let abandoned = owned.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let otherProcess = owned.appendingPathComponent(UUID().uuidString, isDirectory: true)
    for dir in [active, abandoned, otherProcess] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    let foreign = parent.appendingPathComponent("OtherApp-unsaved.tmp")
    try Data("foreign".utf8).write(to: foreign)
    try String(ProcessInfo.processInfo.processIdentifier).write(to: otherProcess.appendingPathComponent(".owner"), atomically: true, encoding: .utf8)
    AppTemporaryFiles.clearAbandonedSessions(in: owned, keeping: active)
    check("cache preserves foreign sibling files", FileManager.default.fileExists(atPath: foreign.path))
    check("cache preserves current exports", FileManager.default.fileExists(atPath: active.path))
    check("cache preserves another live process's exports", FileManager.default.fileExists(atPath: otherProcess.path))
    check("cache removes only abandoned owned sessions", !FileManager.default.fileExists(atPath: abandoned.path))
}

do {
    let target = root.appendingPathComponent("atomic.json")
    try AtomicFile.write(Data("old".utf8), to: target)
    do { try AtomicFile.commit(root.appendingPathComponent("missing"), to: target); check("commit failure reported", false) }
    catch { check("commit failure reported", true) }
    check("failed commit leaves old file intact", try Data(contentsOf: target) == Data("old".utf8))
    try AtomicFile.write(Data("new".utf8), to: target)
    check("atomic commit replaces complete file", try Data(contentsOf: target) == Data("new".utf8))
}

for text in ["inf", "Infinity", "nan", "-1", "1e100"] {
    check("reject unsafe numeric input \(text)", NumericInput.parse(text) == nil)
}
check("normal decimal input unchanged", NumericInput.parse(" 12.5 ") == 12.5)
check("large finite price formatting does not trap", !NumericInput.editableText(1e100).isEmpty)
check("legacy infinite price can be opened and corrected", NumericInput.editableText(.infinity) == "inf")

let validGame = #"{"name":"Imported","aliases":[],"reviewTitle":"","reviewBody":"","groupNames":[],"completions":[]}"#
let valid = #"{"version":1,"exportedAt":"2026-01-01T00:00:00Z","groups":[],"games":["# + validGame + "]}"
let invalids: [(String, String)] = [
    ("missing root close", String(valid.dropLast())),
    ("trailing garbage", valid + "garbage"),
    ("wrong version type", valid.replacingOccurrences(of: "\"version\":1", with: "\"version\":false")),
    ("unsupported version", valid.replacingOccurrences(of: "\"version\":1", with: "\"version\":99")),
    ("wrong date type", valid.replacingOccurrences(of: "\"2026-01-01T00:00:00Z\"", with: "123")),
    ("missing separator", valid.replacingOccurrences(of: ",\"groups\"", with: "\"groups\"")),
    ("double comma", valid.replacingOccurrences(of: ",\"groups\"", with: ",,\"groups\"")),
    ("trailing array comma", valid.replacingOccurrences(of: "]}", with: ",]}")),
    ("duplicate root key", valid.replacingOccurrences(of: "\"version\":1", with: "\"version\":1,\"version\":1")),
    ("games null", valid.replacingOccurrences(of: "[" + validGame + "]", with: "null")),
    ("invalid base64", valid.replacingOccurrences(of: "\"name\":\"Imported\"", with: "\"name\":\"Imported\",\"coverBase64\":\"@@bad@@\""))
]
for (label, text) in invalids {
    let input = root.appendingPathComponent("bad.json")
    try Data(text.utf8).write(to: input)
    let db = try memory()
    let context = ModelContext(db)
    context.insert(Game(name: "KEEP")); try context.save()
    let backup = AutoBackup()
    var replacementStarted = false
    let replacementObserver = backup.$isReplacingLibrary.sink { if $0 { replacementStarted = true } }
    var rejected = false
    do { try await backup.importBackup(fromFile: input, into: context, requestAccess: false) }
    catch { rejected = true }
    replacementObserver.cancel()
    check("preflight rejects \(label)", rejected)
    check("preflight failure never enters the replacement UI phase: \(label)", !replacementStarted && backup.importProgress == nil)
    check("bad input never changes original library: \(label)", try games(db).map(\.name) == ["KEEP"])
    check("bad input never creates a destructive transaction: \(label)", try ImportTransaction.load(in: AutoBackup.backupDir) == nil)
}

// Import must be able to reproduce every referenced byte in its JSON rollback snapshot.
for artwork in [true, false] {
    for corrupt in [false, true] {
        let field = artwork ? "poster" : "photo 2"
        let label = "\(corrupt ? "corrupt" : "missing") \(field)"
        let db = try disk(label)
        let context = ModelContext(db)
        let game = Game(name: "KEEP \(label)")
        let copy = PhysicalCopy(version: "Box")
        context.insert(game)
        context.insert(copy)
        copy.game = game
        let first = Data("first photo".utf8)
        let expected = Data(label.utf8)
        let hash = try MediaStore.put(expected)
        let mediaURL = MediaStore.url(for: hash)!
        if artwork { game.coverHash = hash }
        else { copy.imageHashes = [try MediaStore.put(first), hash] }
        try context.save()
        let file = root.appendingPathComponent("previous-\(label).json")
        _ = try await BackupService.write(to: file, context: context)
        let previous = try Data(contentsOf: file)
        if corrupt { try Data("damaged".utf8).write(to: mediaURL) }
        else { try FileManager.default.removeItem(at: mediaURL) }

        // Unrelated legacy bytes must never satisfy the reference.
        if artwork { game.coverData = first } else { copy.images = [first] }
        try context.save()
        do {
            _ = try BackupManager.encode(games: [game], groups: [])
            check("manual export rejects \(label)", false)
        } catch {
            check("manual export identifies \(label)", error.localizedDescription.contains(hash)
                  && error.localizedDescription.contains(field))
        }
        do {
            _ = try await BackupService.write(to: file, context: context)
            check("rolling backup rejects \(label)", false)
        } catch {
            check("rolling backup preserves prior bytes for \(label)", try Data(contentsOf: file) == previous)
        }

        let backup = AutoBackup()
        var replacing = false
        let observer = backup.$isReplacingLibrary.sink { if $0 { replacing = true } }
        let incoming = root.appendingPathComponent("incoming-\(label).json")
        let incomingBytes = Data(valid.utf8)
        try incomingBytes.write(to: incoming)
        do {
            try await backup.importBackup(fromFile: incoming, into: context, requestAccess: false)
            check("import refuses incomplete snapshot for \(label)", false)
        } catch ImportError.snapshotFailed(let reason) {
            check("snapshot failure identifies \(label)", reason.contains(hash) && reason.contains(field))
        }
        observer.cancel()
        check("import never begins replacement for \(label)", !replacing)
        check("no replacement journal for \(label)", try ImportTransaction.load(in: AutoBackup.backupDir) == nil)
        check("import source file survives \(label)", try Data(contentsOf: incoming) == incomingBytes)
        let reader = ModelContext(db)
        let originals = try reader.fetch(FetchDescriptor<Game>())
        check("original game and media reference survive \(label)", originals.count == 1
              && originals.first?.name == game.name
              && (artwork ? originals.first?.coverHash : originals.first?.copies.first?.imageHashes.last) == hash)

        if artwork { game.coverData = expected } else { copy.images = [expected] }
        try context.save()
        _ = try await BackupService.write(to: file, context: context)
        let restored = try BackupManager.decode(Data(contentsOf: file)).games.first
        check("matching legacy bytes recover \(label)", artwork
              ? restored?.coverBase64 == expected.base64EncodedString()
              : restored?.copies?.first?.images == [first.base64EncodedString(), expected.base64EncodedString()])
    }
}

// A malformed element after the first batch is also rejected before any clear/save.
do {
    let input = root.appendingPathComponent("late-bad.json")
    let elements = Array(repeating: validGame, count: 26) + ["{\"name\":123}"]
    try Data((#"{"version":1,"exportedAt":"2026-01-01T00:00:00Z","groups":[],"games":["# + elements.joined(separator: ",") + "]}").utf8).write(to: input)
    let db = try memory(); let context = ModelContext(db)
    context.insert(Game(name: "KEEP")); try context.save()
    do { try await AutoBackup().importBackup(fromFile: input, into: context, requestAccess: false); check("late invalid DTO rejected", false) }
    catch { check("late invalid DTO rejected", true) }
    check("late invalid DTO leaves original persisted library intact", try games(db).map(\.name) == ["KEEP"])
}

do {
    let db = try memory(); let context = ModelContext(db)
    let account = LinkedAccount(provider: .playstation, externalAccountId: "only-account", displayName: "Only")
    let id = account.localId
    let record = ExternalGameRecord(provider: .playstation, externalAccountId: "only-account", titleId: "ONE", titleName: "Unlinked", platform: "PS5")
    context.insert(account); record.account = account; context.insert(record); try context.save()
    check("account-only library is protected", LibraryIntegrity.probe(context) == .nonEmpty(gameCount: 0, groupCount: 0))
    let input = root.appendingPathComponent("account-only.json")
    _ = try await BackupService.write(to: input, context: context)
    try await AutoBackup().importBackup(fromFile: input, into: context, requestAccess: false)
    let reader = ModelContext(db)
    check("own account-only backup imports successfully", try reader.fetchCount(FetchDescriptor<LinkedAccount>()) == 1)
    check("account-only restore preserves credential owner UUID", try reader.fetch(FetchDescriptor<LinkedAccount>()).first?.localId == id)
    check("account-only restore preserves unlinked source records", try reader.fetchCount(FetchDescriptor<ExternalGameRecord>()) == 1)
}

do {
    let db = try memory(); let context = ModelContext(db)
    let old = Date(timeIntervalSince1970: 1_000_000_000)
    let game = Game(name: "Dates", createdAt: old)
    let completion = Completion(platform: "PC", date: nil, degree: "test", createdAt: old)
    let copy = PhysicalCopy(version: "v1", createdAt: old)
    let group = GameGroup(name: "Group", createdAt: old)
    context.insert(game); context.insert(group); game.groups = [group]
    completion.game = game; copy.game = game; context.insert(completion); context.insert(copy); try context.save()
    completion.notes = "edited"
    check("completion edit commits", Persistence.commit(context))
    check("completion edit updates recent-edit timestamp", game.lastEditedAt > old)
    game.updatedAt = old; try context.save(); copy.notes = "edited"
    check("holding edit commits", Persistence.commit(context))
    check("holding edit updates recent-edit timestamp", game.lastEditedAt > old)
    let input = root.appendingPathComponent("dates.json")
    _ = try await BackupService.write(to: input, context: context)
    let backup = AutoBackup()
    var replacementStates: [Bool] = []
    let replacementObserver = backup.$isReplacingLibrary.removeDuplicates().sink { replacementStates.append($0) }
    try await backup.importBackup(fromFile: input, into: context, requestAccess: false)
    replacementObserver.cancel()
    check("successful import enters and leaves the replacement UI phase", replacementStates == [false, true, false])
    let restored = try games(db)[0]
    check("completion creation date survives restore", restored.completions[0].createdAt == old)
    check("holding creation date survives restore", restored.copies[0].createdAt == old)
    check("group creation date survives restore", restored.groups[0].createdAt == old)
}

for demoFirst in [true, false] {
    let db = try memory(); let context = ModelContext(db)
    let account = LinkedAccount(provider: .playstation, externalAccountId: "versions", displayName: "Versions")
    context.insert(account); try context.save()
    let demo = ExternalGameRecordDTO(titleId: "DEMO", conceptId: "SHARED", titleName: "Game Demo", platform: "PS5", versionType: .demo)
    let full = ExternalGameRecordDTO(titleId: "FULL", conceptId: "SHARED", titleName: "Game", platform: "PS5", versionType: .full)
    let importer = ImportCoordinator(modelContainer: db)
    _ = try await importer.importRecords([demoFirst ? demo : full], intoAccount: account.localId)
    _ = try await importer.importRecords([demoFirst ? full : demo], intoAccount: account.localId)
    check("demo/full remain separate in order \(demoFirst)", try games(db).count == 2)
    let records = try ModelContext(db).fetch(FetchDescriptor<ExternalGameRecord>())
    check("full record never inherits demo marker", records.first(where: { $0.titleId == "FULL" })?.game?.version == nil)
}

do {
    let db = try disk("snapshot")
    let context = ModelContext(db)
    let original = Data(repeating: 0x41, count: 2_000_000)
    let game = Game(name: "Blob", coverData: original)
    context.insert(game); try context.save()
    let store = db.configurations.first!.url
    let snapshot = try DatabaseSnapshot.capture(store: store, in: root)
    defer { try? FileManager.default.removeItem(at: snapshot.directory) }
    check("snapshot discovers actual external-data directory", FileManager.default.fileExists(atPath: DatabaseSnapshot.supportDirectory(for: snapshot.store).path))
    game.coverData = Data(repeating: 0x42, count: 2_000_000); try context.save()
    let clone = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: snapshot.store)])
    check("frozen backup reads original image after live image replacement", try games(clone).first?.coverData == original)
    check("live edit remains intact after snapshot", try games(db).first?.coverData != original)
}

do {
    let db = try memory(); let context = ModelContext(db)
    let game = Game(name: "Valid"); context.insert(game); try context.save()
    let file = root.appendingPathComponent("protected-rolling.json")
    _ = try await BackupService.write(to: file, context: context)
    let previous = try Data(contentsOf: file)
    let bad = Completion(platform: "PC", date: nil, degree: "test", playtime: .infinity)
    bad.game = game; context.insert(bad); try context.save()
    do { _ = try await BackupService.write(to: file, context: context); check("invalid legacy number fails export honestly", false) }
    catch { check("invalid legacy number fails export honestly", true) }
    check("failed encode never overwrites last good backup", try Data(contentsOf: file) == previous)
    let siblings = try FileManager.default.contentsOfDirectory(atPath: root.path)
    check("failed encode cleans partial temporary file", !siblings.contains(where: { $0.hasPrefix(".autobackup-tmp-") }))
    bad.playtime = 2; try context.save(); bad.playtime = .infinity
    check("model commit rejects non-finite hours", !Persistence.commit(context))
    check("save failure is surfaced", AppErrors.shared.issue != nil)
    AppErrors.shared.issue = nil
}

do {
    BackupDirty.mark(); let first = BackupDirty.revision
    BackupDirty.mark(); BackupDirty.clear(ifRevision: first)
    check("old backup cannot clear a newer dirty change", BackupDirty.isPending)
    BackupDirty.clear(ifRevision: BackupDirty.revision)
    check("matching backup clears pending revision", !BackupDirty.isPending)
    UserCustomization.setUsername("Changed name")
    check("customization alone marks backup pending", BackupDirty.isPending)
    MemorySecurity.reset()
    UserDefaults.standard.set("legacy-key", forKey: "steamGridDBKey")
    MemorySecurity.deniedAdds = true
    let denied = ArtworkCredentials()
    check("failed service-key migration preserves old preference", UserDefaults.standard.string(forKey: "steamGridDBKey") == "legacy-key")
    check("failed service-key migration preserves editable value", denied.value == "legacy-key")
    MemorySecurity.deniedAdds = false
    let migrated = ArtworkCredentials()
    check("service-key migration retains usable key", migrated.value == "legacy-key")
    check("successful migration removes plaintext preference", UserDefaults.standard.object(forKey: "steamGridDBKey") == nil)
    check("service key stored only in keychain backend", try KeychainStore.get(owner: ArtworkCredentials.owner, kind: ArtworkCredentials.kind) == "legacy-key")
    AppErrors.shared.issue = nil
}

// Immutable input and recovery retry use the same production transaction path.
do {
    let source = root.appendingPathComponent("mutable-input.json")
    try Data(valid.utf8).write(to: source)
    let staged = try ImportTransaction.stage(source: source, requestAccess: false, in: AutoBackup.backupDir)
    defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
    try Data("externally replaced".utf8).write(to: source)
    check("staged import survives external source replacement", try Data(contentsOf: staged) == Data(valid.utf8))
}

do {
    let db = try memory(); let context = ModelContext(db)
    let backup = AutoBackup()
    UserCustomization.setUsername("")
    let snapshot = try await backup.writeSnapshot(context: context)!
    let snapshotBytes = try Data(contentsOf: snapshot)
    let staged = try ImportTransaction.stage(source: snapshot, requestAccess: false, in: AutoBackup.backupDir)
    let transaction = ImportTransaction(id: UUID(), snapshot: snapshot,
        sourceDirectory: staged.deletingLastPathComponent(), phase: .applying)
    context.insert(Game(name: "PARTIAL")); try context.save()
    UserCustomization.setUsername("Partial customization")
    try transaction.save(in: AutoBackup.backupDir)
    try FileManager.default.removeItem(at: snapshot)
    check("missing recovery anchor blocks startup", !(await backup.recoverIfNeeded(context: context)))
    check("failed recovery keeps explicit retry state", backup.recoveryFailure != nil)
    check("failed recovery keeps transaction durable", try ImportTransaction.load(in: AutoBackup.backupDir)?.phase == .applying)
    check("failed recovery never silently clears current data", try games(db).map(\.name) == ["PARTIAL"])
    do {
        try await backup.importBackup(Data(valid.utf8), into: context)
        check("failed recovery prevents another import", false)
    } catch { check("failed recovery prevents another import", true) }
    try AtomicFile.write(snapshotBytes, to: snapshot)
    check("recovery can be retried after anchor becomes available", await backup.recoverIfNeeded(context: context))
    check("trusted empty original library can be restored", try games(db).isEmpty)
    check("successful retry clears recovery lock", backup.recoveryFailure == nil)
    check("empty rollback restores absence of customization", UserDefaults.standard.string(forKey: UserCustomization.usernameKey) == nil)
}

do {
    let db = try memory(); let context = ModelContext(db)
    let psn = LinkedAccount(provider: .playstation, externalAccountId: "psn", displayName: "PSN")
    let xbox = LinkedAccount(provider: .xbox, externalAccountId: "xbox", displayName: "Xbox")
    context.insert(psn); context.insert(xbox); try context.save()
    let importer = ImportCoordinator(modelContainer: db)
    _ = try await importer.importRecords([ExternalGameRecordDTO(titleId: "42", titleName: "First Game", platform: "PS5")], intoAccount: psn.localId)
    _ = try await importer.importRecords([ExternalGameRecordDTO(titleId: "42", titleName: "Unrelated Game", platform: "Xbox One")], intoAccount: xbox.localId)
    check("equal title IDs from different providers never merge", try games(db).count == 2)
}

do {
    let db = try memory(); let context = ModelContext(db)
    let account = LinkedAccount(provider: .playstation, externalAccountId: "stale", displayName: "Stale")
    context.insert(account); try context.save()
    let generation = LibraryIOGate.shared.generation
    Persistence.invalidateQueuedEdits()
    do {
        _ = try await ImportCoordinator(modelContainer: db).importRecords(
            [ExternalGameRecordDTO(titleId: "OLD", titleName: "Stale response", platform: "PS5")],
            intoAccount: account.localId, expectedGeneration: generation)
        check("replacement rejects a stale network response", false)
    } catch { check("replacement rejects a stale network response", true) }
    check("stale network response never writes into replacement library", try games(db).isEmpty)
    let file = root.appendingPathComponent("non-game-only.json")
    _ = try await BackupService.write(to: file, context: context)
    let contents = BackupWriter.countContents(at: file)
    check("startup discovery recognizes account-only recovery data", contents.hasContent && contents.gameCount == 0 && contents.accountCount == 1)
}

actor GateProbe {
    var active = 0
    var maximum = 0
    var completed = 0
    func enter() { active += 1; maximum = max(maximum, active) }
    func leave() { active -= 1; completed += 1 }
    func result() -> (Int, Int) { (maximum, completed) }
}
do {
    let gate = LibraryIOGate()
    let probe = GateProbe()
    await withTaskGroup(of: Void.self) { group in
        for _ in 0..<20 {
            group.addTask {
                await gate.acquire()
                await probe.enter()
                try? await Task.sleep(nanoseconds: 2_000_000)
                await probe.leave()
                gate.release()
            }
        }
    }
    let (maximum, completed) = await probe.result()
    check("write gate admits only one concurrent operation", maximum == 1)
    check("write gate drains every queued operation", completed == 20)
}

// A manual request made before startup is ready reports contention without
// inventing pending write intent or reporting an I/O failure.
do {
    UserDefaults.standard.set(false, forKey: "backup.pendingWrite")
    let backup = AutoBackup()
    let result = await withCheckedContinuation { continuation in
        backup.writeNowWithStatus { continuation.resume(returning: $0) }
    }
    check("manual backup reports busy before startup gate opens", result == .busy)
    check("busy manual backup does not create pending intent", !BackupDirty.isPending)
}

// Real startup flow preserves the old rolling backup before changing versions.
do {
    let db = try disk("startup-backup")
    let context = db.mainContext
    context.insert(Game(name: "CURRENT")); try context.save()
    let old = try BackupManager.encode(games: [Game(name: "PREVIOUS")], groups: [])
    try AtomicFile.write(old, to: AutoBackup.backupFileURL)
    UserDefaults.standard.set("fixture-old", forKey: "backup.lastVersion")
    UserDefaults.standard.set(true, forKey: UserCustomization.autoBackupKey)
    BackupDirty.mark()
    let backup = AutoBackup()
    backup.setup(container: db)
    backup.performStartupCheck(context: context, currentVersion: "fixture-new")
    NotificationCenter.default.post(name: .gameLogFirstFrameReady, object: nil)
    let deadline = Date().addingTimeInterval(20)
    while BackupDirty.isPending && Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
    let pre = AutoBackup.backupDir.appendingPathComponent("GameLog-autobackup-pre-fixture-old.json")
    check("version change captures the exact previous rolling backup", try Data(contentsOf: pre) == old)
    let updated = try BackupManager.decode(Data(contentsOf: AutoBackup.backupFileURL))
    check("startup writes the current library after pre-version snapshot", updated.games.map(\.name) == ["CURRENT"])
    check("successful startup backup clears persisted dirty intent", !BackupDirty.isPending)
    check("version advances only after pre-version snapshot succeeds", UserDefaults.standard.string(forKey: "backup.lastVersion") == "fixture-new")
    await LibraryIOGate.shared.acquire()
    var firstWrite: AutoBackup.ManualWriteResult?
    backup.writeNowWithStatus { firstWrite = $0 }
    let overlap = await withCheckedContinuation { continuation in
        backup.writeNowWithStatus { continuation.resume(returning: $0) }
    }
    check("overlapping manual backup reports busy", overlap == .busy)
    LibraryIOGate.shared.release()
    let writeDeadline = Date().addingTimeInterval(20)
    while firstWrite == nil && Date() < writeDeadline { try await Task.sleep(nanoseconds: 50_000_000) }
    check("first manual backup completes after temporary contention", firstWrite == .saved)
    UserDefaults.standard.set(false, forKey: UserCustomization.autoBackupKey)
    backup.beginBackupSuppression()
    let busy = await withCheckedContinuation { continuation in
        backup.writeNowWithStatus { continuation.resume(returning: $0) }
    }
    check("manual backup reports busy during write suppression", busy == .busy)
    check("suppressed manual backup does not create pending intent", !BackupDirty.isPending)
    backup.endBackupSuppression()
    UserCustomization.setBannerTitle("Pending while disabled")
    check("disabled backup retains customization intent", BackupDirty.isPending)
    UserDefaults.standard.set(true, forKey: UserCustomization.autoBackupKey)
    let wrote = await withCheckedContinuation { continuation in
        backup.writeNowAsync { continuation.resume(returning: $0) }
    }
    check("enabling backup can flush pending changes immediately", wrote)
    let enabled = try BackupManager.decode(Data(contentsOf: AutoBackup.backupFileURL))
    check("customization-only change reaches the next backup", enabled.bannerTitle == UserCustomization.truncateBannerText("Pending while disabled"))
    UserDefaults.standard.set(false, forKey: UserCustomization.autoBackupKey)
    UserCustomization.setBannerTitle("Manual while automatic backup is disabled")
    let manual = await withCheckedContinuation { continuation in
        backup.writeNowAsync { continuation.resume(returning: $0) }
    }
    check("manual backup works when automatic backup is disabled", manual)
    let manualContents = try BackupManager.decode(Data(contentsOf: AutoBackup.backupFileURL))
    check("manual backup includes changes while automatic backup is disabled", manualContents.bannerTitle == UserCustomization.truncateBannerText("Manual while automatic backup is disabled"))

    // A manual write after an upgrade must snapshot the previous rolling file first,
    // even while automatic writes are disabled.
    let beforeUpgrade = try Data(contentsOf: AutoBackup.backupFileURL)
    UserDefaults.standard.set("manual-old", forKey: "backup.lastVersion")
    let upgradedBackup = AutoBackup()
    upgradedBackup.setup(container: db)
    upgradedBackup.performStartupCheck(context: context, currentVersion: "manual-new")
    NotificationCenter.default.post(name: .gameLogFirstFrameReady, object: nil)
    try await Task.sleep(nanoseconds: 2_300_000_000)
    UserCustomization.setBannerTitle("After upgrade")
    let afterUpgrade = await withCheckedContinuation { continuation in
        upgradedBackup.writeNowAsync { continuation.resume(returning: $0) }
    }
    check("manual backup succeeds after upgrade with automatic backup disabled", afterUpgrade)
    let preserved = AutoBackup.backupDir.appendingPathComponent("GameLog-autobackup-pre-manual-old.json")
    check("manual backup preserves the pre-upgrade rolling backup", try Data(contentsOf: preserved) == beforeUpgrade)
    let upgraded = try BackupManager.decode(Data(contentsOf: AutoBackup.backupFileURL))
    check("manual backup writes the post-upgrade library", upgraded.bannerTitle == "After upgrade")
}

// A default avatar/icon crop must fill its mask for portrait and landscape sources.
for (width, height) in [(100, 200), (200, 100)] {
    let sourceContext = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    sourceContext.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
    sourceContext.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let source = sourceContext.makeImage()!
    for kind in [CropKind.avatar, .icon] {
        let cropped = ImageCropSheet.renderCropped(source, canvasSide: 440, offset: .zero,
            scale: 1, maskSide: 440 * 0.85, kind: kind)!
        let bitmap = NSBitmapImageRep(cgImage: cropped.cgImageValue!)
        let side = kind.targetSize
        let edgeAlpha = [bitmap.colorAt(x: side / 20, y: side / 2)?.alphaComponent ?? 0,
                         bitmap.colorAt(x: side / 2, y: side / 20)?.alphaComponent ?? 0]
        check("default \(kind) crop fills mask for \(width)x\(height)", edgeAlpha.allSatisfy { $0 > 0.99 })
    }
}

// Commit 1 regressions: portable ImportTransaction, Persistence.perform cancellation,
// throwing StreamingBackupReader.read, and schema-tolerant PlatformMigration.sanitizeDatabase.
do {
    let dirA = root.appendingPathComponent("tx-container-a", isDirectory: true)
    let dirB = root.appendingPathComponent("tx-container-b", isDirectory: true)
    try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
    let snapshotA = dirA.appendingPathComponent("GameLog-autobackup-snapshot-rel.json")
    try Data("{}".utf8).write(to: snapshotA)
    let workspaceID = UUID().uuidString
    let workspaceA = dirA.appendingPathComponent(".imports/\(workspaceID)", isDirectory: true)
    try FileManager.default.createDirectory(at: workspaceA, withIntermediateDirectories: true)
    try ImportTransaction(id: UUID(), snapshot: snapshotA, sourceDirectory: workspaceA, phase: .applying).save(in: dirA)
    // Simulate iOS container UUID rotation by moving the journal into dirB.
    try FileManager.default.moveItem(at: ImportTransaction.location(in: dirA), to: ImportTransaction.location(in: dirB))
    let loaded = try ImportTransaction.load(in: dirB)
    check("ImportTransaction survives sandbox container rotation",
          loaded?.snapshotURL(in: dirB).lastPathComponent == snapshotA.lastPathComponent
              && loaded?.sourceDirectoryURL(in: dirB).lastPathComponent == workspaceID)
    let legacyJSON = #"{"id":"00000000-0000-0000-0000-000000000001","snapshot":"file:///tmp/old/snap.json","sourceDirectory":"file:///tmp/old/.imports/ws1","phase":"applying"}"#
    try Data(legacyJSON.utf8).write(to: ImportTransaction.location(in: dirB))
    let legacyLoaded = try ImportTransaction.load(in: dirB)
    check("ImportTransaction legacy absolute URL still loads",
          legacyLoaded?.snapshotFilename == "snap.json" && legacyLoaded?.sourceWorkspaceName == "ws1")
}

do {
    await LibraryIOGate.shared.acquire()
    var cancelled = false
    var ran = false
    await MainActor.run {
        Persistence.perform({ ran = true }, onCancelled: { cancelled = true })
        Persistence.invalidateQueuedEdits()
    }
    LibraryIOGate.shared.release()
    let deadline = Date().addingTimeInterval(2)
    while !cancelled && !ran && Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
    check("Persistence.perform invokes onCancelled when invalidated", cancelled && !ran)
}

do {
    let readerFile = root.appendingPathComponent("short-read.json")
    try Data("{}".utf8).write(to: readerFile)
    let fh = try FileHandle(forReadingFrom: readerFile)
    try fh.close()
    var threw = false
    do { _ = try StreamingBackupReader.read(fh, BackupByteRange(start: 0, end: 2)) }
    catch { threw = true }
    check("StreamingBackupReader.read throws Swift error on closed handle", threw)
}

do {
    let minDB = root.appendingPathComponent("minimal-zgame.store")
    var db: OpaquePointer?
    sqlite3_open(minDB.path, &db)
    sqlite3_exec(db, "CREATE TABLE ZGAME (Z_PK INTEGER PRIMARY KEY, ZNAME VARCHAR, ZPLATFORM VARCHAR);", nil, nil, nil)
    sqlite3_exec(db, "INSERT INTO ZGAME (Z_PK, ZNAME, ZPLATFORM) VALUES (1, NULL, NULL);", nil, nil, nil)
    sqlite3_close(db)
    let repaired = PlatformMigration.sanitizeDatabase(at: minDB)
    check("PlatformMigration.sanitizeDatabase repairs minimal schema without ZLOGOHORIZONTAL", repaired == 1)
}

// Commit 2 regressions: unbind preserves games across subsequent prune, purge preserves
// multi-account shared games, GameMerger transfers children safely, and linked records are never ignored.
do {
    let db = try memory()
    let context = ModelContext(db)
    let accA = LinkedAccount(provider: .playstation, externalAccountId: "a", displayName: "A")
    let accB = LinkedAccount(provider: .xbox, externalAccountId: "b", displayName: "B")
    let autoA = Game(name: "Auto A", status: .unclassified, isAutoCreated: true)
    let shared = Game(name: "Shared", status: .unclassified, isAutoCreated: true)
    let recA = ExternalGameRecord(provider: .playstation, externalAccountId: "a", titleId: "T-A", titleName: "Auto A", platform: "PS5")
    let recSharedA = ExternalGameRecord(provider: .playstation, externalAccountId: "a", titleId: "T-S1", titleName: "Shared", platform: "PS5")
    let recSharedB = ExternalGameRecord(provider: .xbox, externalAccountId: "b", titleId: "T-S2", titleName: "Shared", platform: "Xbox Series X|S")
    recA.account = accA; recA.game = autoA
    recSharedA.account = accA; recSharedA.game = shared
    recSharedB.account = accB; recSharedB.game = shared
    context.insert(accA); context.insert(accB); context.insert(autoA); context.insert(shared)
    context.insert(recA); context.insert(recSharedA); context.insert(recSharedB)
    try context.save()

    let purgeReport = try ExternalAccountBinder.purgeImportedData(accA, in: context)
    check("purge deletes only exclusive pristine games and keeps multi-account shared game",
          purgeReport.deletedGames == 1 && purgeReport.keptGames == 1 && shared.isLive)

    try ExternalAccountBinder.unbind(accB, in: context)
    let pruned = try ExternalAccountBinder.pruneOrphanImportGames(in: context)
    check("unbind clears isAutoCreated so subsequent sync prune preserves games",
          pruned == 0 && shared.isLive && !shared.isAutoCreated)
}

do {
    let db = try memory()
    let context = ModelContext(db)
    let source = Game(name: "Source", reviewTitle: "SourceTitle", reviewBody: "SourceBody")
    let target = Game(name: "Target", reviewTitle: "TargetTitle", reviewBody: "")
    let comp = Completion(platform: "PC", date: nil, degree: "Clear")
    let copy = PhysicalCopy(version: "Std")
    let rec = ExternalGameRecord(provider: .nintendo, externalAccountId: "n1", titleId: "N-1",
                                 titleName: "Target Demo", platform: "Nintendo Switch", versionType: .demo)
    comp.game = source; copy.game = source; rec.game = source
    context.insert(source); context.insert(target); context.insert(comp); context.insert(copy); context.insert(rec)
    try context.save()

    let draft = ReviewMergeDraft(source: source, target: target)
    check("short conflict and blank long review resolve independently",
          !draft.isResolved && draft.long.result == "SourceBody")
    do {
        try GameMerger.merge(source, into: target, in: context)
        check("unresolved review rejected", false)
    } catch GameMerger.ReviewError.unresolved {
        check("unresolved review leaves both entries and their children intact",
              !context.hasChanges && comp.game === source && target.reviewBody.isEmpty)
    }

    var discarded = draft
    discarded.short.choice = .edit
    discarded.short.edited = "discard me"
    check("cancelled draft edits leave models untouched",
          discarded.isResolved && !draft.isResolved && !context.hasChanges && target.reviewTitle == "TargetTitle")

    var selected = draft
    selected.short.choice = .existing
    let fullText = String(repeating: "段落🌿\n", count: 300) + "  "
    target.reviewBody = fullText
    try context.save()
    do {
        try GameMerger.merge(source, into: target, in: context, reviews: selected)
        check("stale review rejected", false)
    } catch GameMerger.ReviewError.changed {
        check("stale decision leaves the latest review intact", !context.hasChanges && target.reviewBody == fullText)
    }

    selected = ReviewMergeDraft(source: source, target: target)
    selected.short.choice = .incoming
    check("second conflict requires its own choice", !selected.isResolved && selected.short.result == "SourceTitle")
    selected.short.choice = .edit
    selected.short.edited = "Edited short"
    selected.long.choice = .both
    let transaction = ModelContext(db)
    transaction.autosaveEnabled = false
    let entries = try transaction.fetch(FetchDescriptor<Game>())
    let pendingSource = entries.first { $0.name == "Source" }!
    let pendingTarget = entries.first { $0.name == "Target" }!
    try GameMerger.merge(pendingSource, into: pendingTarget, in: transaction, reviews: selected)
    // Force the production commit validation to reject the entire merge.
    let pendingCopy = try transaction.fetch(FetchDescriptor<PhysicalCopy>())[0]
    pendingCopy.priceEn = -1
    check("failed merge commit rolls back", !Persistence.commit(transaction))
    let restored = try transaction.fetch(FetchDescriptor<Game>())
    check("failed merge preserves both original reviews and child ownership",
          restored.count == 2 && restored.first { $0.name == "Target" }?.reviewBody == fullText
              && restored.first { $0.name == "Target" }?.reviewTitle == "TargetTitle"
              && restored.first { $0.name == "Source" }?.reviewBody == "SourceBody"
              && pendingCopy.game?.name == "Source" && !transaction.hasChanges)

    let merged = try GameMerger.merge(source, into: target, in: context, reviews: selected)
    try context.save()
    check("resolved merge transfers children and preserves complete edited and combined reviews",
          merged.completions == 1 && merged.copies == 1 && merged.records == 1
              && comp.game?.persistentModelID == target.persistentModelID
              && copy.game?.persistentModelID == target.persistentModelID
              && rec.game?.persistentModelID == target.persistentModelID
              && target.reviewTitle == "Edited short" && target.reviewBody == fullText + "\n\nSourceBody")
    check("linked demo record isShownAsIgnored returns false", !rec.isShownAsIgnored)
}

// The startup prompt's selected snapshot must restore its own values, even
// when an older rolling JSON backup contains exactly the same number of games.
do {
    let previousBackupDir = AutoBackup.recoveredBackupDirectory
    let previousMediaRoot = MediaStore.overrideRoot
    let backupDir = root.appendingPathComponent("fast-recovery-backups")
    AutoBackup.recoveredBackupDirectory = backupDir
    MediaStore.overrideRoot = root.appendingPathComponent("fast-recovery-media")
    defer {
        AutoBackup.recoveredBackupDirectory = previousBackupDir
        MediaStore.overrideRoot = previousMediaRoot
    }
    let source = try disk("fast-recovery-source")
    let sourceContext = ModelContext(source)
    sourceContext.autosaveEnabled = false
    let media = Data("sample artwork".utf8)
    let game = Game(name: "Same game", reviewBody: "Friday review")
    game.setArtwork(.poster, media)
    sourceContext.insert(game)
    try sourceContext.save()
    let legacy = AutoBackup.backupFileURL
    _ = try await BackupService.write(to: legacy, context: sourceContext)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)],
                                          ofItemAtPath: legacy.path)
    game.reviewBody = "Sunday review"
    let completion = Completion(platform: "PC", date: .now, degree: "Complete", playtime: 20)
    completion.game = game
    sourceContext.insert(completion)
    try sourceContext.save()

    let snapshotURL = LocalSnapshotBackup.rollingSnapshotURL(in: backupDir)
    _ = try await LocalSnapshotBackup.writeSnapshot(to: snapshotURL, container: source, context: sourceContext)
    let selection = EmptyRestoreInfo.find(in: backupDir, legacyURL: legacy)!
    check("empty-library prompt selects the latest SQLite snapshot", selection.isSnapshot && selection.contents.gameCount == 1)
    let target = try disk("fast-recovery-target")
    try await AutoBackup().restoreFromAutoBackup(context: ModelContext(target), selected: selection)
    let restored = try games(target).first
    check("restore uses the selected snapshot values and artwork",
          restored?.reviewBody == "Sunday review" && restored?.completions.first?.playtime == 20
          && restored?.artwork(.poster) == media)

    game.reviewBody = "Monday review"
    try sourceContext.save()
    _ = try await LocalSnapshotBackup.writeSnapshot(to: snapshotURL, container: source, context: sourceContext)
    let afterReplacement = EmptyRestoreInfo.find(in: backupDir, legacyURL: legacy)
    check("a new snapshot atomically replaces the previous one", afterReplacement?.date != selection.date)
    do {
        try await AutoBackup().restoreFromAutoBackup(context: ModelContext(target), selected: selection)
        check("superseded confirmation rejected", false)
    } catch { check("superseded confirmation rejected", true) }
    check("superseded confirmation leaves existing records alone", try games(target).first?.reviewBody == "Sunday review")

    // iOS can request a fast snapshot on resigning active, independently of the
    // regular backup's empty-library check.
    try sourceContext.delete(model: Game.self)
    try sourceContext.save()
    let emptySnapshotBytes = try await LocalSnapshotBackup.writeSnapshot(
        to: snapshotURL, container: source, context: sourceContext
    )
    let afterEmptyCapture = try LocalSnapshotBackup.rolling(in: backupDir)
    check("empty fast snapshot preserves the newest restorable backup",
          emptySnapshotBytes == 0 && afterEmptyCapture.manifest.gameCount == 1
          && afterEmptyCapture.manifest.createdAt == afterReplacement?.date)

    try FileManager.default.removeItem(at: snapshotURL)
    let fallback = EmptyRestoreInfo.find(in: backupDir, legacyURL: legacy)!
    check("legacy rolling backups remain selectable", !fallback.isSnapshot)
    try await AutoBackup().restoreFromAutoBackup(context: ModelContext(target), selected: fallback)
    check("legacy automatic restore uses the selected file", try games(target).first?.reviewBody == "Friday review")

    sourceContext.insert(GameGroup(name: "Group without games"))
    try sourceContext.save()
    let groupSnapshotBytes = try await LocalSnapshotBackup.writeSnapshot(
        to: snapshotURL, container: source, context: sourceContext
    )
    let groupSnapshot = try LocalSnapshotBackup.rolling(in: backupDir)
    check("fast snapshot still accepts a library containing only groups",
          groupSnapshotBytes > 0 && groupSnapshot.contents.hasContent && groupSnapshot.contents.groupCount == 1)

    try sourceContext.delete(model: GameGroup.self)
    sourceContext.insert(LinkedAccount(provider: .playstation, externalAccountId: "snapshot-account", displayName: "Snapshot"))
    try sourceContext.save()
    let accountSnapshotBytes = try await LocalSnapshotBackup.writeSnapshot(
        to: snapshotURL, container: source, context: sourceContext
    )
    let accountSnapshot = try LocalSnapshotBackup.rolling(in: backupDir)
    check("fast snapshot still accepts a library containing only accounts",
          accountSnapshotBytes > 0 && accountSnapshot.contents.hasContent && accountSnapshot.contents.accountCount == 1
          && accountSnapshot.contents.groupCount == 0 && accountSnapshot.contents.gameCount == 0)
}

// Reopen in separate processes, rather than pretending an ordinary thrown error
// exercises the same failure as a terminated application.
for (mode, expected) in [("crash-setup", Int32(0)), ("crash-stop", Int32(73)), ("crash-recover", Int32(0))] {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    process.arguments = [mode]
    process.environment = ProcessInfo.processInfo.environment
    try process.run(); process.waitUntilExit()
    check("subprocess \(mode) exits as expected", process.terminationStatus == expected)
}

try? FileManager.default.removeItem(at: AppTemporaryFiles.directory)
UserDefaults.standard.removePersistentDomain(forName: suiteID)
print("SAFETY REGRESSION \(failures == 0 ? "PASSED" : "FAILED")")
exit(failures == 0 ? 0 : 1)
