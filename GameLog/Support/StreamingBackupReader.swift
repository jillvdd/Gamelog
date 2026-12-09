import CryptoKit
import Foundation

// MARK: - 流式备份读取器
//
// 动机（2026-09-23）：`JSONDecoder` 必须把整个备份一次性变成对象树，GB 级备份在 iOS 上
// 峰值内存 = 文件 + 约两倍的解码结构，必被 jetsam 终结 → 用户看到「无效或已损坏」。
// 本文件把「解码」换成「扫描」：按字节状态机扫过文件（固定窗口内存），`games` 数组元素
// 只记字节区间；其余顶层小字段同样只记区间。**任何备份体积下内存占用恒定**，
// 第二阶段再按区间逐游戏读取 + 解码 + 落库（见 `BackupImporter.applyStreaming`）。
//
// 兼容性口径与 `BackupManager.decode` 完全一致：必填键缺失抛 `DecodingError.keyNotFound`，
// 结构非法/截断抛 `DecodingError.dataCorrupted`——调用方按 `DecodingError` 统一归类
// （`importFailMessageForUser`），两条形同虚设的失败信息就此合一。
// compact（BackupWriter）与 prettyPrinted + sortedKeys（BackupManager.encode）两种输出都覆盖。

/// 备份文件内一个 JSON 值的字节闭区间（含首尾）。
struct BackupByteRange: Sendable {
    let start: Int
    let end: Int
    var count: Int { end - start + 1 }
}

/// 流式扫描第一阶段结果。
struct BackupScanResult: Sendable {
    let fileSize: Int
    /// `games` 键是否出现（缺失 = 非法备份，与 bulk 解码同口径报 keyNotFound）。
    var hasGamesKey = false
    var archiveDigest: String?
    var gameRanges: [BackupByteRange] = []
    /// `accounts` 键的区间；nil = 旧版备份不含账号段（与 bulk 解码的 Optional 同口径）。
    var accountsRange: BackupByteRange?
    /// `records` 键的区间；nil = 旧版备份不含记录段（导入时保持现状）。
    var recordsRange: BackupByteRange?
    var versionRange: BackupByteRange?
    var exportedAtRange: BackupByteRange?
    var groupsRange: BackupByteRange?
    var usernameRange: BackupByteRange?
    var avatarRange: BackupByteRange?
    var iconRange: BackupByteRange?
    var bannerTitleRange: BackupByteRange?
    var bannerSubtitleRange: BackupByteRange?
    var bannerBackgroundRange: BackupByteRange?
    var historyRange: BackupByteRange?
    var preferencesRange: BackupByteRange?
}

/// 用户定制六字段（与 `UserCustomization.applyCustomization` 参数一一对应）。
struct BackupCustomization: Sendable {
    var username: String?
    var avatarBase64: String?
    var iconBase64: String?
    var bannerTitle: String?
    var bannerSubtitle: String?
    var bannerBackgroundBase64: String?
}

/// `games` 之外的小顶层字段解码结果。
struct BackupHeaderData: Sendable {
    var groups: [GroupDTO]
    /// 绑定账号段；nil = 旧版备份不含该键（导入时保持现状，且恢复询问要提示需重新绑定）。
    var accounts: [LinkedAccountDTO]?
    /// 来源记录段；nil = 旧版备份不含该键（导入时保持现状）。
    var records: [ExternalRecordDTO]?
    var customization: BackupCustomization
    var preferences: BackupPreferences? = nil
    var history: TransferHistory? = nil
}


enum StreamingBackupReader {

