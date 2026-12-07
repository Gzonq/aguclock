import Testing
@testable import AguCore

// 第 6.2、6.3、6.4 节测试表，原样落成夹具（由脚本从设计文档逐行抽取）。「（空）」写成空串。

/// 6.2 表一 闹钟整句：钟面时间、称呼、事项、displayText、spokenText
let alarmSentenceCases: [(String, String, String, String, String)] = [
    ("07:00", "小王", "健身", "7点了，小王该健身了", "七点了，小王该健身了"),
    ("07:30", "小王", "起床", "7点半了，小王该起床了", "七点半了，小王该起床了"),
    ("07:05", "小王", "出门", "7点零5分了，小王该出门了", "七点零五分了，小王该出门了"),
    ("15:15", "小王", "吃药", "下午3点15分了，小王该吃药了", "下午三点十五分了，小王该吃药了"),
    ("14:00", "小王", "开会", "下午2点了，小王该开会了", "下午两点了，小王该开会了"),
    ("19:00", "", "参加活动", "晚上7点了，该参加活动了", "晚上七点了，该参加活动了"),
    ("12:00", "小王", "吃饭", "中午12点了，小王该吃饭了", "中午十二点了，小王该吃饭了"),
    ("22:10", "小王", "睡觉", "晚上10点10分了，小王该睡觉了", "晚上十点十分了，小王该睡觉了"),
    ("00:00", "小王", "抢票", "半夜12点了，小王该抢票了", "半夜十二点了，小王该抢票了"),
    ("04:00", "小王", "看球", "凌晨4点了，小王该看球了", "凌晨四点了，小王该看球了"),
    ("08:00", "小王", "", "8点了，小王，时间到了", "八点了，小王，时间到了"),
    ("08:00", "", "", "8点了，时间到了", "八点了，时间到了"),
    ("12:02", "", "该出发了", "中午12点零2分了，该出发了", "中午十二点零二分了，该出发了"),
]

@Test(arguments: alarmSentenceCases)
func alarmSentence(clock: String, nickname: String, task: String, display: String, spoken: String) {
    let parts = clock.split(separator: ":").map { Int($0)! }
    let phrase = SentenceTemplate.alarm(hour: parts[0], minute: parts[1], nickname: nickname, task: task.isEmpty ? nil : task)
    #expect(phrase == Phrase(display: display, spoken: spoken))
}

/// 6.2 表二 {时间} 的分界：钟面时间、显示、朗读
let timePhraseCases: [(String, String, String)] = [
    ("00:30", "半夜12点半", "半夜十二点半"),
    ("00:59", "半夜12点59分", "半夜十二点五十九分"),
    ("01:00", "凌晨1点", "凌晨一点"),
    ("02:02", "凌晨2点零2分", "凌晨两点零二分"),
    ("04:59", "凌晨4点59分", "凌晨四点五十九分"),
    ("05:00", "5点", "五点"),
    ("11:59", "11点59分", "十一点五十九分"),
    ("12:30", "中午12点半", "中午十二点半"),
    ("12:59", "中午12点59分", "中午十二点五十九分"),
    ("13:00", "下午1点", "下午一点"),
    ("17:59", "下午5点59分", "下午五点五十九分"),
    ("18:00", "晚上6点", "晚上六点"),
    ("22:22", "晚上10点22分", "晚上十点二十二分"),
    ("23:59", "晚上11点59分", "晚上十一点五十九分"),
]

@Test(arguments: timePhraseCases)
func timePhrase(clock: String, display: String, spoken: String) {
    let parts = clock.split(separator: ":").map { Int($0)! }
    #expect(TimeSpeech.phrase(hour: parts[0], minute: parts[1]) == Phrase(display: display, spoken: spoken))
}

/// 6.3 倒计时：分钟数、称呼、事项、displayText、spokenText
let timerSentenceCases: [(Int, String, String, String, String)] = [
    (15, "小王", "关火", "15分钟到啦，小王该关火了", "十五分钟到啦，小王该关火了"),
    (15, "", "关火", "15分钟到啦，该关火了", "十五分钟到啦，该关火了"),
    (15, "小王", "", "15分钟到啦", "十五分钟到啦"),
    (30, "小王", "收衣服", "半小时到啦，小王该收衣服了", "半小时到啦，小王该收衣服了"),
    (60, "小王", "吃药", "1小时到啦，小王该吃药了", "一小时到啦，小王该吃药了"),
    (90, "小王", "拿外卖", "1个半小时到啦，小王该拿外卖了", "一个半小时到啦，小王该拿外卖了"),
    (80, "小王", "接人", "1小时20分钟到啦，小王该接人了", "一小时二十分钟到啦，小王该接人了"),
    (120, "", "吃药", "2小时到啦，该吃药了", "两小时到啦，该吃药了"),
    (2, "小王", "翻面", "2分钟到啦，小王该翻面了", "两分钟到啦，小王该翻面了"),
    (150, "小王", "", "2个半小时到啦", "两个半小时到啦"),
]

@Test(arguments: timerSentenceCases)
func timerSentence(minutes: Int, nickname: String, task: String, display: String, spoken: String) {
    let phrase = SentenceTemplate.timer(minutes: minutes, nickname: nickname, task: task.isEmpty ? nil : task)
    #expect(phrase == Phrase(display: display, spoken: spoken))
}

/// 6.4 手写整句：displayText（原样）、spokenText
let customSentenceCases: [(String, String)] = [
    ("下午2点开会", "下午两点开会"),
    ("晚上12点睡觉", "晚上十二点睡觉"),
    ("19:30看比赛", "十九点三十分看比赛"),
    ("7点05分出门", "七点零五分出门"),
    ("12月2号交报告", "十二月二号交报告"),
    ("2点半起床啦", "两点半起床啦"),
    ("煮了15分钟，快关火啦！", "煮了十五分钟，快关火啦！"),
    ("记得买3瓶水", "记得买3瓶水"),
]

@Test(arguments: customSentenceCases)
func customSentence(display: String, spoken: String) {
    #expect(SentenceTemplate.custom(display) == Phrase(display: display, spoken: spoken))
}

/// 白名单外的数字原样保留：前面紧挨数字、小数点或「第」；「H点00分」整段不动；「2点30」只转能转的小时
@Test(arguments: [("煮2.5小时", "煮2.5小时"), ("第2点", "第2点"), ("12点00分", "12点00分"), ("2点30出门", "两点30出门")])
func normalizerLeavesNonWhitelisted(input: String, expected: String) {
    #expect(SpokenTextNormalizer.normalize(input) == expected)
}

@Test func hanziOutOfRangeFallsBack() {
    #expect(ChineseNumber.hanzi(120) == "120")
    #expect(ChineseNumber.hanzi(-1) == "-1")
}
