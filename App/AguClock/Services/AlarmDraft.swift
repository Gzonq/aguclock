import AguCore
import Foundation

enum NicknameChoice: Equatable { case inherit, custom(String) }
enum SentenceChoice: Equatable { case template, custom(String) }
/// `.recording(nil)` = 沿用这个闹钟现有的母带（编辑原声闹钟但没重录时用）
enum SoundChoice: Equatable { case defaultVoice, voice(UUID), recording(URL?) }
enum Origin { case app, siri, shortcut }

/// 发起方（表单、Intent）交给 AlarmService 的草稿（4.1）。id 由发起方生成一次，重试沿用。
struct AlarmDraft {
    var id: UUID
    var schedule: DraftSchedule
    var task: String?
    var nickname: NicknameChoice = .inherit
    var sentence: SentenceChoice = .template
    var sound: SoundChoice = .defaultVoice
    var origin: Origin = .app
}

/// save 的返回：实际用了什么声音。
enum SoundOutcome: Equatable { case target, systemVoice, defaultRingtone }

struct AlarmSummary: Equatable {
    var id: UUID
    var displayText: String
    var sound: SoundOutcome
    var fireDate: Date?
}

/// 一个闹钟的「配置」部分（用户能改的那些字段），值类型，用来比较「配置是否相同」和在替换流程里暂存新配置。
struct AlarmConfig: Equatable {
    var schedule: DraftSchedule
    var task: String?
    var nickname: NicknameChoice
    var sentence: SentenceChoice
    var isRecording: Bool
    var voiceID: UUID?
    var recordingFile: String?

    init(draft: AlarmDraft, existingRecording: String?) {
        schedule = draft.schedule
        let t = draft.task?.trimmingCharacters(in: .whitespacesAndNewlines)
        task = (t?.isEmpty ?? true) ? nil : t
        nickname = draft.nickname
        sentence = draft.sentence
        switch draft.sound {
        case .defaultVoice: isRecording = false; voiceID = nil; recordingFile = nil
        case .voice(let id): isRecording = false; voiceID = id; recordingFile = nil
        case .recording: isRecording = true; voiceID = nil; recordingFile = existingRecording
        }
    }

    init(item: AlarmItem) {
        switch item.kind {
        case .once:
            schedule = .once(year: item.year ?? 0, month: item.month ?? 0, day: item.day ?? 0,
                             hour: item.hour ?? 0, minute: item.minute ?? 0)
        case .weekly:
            schedule = .weekly(weekdayMask: item.weekdayMask, hour: item.hour ?? 0, minute: item.minute ?? 0)
        case .timer:
            schedule = .timer(minutes: item.timerMinutes ?? 0)
        }
        task = item.task
        nickname = item.nicknameModeRaw == "custom" ? .custom(item.nicknameCustom ?? "") : .inherit
        sentence = item.sentenceModeRaw == "custom" ? .custom(item.customSentence ?? "") : .template
        isRecording = item.soundKindRaw == "recording"
        voiceID = item.voiceID
        recordingFile = item.recordingFile
    }

    /// 写回模型的配置字段（不碰排程状态、铃声、预约字段）
    func apply(to item: AlarmItem) {
        item.year = nil; item.month = nil; item.day = nil; item.hour = nil; item.minute = nil
        item.weekdayMask = 0; item.timerMinutes = nil
        switch schedule {
        case let .once(y, m, d, h, mi):
            item.kindRaw = AlarmKind.once.rawValue
            item.year = y; item.month = m; item.day = d; item.hour = h; item.minute = mi
        case let .weekly(mask, h, mi):
            item.kindRaw = AlarmKind.weekly.rawValue
            item.weekdayMask = mask; item.hour = h; item.minute = mi
        case let .timer(minutes):
            item.kindRaw = AlarmKind.timer.rawValue
            item.timerMinutes = minutes
        }
        item.task = task
        switch nickname {
        case .inherit: item.nicknameModeRaw = "inherit"; item.nicknameCustom = nil
        case .custom(let s): item.nicknameModeRaw = "custom"; item.nicknameCustom = s
        }
        switch sentence {
        case .template: item.sentenceModeRaw = "template"; item.customSentence = nil
        case .custom(let s): item.sentenceModeRaw = "custom"; item.customSentence = s
        }
        item.soundKindRaw = isRecording ? "recording" : "voice"
        item.voiceID = voiceID
        item.recordingFile = recordingFile
    }