    fileprivate static func corrupted(_ message: String) -> DecodingError {
        DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "GameLog backup: \(message)"))
    }

    /// 与 `BackupManager.decode` 同款解码器配置（iso8601 日期）。
    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    // MARK: - 第一阶段：扫描

    /// 分块扫过整个文件，产出各字段字节区间。内存峰值 = 1MB 窗口（复用单缓冲）。
    /// `onBytes`：已扫绝对字节（约每 1MB 一次，含 games 数组内部），供进度映射。
    static func scan(url: URL, onBytes: ((Int) -> Void)? = nil) throws -> BackupScanResult {
        // 用裸 fd 而非 FileHandle：FileHandle 自带预读缓冲，若与底层 POSIX read 混用会让
        // 内核偏移与 FileHandle 记录错位（实测尾部误判「unterminated string」）。这里全程自持 fd。
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw ImportError.backupUnreadable }
        defer { close(fd) }
        var st = stat()
        let fileSize = (fstat(fd, &st) == 0) ? Int(st.st_size) : 0
        var cursor = ScanCursor(fd: fd, fileSize: fileSize)
        return try cursor.scanTopLevel(onBytes: onBytes)
    }

    // MARK: - 第二阶段：按区间解码

    /// 小顶层字段 → `BackupHeaderData`（区间回读，均为小体量；单字段上限 64MB 防爆）。
    static func header(of scan: BackupScanResult, url: URL) throws -> BackupHeaderData {
        let fh: FileHandle
        do { fh = try FileHandle(forReadingFrom: url) }
        catch { throw ImportError.backupUnreadable }
        defer { try? fh.close() }
        func raw(_ range: BackupByteRange?, required: Bool, key: String) throws -> Data? {
            guard let range else {
                if required {
                    throw DecodingError.keyNotFound(AnyKey(key),
                        .init(codingPath: [], debugDescription: "GameLog backup: missing \(key)"))
                }
                return nil
            }
            guard range.count <= 64_000_000 else { throw corrupted("field \(key) exceeds 64MB") }
            return try read(fh, range)
        }
        let decoder = decoder()
        let version = try decoder.decode(Int.self, from: raw(scan.versionRange, required: true, key: "version")!)
        guard version == 1 else { throw corrupted("unsupported version") }
        _ = try decoder.decode(Date.self, from: raw(scan.exportedAtRange, required: true, key: "exportedAt")!)
        guard let groupsData = try raw(scan.groupsRange, required: true, key: "groups") else {
            throw corrupted("groups missing")
        }
        let groups = try decoder.decode([GroupDTO].self, from: groupsData)
        // accounts：键可以整体缺席（旧版备份）→ nil；存在就必须是数组。
        let accounts: [LinkedAccountDTO]?
        if let accountsData = try raw(scan.accountsRange, required: false, key: "accounts") {
            accounts = try decoder.decode([LinkedAccountDTO].self, from: accountsData)
        } else {
            accounts = nil
        }
        // records 同理缺省 → nil（旧版备份）；单字段 64MB 上限见 raw()（记录段是中小体量，
        // 真正的体积主体是 games，它走逐元素区间不受此限）。
        let records: [ExternalRecordDTO]?
        if let recordsData = try raw(scan.recordsRange, required: false, key: "records") {
            records = try decoder.decode([ExternalRecordDTO].self, from: recordsData)
        } else {
            records = nil
        }
        func str(_ range: BackupByteRange?, key: String) throws -> String? {
            guard let data = try raw(range, required: false, key: key) else { return nil }
            // 字段存在但值为 `null`（BackupWriter 对未设置项写 null）→ 解为 nil，
            // 不能按非可选 String 解（否则 valueNotFound）。
            return try decoder.decode(String?.self, from: data)
        }
        let customization = BackupCustomization(
            username: try str(scan.usernameRange, key: "username"),
            avatarBase64: try str(scan.avatarRange, key: "avatarBase64"),
            iconBase64: try str(scan.iconRange, key: "iconBase64"),
            bannerTitle: try str(scan.bannerTitleRange, key: "bannerTitle"),
            bannerSubtitle: try str(scan.bannerSubtitleRange, key: "bannerSubtitle"),
            bannerBackgroundBase64: try str(scan.bannerBackgroundRange, key: "bannerBackgroundBase64")
        )
        let preferences: BackupPreferences?
        if let prefsData = try raw(scan.preferencesRange, required: false, key: "preferences") {
            preferences = try decoder.decode(BackupPreferences?.self, from: prefsData)
        } else {
            preferences = nil
        }
        let history = try scan.historyRange.map {
            try decoder.decode(TransferHistory.self, from: read(fh, $0))
        }
        return BackupHeaderData(groups: groups, accounts: accounts, records: records,
                                customization: customization, preferences: preferences, history: history)
    }

    /// 单个游戏区间 → `GameDTO`（复用同一 FileHandle，按序 seek 读）。
    static func game(from fh: FileHandle, decoder: JSONDecoder, range: BackupByteRange) throws -> GameDTO {
        try decoder.decode(GameDTO.self, from: read(fh, range))
    }

    static func read(_ fh: FileHandle, _ range: BackupByteRange) throws -> Data {
        try fh.seek(toOffset: UInt64(range.start))
        guard let data = try fh.read(upToCount: range.count), data.count == range.count else {
            throw corrupted("file shrank during read (moved/truncated?)")
        }
        return data
    }

    private struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ stringValue: String) { self.stringValue = stringValue }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}

// MARK: - 字节扫描状态机
//
// 固定 1MB 窗口，消费即丢（绝对偏移单调递增，只记区间不留字节）。UTF-8 安全：所有判定
// 只针对 ASCII 单字节（引号/反斜杠/括号/冒号/逗号/数字母），多字节序列的每个字节都 ≥0x80，
// 不会撞 ASCII 定界符。

