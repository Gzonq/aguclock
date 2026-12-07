import Foundation

/// 文件的位置（第 3.5 节、7.7）。铃声和母带只能经 RetiredResource 删除；临时文件用完即删、启动时清空；
/// 「我的声音」的样本由 saveMyVoice / deleteMyVoice / 启动清理管。根目录可注入，单测用临时目录。
struct SoundStore {
    let soundsDir: URL       // Library/Sounds
    let recordingsDir: URL   // Application Support/Recordings
    let tempDir: URL         // tmp/agu
    let samplesDir: URL      // Application Support/VoiceSamples（不进备份，保护级别保持系统默认）

    /// samplesDir 默认和母带目录放在同一个父目录下（Application Support/VoiceSamples）
    init(soundsDir: URL, recordingsDir: URL, tempDir: URL, samplesDir: URL? = nil) {
        self.soundsDir = soundsDir
        self.recordingsDir = recordingsDir
        self.tempDir = tempDir
        self.samplesDir = samplesDir ?? recordingsDir.deletingLastPathComponent().appendingPathComponent("VoiceSamples", isDirectory: true)
    }

    static let live: SoundStore = {
        let fm = FileManager.default
        let lib = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return SoundStore(soundsDir: lib.appendingPathComponent("Sounds", isDirectory: true),
                          recordingsDir: support.appendingPathComponent("Recordings", isDirectory: true),
                          tempDir: fm.temporaryDirectory.appendingPathComponent("agu", isDirectory: true))
    }()

    /// 建目录；铃声目录的保护级别设为 none（重启后未解锁也能读，V16）。
    /// 样本目录不进 iCloud 和电脑备份（0.1 第 15 条）；保护级别不动——最严的 .complete 会让锁屏时读不了样本。
    func prepare() {
        let fm = FileManager.default
        for dir in [soundsDir, recordingsDir, tempDir, samplesDir] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try? fm.setAttributes([.protectionKey: FileProtectionType.none], ofItemAtPath: soundsDir.path)
        var samples = samplesDir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? samples.setResourceValues(values)
    }

    /// 启动时清空临时文件：tmp/agu/ 整目录和 Library/Sounds/.tmp-*
    func clearTemporaryFiles() {
        let fm = FileManager.default
        try? fm.removeItem(at: tempDir)
        try? fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        for name in (try? fm.contentsOfDirectory(atPath: soundsDir.path)) ?? [] where name.hasPrefix(".tmp-") {
            try? fm.removeItem(at: soundsDir.appendingPathComponent(name))
        }
    }

    static func newFileName() -> String { "\(UUID().uuidString).caf" }

    func soundURL(_ name: String) -> URL { soundsDir.appendingPathComponent(name) }
    func sampleURL(_ name: String) -> URL { samplesDir.appendingPathComponent(name) }

    /// 样本目录里的文件（启动清理、调试页用）
    func sampleFiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: samplesDir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }
    func recordingURL(_ name: String) -> URL { recordingsDir.appendingPathComponent(name) }
    func newTempURL(ext: String = "caf") -> URL { tempDir.appendingPathComponent("\(UUID().uuidString).\(ext)") }

    func soundExists(_ name: String?) -> Bool {
        guard let name else { return false }
        return FileManager.default.fileExists(atPath: soundURL(name).path)
    }

    func recordingExists(_ name: String?) -> Bool {
        guard let name else { return false }
        return FileManager.default.fileExists(atPath: recordingURL(name).path)
    }

    /// 删除；文件本来就不在也算成功。只给 processRetired 用。
    func removeIfPresent(_ url: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        try fm.removeItem(at: url)
    }

    /// 调试页用：铃声目录里的文件（不含 .tmp-）
    func soundFiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: soundsDir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }
}