    /// 按第 6 节生成句子。全局称呼由调用方传入（跟随全局时用）。
    func phrase(globalNickname: String) -> Phrase {
        if case .custom(let s) = sentence { return SentenceTemplate.custom(s) }
        let name: String
        switch nickname {
        case .inherit: name = globalNickname
        case .custom(let s): name = s
        }
        switch schedule {
        case let .once(_, _, _, h, mi), let .weekly(_, h, mi):
            return SentenceTemplate.alarm(hour: h, minute: mi, nickname: name, task: task)
        case let .timer(minutes):
            return SentenceTemplate.timer(minutes: minutes, nickname: name, task: task)
        }
    }

    var isTimer: Bool { if case .timer = schedule { return true }; return false }

    /// 手写整句至少要有一个字或数字；全是标点和空白的念不出声（6.1），拒绝
    static func hasSpeakableContent(_ text: String) -> Bool {
        text.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }
}

enum AlarmServiceError: Error, Equatable {
    case invalid            // 校验没过（星期为空、时长越界、日期不合法、手写句子为空或太长）
    case pastTime           // 时间已经过了
    case notAuthorized      // 没有闹钟权限
    case timeout            // 到了截止时间还没发起预约
    case limitReached       // 系统闹钟到上限
    case scheduleFailed     // 预约抛错
    case saveFailed         // 数据库保存失败
    case ringing            // 正在响
    case aboutToRing        // 30 秒内就要响
    case notFound
    case notEditable        // 倒计时和已结束的闹钟不能改
    case listUnavailable    // 读不到系统闹钟列表
    case recordingFailed    // 复制录音失败
    case needsAuthorization // 改启用中的闹钟时没有权限（什么都没改）
    case voiceUnavailable   // 选的声音现在用不了
    case previewFailed      // 试听没合成出来（失败或超时）
    case noConsent          // 克隆类声音没有同意时间（7.7 同意的第二道检查）
    case voiceIsDefault     // 要删的「我的声音」还是默认声音
    case sampleFailed       // 「我的声音」的样本没保存下来

    /// 界面上的大白话
    var message: String {
        switch self {
        case .invalid: return "信息不完整：检查一下日期、星期，或句子里至少要有一个字"
        case .pastTime: return "时间已经过了，先改时间"
        case .notAuthorized: return "没有闹钟权限：已保存，开了权限会自动排上"
        case .timeout: return "这次太慢了，没设成，请再试一次"
        case .limitReached: return "系统里的闹钟到上限了，删掉一个再试"
        case .scheduleFailed: return "系统没接受这个闹钟，请再试一次"
        case .saveFailed: return "保存失败，请再试一次"
        case .ringing: return "它正在响，先停掉再改"
        case .aboutToRing: return "它马上就要响了，响完再改"
        case .notFound: return "这个闹钟已经不在了"
        case .notEditable: return "倒计时和已结束的闹钟不能改"
        case .listUnavailable: return "读不到系统闹钟列表，请稍后再试"
        case .recordingFailed: return "录音没保存下来，请再试一次"
        case .needsAuthorization: return "没有闹钟权限，这次没改。先在设置里打开闹钟权限"
        case .voiceUnavailable: return "这个声音现在用不了"
        case .previewFailed: return "试听没合成出来，请再试一次"
        case .noConsent: return "没有确认这是本人（或已取得同意）的声音，不能用它"
        case .voiceIsDefault: return "它是现在的默认声音。先在声音页选一个别的声音当默认，再来删除"
        case .sampleFailed: return "声音样本没保存下来，请再试一次"
        }
    }
}