private struct ScanCursor {
    private let fd: Int32
    private let fileSize: Int
    private let window: Int
    // 单次预分配、反复复用的窗口缓冲：POSIX read 直接读进 buf 基址，避免每窗口新造
    // `[UInt8]`（FileHandle.read→Array 的分配抖动会让 libmalloc 攒下 ~1GB 脏页，iOS 上足以
    // 触发 jetsam —— 实测 1GB 备份旧实现扫描峰值 1.06GB）。复用后扫描峰值恒定 ≈ 窗口大小。
    private var buf: [UInt8]
    private var pos = 0         // 窗口内游标：下一个待读字节在 buf[pos]
    private var filled = 0      // buf 内有效字节数
    private var idx = 0         // buf[pos] 的绝对文件偏移（单调递增，供区间记录）
    private var eof = false
    private var digest = SHA256()

    fileprivate init(fd: Int32, fileSize: Int) {
        self.fd = fd
        self.fileSize = fileSize
        self.window = 1 << 20
        self.buf = [UInt8](repeating: 0, count: 1 << 20)
    }

    /// 窗口耗尽时补一窗（cur 保证仅在 pos>=filled 时调用，无残余字节需搬运）。
    private mutating func refill() throws {
        pos = 0
        filled = 0
        guard !eof else { return }
        var got = 0
        let readFD = fd, win = window   // 拷入局部，避免闭包捕获 self 与 buf 独占借用冲突
        let status: Int = buf.withUnsafeMutableBytes { raw in
            let base = raw.baseAddress!
            while got < win {
                let r = read(readFD, base + got, win - got)
                if r > 0 { got += r; continue }
                if r == 0 { return got }            // 真 EOF：返回已读到的尾窗字节（不可清零丢弃）
                if errno == EINTR { continue }      // 信号打断，重试
                return -1                           // 硬错误：调用方转 backupUnreadable
            }
            return got
        }

        if status < 0 { throw ImportError.backupUnreadable }
        if status == 0 { eof = true; return }
        buf.withUnsafeBytes { digest.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0.prefix(status))) }
        filled = status
    }

    /// 当前字节；nil = 文件结束。
    private mutating func cur() throws -> UInt8? {
        while pos >= filled {
            try refill()
            if eof { return nil }
        }
        return buf[pos]
    }

    private mutating func advance() { idx += 1; pos += 1 }

    private mutating func skipWS() throws {
        while let c = try cur() {
            if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D { advance() } else { break }
        }
    }

    private mutating func expect(_ byte: UInt8, what: String) throws {
        guard let c = try cur(), c == byte else { throw StreamingBackupReader.corrupted("expected \(what)") }
        advance()
    }

    /// Validate a JSON string without retaining large image/base64 values.
    private mutating func scanStringBody() throws {
        try expect(0x22, what: "string")
        while let c = try cur() {
            advance()
            if c == 0x22 { return }
            guard c >= 0x20 else { throw StreamingBackupReader.corrupted("control byte in string") }
            if c == 0x5C {
                guard let escape = try cur() else { throw StreamingBackupReader.corrupted("unfinished escape") }
                advance()
                if escape == 0x75 {
                    for _ in 0..<4 {
                        guard let hex = try cur(), (0x30...0x39).contains(hex) || (0x41...0x46).contains(hex) || (0x61...0x66).contains(hex) else {
                            throw StreamingBackupReader.corrupted("invalid unicode escape")
                        }
                        advance()
                    }
                } else if ![0x22, 0x5C, 0x2F, 0x62, 0x66, 0x6E, 0x72, 0x74].contains(escape) {
                    throw StreamingBackupReader.corrupted("invalid escape")
                }
            } else if c >= 0x80 {
                let continuation: Int
                let secondRange: ClosedRange<UInt8>
                switch c {
                case 0xC2...0xDF: continuation = 1; secondRange = 0x80...0xBF
                case 0xE0: continuation = 2; secondRange = 0xA0...0xBF
                case 0xE1...0xEC, 0xEE...0xEF: continuation = 2; secondRange = 0x80...0xBF
                case 0xED: continuation = 2; secondRange = 0x80...0x9F
                case 0xF0: continuation = 3; secondRange = 0x90...0xBF
                case 0xF1...0xF3: continuation = 3; secondRange = 0x80...0xBF
                case 0xF4: continuation = 3; secondRange = 0x80...0x8F
                default: throw StreamingBackupReader.corrupted("invalid UTF-8")
                }
                for offset in 0..<continuation {
                    guard let byte = try cur(), (offset == 0 ? secondRange : 0x80...0xBF).contains(byte) else {
                        throw StreamingBackupReader.corrupted("invalid UTF-8 continuation")
                    }
                    advance()
                }
            }
        }
        throw StreamingBackupReader.corrupted("unterminated string")
    }

    private mutating func readKey() throws -> String {
        // Keys are small. Decode escapes (including \\u0067ames) exactly as JSONDecoder does.
        try expect(0x22, what: "key")
        var bytes: [UInt8] = [0x22]
        var escaped = false
        while let c = try cur() {
            advance(); bytes.append(c)
            guard bytes.count <= 4096 else { throw StreamingBackupReader.corrupted("key too long") }
            if escaped { escaped = false; continue }
            if c == 0x5C { escaped = true; continue }
            if c == 0x22 { return try JSONDecoder().decode(String.self, from: Data(bytes)) }
        }
        throw StreamingBackupReader.corrupted("unterminated key")
    }

    /// A strict streaming grammar, including unknown fields. No whole-file allocation.
    private mutating func scanValue(depth: Int = 0) throws -> Int {
        guard depth < 128, let first = try cur() else { throw StreamingBackupReader.corrupted("invalid nesting/value") }
        if first == 0x22 {
            try scanStringBody()
        } else if first == 0x7B || first == 0x5B {
            let object = first == 0x7B
            let close: UInt8 = object ? 0x7D : 0x5D
            advance(); try skipWS()
            if try cur() == close { advance(); return idx }
            while true {
                if object { _ = try readKey(); try skipWS(); try expect(0x3A, what: ":"); try skipWS() }
                _ = try scanValue(depth: depth + 1)
                try skipWS()
                if try cur() == close { advance(); break }
                try expect(0x2C, what: ",")
                try skipWS()
            }
        } else {
            var bytes: [UInt8] = []
            while let c = try cur(), ![0x2C, 0x7D, 0x5D, 0x20, 0x09, 0x0A, 0x0D].contains(c) {
                bytes.append(c); advance()
                guard bytes.count <= 128 else { throw StreamingBackupReader.corrupted("scalar too long") }
            }
            guard !bytes.isEmpty else { throw StreamingBackupReader.corrupted("missing value") }
            _ = try JSONSerialization.jsonObject(with: Data(bytes), options: [.fragmentsAllowed])
        }
        return idx
    }

    fileprivate mutating func scanTopLevel(onBytes: ((Int) -> Void)?) throws -> BackupScanResult {
        var result = BackupScanResult(fileSize: fileSize)
        try skipWS(); try expect(0x7B, what: "backup object"); try skipWS()
        var keys = Set<String>()
        var lastReported = 0
        if try cur() == 0x7D { advance() }
        else {
            while true {
                let key = try readKey()
                guard keys.insert(key).inserted else { throw StreamingBackupReader.corrupted("duplicate root key") }
                try skipWS(); try expect(0x3A, what: ":"); try skipWS()
                if key == "games" {
                    result.hasGamesKey = true
                    try expect(0x5B, what: "games array"); try skipWS()
                    if try cur() == 0x5D { advance() }
                    else {
                        while true {
                            guard try cur() == 0x7B else { throw StreamingBackupReader.corrupted("game must be object") }
                            let start = idx
                            let end = try scanValue()
                            result.gameRanges.append(BackupByteRange(start: start, end: end - 1))
                            if idx - lastReported >= (1 << 20) { lastReported = idx; onBytes?(idx) }
                            try skipWS()
                            if try cur() == 0x5D { advance(); break }
                            try expect(0x2C, what: ", between games"); try skipWS()
                        }
                    }
                } else {
                    let start = idx
                    let end = try scanValue()
                    let range = BackupByteRange(start: start, end: end - 1)
                    switch key {
                    case "version": result.versionRange = range
                    case "exportedAt": result.exportedAtRange = range
                    case "groups": result.groupsRange = range
                    case "accounts": result.accountsRange = range
                    case "records": result.recordsRange = range
                    case "username": result.usernameRange = range
                    case "avatarBase64": result.avatarRange = range
                    case "iconBase64": result.iconRange = range
                    case "bannerTitle": result.bannerTitleRange = range
                    case "bannerSubtitle": result.bannerSubtitleRange = range
                    case "bannerBackgroundBase64": result.bannerBackgroundRange = range
                    case "history": result.historyRange = range
                    case "preferences": result.preferencesRange = range
                    default: break
                    }
                }
                try skipWS()
                if try cur() == 0x7D { advance(); break }
                try expect(0x2C, what: ", between fields"); try skipWS()
            }
        }
        try skipWS()
        guard try cur() == nil else { throw StreamingBackupReader.corrupted("trailing content") }
        guard result.hasGamesKey else { throw StreamingBackupReader.corrupted("missing games") }
        onBytes?(fileSize)
        result.archiveDigest = digest.finalize().map { String(format: "%02x", $0) }.joined()
        return result
    }
}
