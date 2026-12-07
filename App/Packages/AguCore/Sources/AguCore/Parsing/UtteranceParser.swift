/// 中文语音设闹钟的规则解析器（第 5.2 节，第 4 版）。
/// 总原则：不改写句子。只在原句里「认出并吃掉」时间片段；事项取没被吃掉的原始字符，一个字都不改。
/// 处理顺序本身是规格，每一步只在还没被吃掉的文字上匹配。
import Foundation

public enum UtteranceParser {
    // MARK: 记号

    /// N：阿拉伯数字串（最多 4 位）或中文数字
    private static let n = "(?:[0-9]{1,4}|[零一二两三四五六七八九十]+)"
    /// 时长里的数字：放宽识别（小数、百千、超长数字串），换算时从严判超出范围
    private static let looseN = "(?:[0-9]+(?:\\.[0-9]+)?|[零一二两三四五六七八九十百千]+(?:点[零一二两三四五六七八九十]+)?)"
    private static let d = "[一二三四五六日天]"                        // 星期字，不认阿拉伯数字
    private static let w = "(?:周|星期|礼拜)\(d)"                      // W
    private static let after = "(?:以后|之后|后)"                      // 后
    private static let periods = "凌晨|半夜|夜里|深夜|午夜|早上|早晨|清晨|一早|上午|中午|下午|傍晚|晚上|夜晚|晚间"
    /// 触发词的开头（用于右边界判断和「没听懂」判断）
    private static let triggerHead = "(?:再?(?:提醒|叫醒|(?:叫|喊|通知)(?:我|一下我)))"
    /// 时长的各段（第 1 步的匹配和换算共用）
    private static let durHour = "(?:\(looseN)个半小时|半个?小时|\(looseN)个?小时)"
    private static let durMinute = "(?:\(looseN)分钟|[一三]刻钟)"
    private static let durSecond = "\(looseN)秒"
    /// 一个钟点。省略「分」时分钟只接受两位阿拉伯数字、零X、不小于十的中文数
    private static let minutePart = "(?:\(n)分|[0-9]{2}|零[一二三四五六七八九]|[一二三四五六七八九]?十[一二三四五六七八九]?|半|一刻|三刻)"
    private static let clock = "(?:[0-9]{1,2}:[0-9]{2}|\(n)点(?:\(minutePart)|整(?=\(triggerHead)|的|$)|钟)?)"

    /// 片段开头的数，左边不能紧挨这些字（通则 4）
    private static let numberChars = "0123456789零一二两三四五六七八九十百千"
    private static let numberLeftBlock = numberChars + ".点"

    public static func parse(_ utterance: String, context: ParseContext) -> ParsedAlarm {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        cal.timeZone = context.timeZone
        let now = context.now
        let days = DayMath(cal: cal, now: now)
        let unrecognized = ParsedAlarm(schedule: nil, parts: ParsedParts(), task: nil, flags: [.unrecognized], spans: [])

        // 0. 预处理：全角转半角（逐字替换，只用于匹配）；空白不参与匹配；超过 100 个字符直接判没听懂
        let raw = Array(utterance)
        if utterance.trimmingCharacters(in: .whitespacesAndNewlines).count > 100 { return unrecognized }
        var text = Text(raw: raw, chars: raw.map(halfWidth))
        var flags = Set<ParseFlag>()
        var parts = ParsedParts()

        // 1. 时长（倒计时）：命中则第 2 到 7 步全部跳过
        let duration = "(?:\(durHour)(?:\(looseN)分钟?|\(durSecond))?|\(durMinute)(?:\(durSecond))?|\(durSecond))"
        if let hit = text.eat([
            "\(duration)\(after)",
            "再?过\(duration)",
            "(?:倒计时|计时|定时)\(duration)",
            "\(duration)的?(?:倒计时|计时)",
        ]) {
            parts.timerMinutes = durationMinutes(hit.text)
            var schedule: DraftSchedule?
            if let minutes = parts.timerMinutes, (1...1440).contains(minutes) {
                schedule = .timer(minutes: minutes)
            } else {
                flags.insert(.durationOutOfRange)
            }
            return finish(&text, schedule: schedule, parts: parts, flags: flags)
        }

        // 2. 重复规则：按先后顺序试，前面的命中了就不再试后面的
        var weekdayMask: Int?
        var period: Period?
        if let hit = text.eat(["(?:每个?)?\(w)(?:到|至)(?:\(w)|\(d))"]) {
            let ends = hit.text.compactMap(weekdayIndex)
            var mask = 0, i = ends.first!
            while true {
                mask |= 1 << (i - 1)
                if i == ends.last! { break }
                i = i % 7 + 1
            }
            weekdayMask = mask
        } else if let hit = text.eat([
            // 序列：星期字或阿拉伯数字 1 到 7（识别器会把「一三五」写成「135」）；末字紧跟「点」或冒号时还给钟点。
            // 汉字星期后面的数字串只要连着「点」或冒号就整串留给钟点（「每周一10点」不能吃成周一 + 0 点）；
            // 纯数字串末位后面跟 0、8、9 时不成立（「每周18点」退回一次性，「每周」留在事项里）
            "每个?(?:周|星期|礼拜)(?:[一二三四五六日天]+(?![点:])(?:[1-7]+(?![0-9]*[点:]))?|[1-7]+(?![点:089]))",
            "每个?\(w)(?:(?:和|跟|、|,)?\(w))*",                // 并列；分隔词可省
        ]) {
            weekdayMask = hit.text.compactMap(weekdayIndex).reduce(0) { $0 | 1 << ($1 - 1) }
            // 还完钟点后星期里仍有阿拉伯数字：和钟点可能连读（「每周13点」），星期一栏标黄
            if hit.index == 0, hit.text.contains(where: { "1234567".contains($0) }) {
                flags.insert(.dateGuessed)
            }
        } else if text.eat(["(?:每个?)?工作日"]) != nil {
            weekdayMask = 0b001_1111
        } else if text.eat(["(?:每个?)?周末"], notAfter: "这本下个") != nil {
            weekdayMask = 0b110_0000
        } else if let hit = text.eat(["每天|每日|每晚|每早"]) {
            weekdayMask = 0b111_1111
            if hit.text == "每晚" { period = .evening }
            if hit.text == "每早" { period = .morning }
        } else if text.eat(["天天"], notAfter: "今明后") != nil {
            weekdayMask = 0b111_1111
        }
        parts.weekdayMask = weekdayMask
        if weekdayMask != nil {
            // 命中之后，剩下的「每天」「天天」一并吃掉，不改变集合
            while text.eat(["每天"]) != nil || text.eat(["天天"], notAfter: "今明后") != nil {}
        }

        // 3. 日期（仅当第 2 步没命中）
        var date: Day?
        var bareWeekday = false, invalid = false
        var lateNightShifted = false   // 日期是深夜规则换来的
        if weekdayMask == nil {
            let isLateNight = cal.component(.hour, from: now) < 5   // 深夜规则
            let rightBoundary = "(?=\(periods)|早|晚|\(n)(?:点|:)|的|\(triggerHead)|$)"
            if let hit = text.eat([
                "(?:\(n)年)?\(n)月\(n)[号日]",
                "(?:下个?月|这个?月|本月)\(n)[号日]",
                "每个?月\(n)[号日]",
                "\(n)[号日]\(rightBoundary)",
                "大后天|今天|明天|后天|今早上?|今晚上?|明早上?|明晚上?",
                "\(n)天\(after)",
                "\(n)个?(?:周|星期|礼拜)\(after)",
                "(?:下下|下|这|本)个?\(w)",
                w,
                "(?:这|本|下)个?周末",
            ]) {
                let t = hit.text
                switch hit.index {
                case 0:
                    let g = groups("(?:(\(n))年)?(\(n))月(\(n))[号日]", t)
                    if let mo = ChineseNumber.value(g[2]), let dd = ChineseNumber.value(g[3]) {
                        if !g[1].isEmpty {
                            // 年份只认四位阿拉伯数字
                            if g[1].count == 4, let y = Int(g[1]), days.isValid(Day(year: y, month: mo, day: dd)) {
                                date = Day(year: y, month: mo, day: dd)
                            } else { invalid = true }
                        } else {
                            // 从今天起最近的一个真实存在的该月该日（今天也算）；落到今年以外标黄
                            date = (days.today.year...(days.today.year + 8))
                                .map { Day(year: $0, month: mo, day: dd) }
                                .first { days.isValid($0) && $0 >= days.today }
                            if date == nil { invalid = true }
                            else if date!.year != days.today.year { flags.insert(.dateGuessed) }
                        }
                    } else { invalid = true }
                case 1:
                    // 下个月 / 这个月 N 号：取指定的那个月，没有这一天则不合法
                    let dd = dayNumber(t) ?? 0
                    let m0 = days.today.month - 1 + (t.hasPrefix("下") ? 1 : 0)
                    let candidate = Day(year: days.today.year + m0 / 12, month: m0 % 12 + 1, day: dd)
                    if days.isValid(candidate) { date = candidate } else { invalid = true }
                case 2, 3:
                    // 从今天起最近的一个真实存在的该日（今天也算）。每个月 N 号：没有每月重复，按一次性处理并标黄
                    let dd = dayNumber(t) ?? 0
                    date = (0..<24).lazy.map { k -> Day in
                        let m0 = days.today.month - 1 + k
                        return Day(year: days.today.year + m0 / 12, month: m0 % 12 + 1, day: dd)
                    }.first { days.isValid($0) && $0 >= days.today }
                    if date == nil { invalid = true }
                    if hit.index == 2 { flags.insert(.dateGuessed) }
                case 4:
                    var offset: Int
                    switch t.prefix(2) {
                    case "今天", "今早", "今晚": offset = 0
                    case "明天", "明早", "明晚": offset = 1
                    case "后天": offset = 2
                    default: offset = 3  // 大后天
                    }
                    if isLateNight && !t.hasPrefix("今") {
                        offset -= 1
                        lateNightShifted = true
                        flags.insert(.dateGuessed)
                    }
                    date = days.today(plus: offset)
                    if t.hasPrefix("今早") || t.hasPrefix("明早") { period = .morning }
                    if t.hasPrefix("今晚") || t.hasPrefix("明晚") { period = .evening }
                case 5, 6:
                    if let k = ChineseNumber.value(t.prefix { !"天个周星礼".contains($0) }) {
                        date = days.today(plus: hit.index == 5 ? k : 7 * k)
                    } else { invalid = true }
                case 7, 8:
                    let target = weekdayIndex(t.last!)!, wi = days.todayWeekday
                    if t.hasPrefix("下下") { date = days.today(plus: 14 - wi + target) }
                    else if t.hasPrefix("下") { date = days.today(plus: 7 - wi + target) }
                    else if t.hasPrefix("这") || t.hasPrefix("本") { date = days.today(plus: target - wi) }
                    else { date = days.today(plus: (target - wi + 7) % 7); bareWeekday = true }
                default:
                    // 这周末 / 下周末 → 那一周的周六
                    date = days.today(plus: (t.hasPrefix("下") ? 13 : 6) - days.todayWeekday)
                    flags.insert(.dateGuessed)
                }
            }
        }
        if let date {
            (parts.year, parts.month, parts.day) = (date.year, date.month, date.day)
            parts.dateIsExplicit = true
        }

        // 4. 钟点和时段。时段优先顺序：紧贴钟点前面的；第 2、3 步带出的；句子里第一个时段词
        var clockTime: (hour: Int, minute: Int)?
        // 单字「早/晚」+ 不带分钟的中文「一点」是「早一些、晚一些」：时段不成立，「一点」也不算钟点（前一个字是「最」时「早/晚」本身就不算时段；「夜晚、傍晚」是完整时段词）
        text.hide("[早晚]一点(?!\(minutePart))", notAfter: "最夜傍")
        let clockRange = "\(clock)(?:(?:到|至|-|~)(?:\(periods))?\(clock))?"
        if let hit = text.eat(["(?:\(periods))\(clockRange)", "[早晚]\(clockRange)", clockRange], notAfterByPattern: [1: "最"]) {
            var t = Substring(hit.text)
            if let word = (periods.split(separator: "|") + ["早", "晚"]).first(where: { t.hasPrefix($0) }) {
                period = Period(String(word))
                t = t.dropFirst(word.count)
            }
            let first = String(t[t.firstMatch(of: try! Regex(clock))!.range])
            if let parsed = parseClock(first) { clockTime = parsed } else { invalid = true }
            text.clockEnd = hit.slotRange.upperBound
        }
        if period == nil, let hit = text.eat([periods]) { period = Period(hit.text) }

        // 9.（提前判断）完全没听懂：第 1 到 4 步一个片段都没命中，没有触发词，也没有「闹钟 / 提醒 / 倒计时」
        if text.fragments.isEmpty, !text.matchString.contains(try! Regex("\(triggerHead)|闹钟|倒计时")) {
            return unrecognized
        }

        // 5. 合法性
        if let c = clockTime, !(0...23).contains(c.hour) || !(0...59).contains(c.minute) { invalid = true }
        if invalid {
            if let c = clockTime, (0...23).contains(c.hour), (0...59).contains(c.minute) {
                (parts.hour, parts.minute) = (period.map { convert(c.hour, $0).0 } ?? c.hour, c.minute)
            }
            flags.insert(.invalidDateTime)
            return finish(&text, schedule: nil, parts: parts, flags: flags)
        }

        // 6. 小时换算 / 7. 缺项
        var hour: Int, minute: Int, crossDay = false
        var choices: [Int]?   // 没有时段且 1 到 11 点：候选小时（有事项提示时只剩一个）
        if let c = clockTime {
            (hour, minute) = c
            if let p = period {
                (hour, crossDay) = convert(hour, p)
            } else if hour == 12 {
                flags.insert(.ampmGuessed)  // 一律按中午
            } else if (1...11).contains(hour) {
                flags.insert(.ampmGuessed)
                let rest = text.uneatenMatchText
                if ["起床", "早饭", "早餐", "晨跑"].contains(where: rest.contains) { choices = [hour] }
                else if ["睡觉", "晚饭", "晚餐"].contains(where: rest.contains) { choices = [hour + 12] }
                else { choices = [hour, hour + 12] }
            }
        } else if let p = period {
            // 有时段没钟点：按时段给默认值；半夜、夜里没有默认值
            guard let preset = p.defaultHour else {
                flags.insert(.noTime)
                return finish(&text, schedule: nil, parts: parts, flags: flags)
            }
            (hour, minute) = (preset, 0)
            flags.insert(.timeGuessed)
        } else {
            flags.insert(.noTime)
            return finish(&text, schedule: nil, parts: parts, flags: flags)
        }
        /// 说了别的日子（或每周重复）时的猜法：有事项提示用提示，否则 1 到 5 点下午、6 到 11 点上午
        func otherDayHour(_ choices: [Int]) -> Int { choices.count == 1 ? choices[0] : (hour <= 5 ? hour + 12 : hour) }

        if let mask = weekdayMask {
            if let choices { hour = otherDayHour(choices) }
            // 跨日：星期集合整体后移一天（周日 → 周一）
            let shifted = crossDay ? ((mask << 1) | (mask >> 6)) & 0b111_1111 : mask
            parts.weekdayMask = shifted
            (parts.hour, parts.minute) = (hour, minute)
            return finish(&text, schedule: .weekly(weekdayMask: shifted, hour: hour, minute: minute), parts: parts, flags: flags)
        }

        var target: Day
        if let explicit = date {
            target = days.adding(crossDay ? 1 : 0, to: explicit)
            if let choices {
                if explicit == days.today && !lateNightShifted {
                    // 日期恰好是今天（不管怎么说的）：在今天的候选里取最早的将来时刻
                    if let h = choices.first(where: { days.fire(target, $0, minute)! > now }) {
                        hour = h
                    } else if bareWeekday {
                        target = days.adding(7, to: target)
                        hour = otherDayHour(choices)
                    } else {
                        hour = choices[0]  // 都过了：过期
                    }
                } else {
                    hour = otherDayHour(choices)
                }
            } else if bareWeekday, days.fire(target, hour, minute)! <= now {
                target = days.adding(7, to: target)  // 单独的 W 恰好是今天且已过 → 下周同一天
            }
        } else {
            // 没说日期：在今天和明天的候选里取最早的将来时刻（跨日不加天）
            let candidates = (0...1).flatMap { k in (choices ?? [hour]).map { (days.today(plus: k), $0) } }
            (target, hour) = candidates.first { days.fire($0.0, $0.1, minute)! > now } ?? candidates.last!
        }
        if lateNightShifted, days.fire(target, hour, minute)! <= now {
            target = days.adding(1, to: target)  // 深夜规则换来的日期换算后已过点 → 退回日历上的明天
        }
        (parts.year, parts.month, parts.day) = (target.year, target.month, target.day)
        (parts.hour, parts.minute) = (hour, minute)

        if days.fire(target, hour, minute)! <= now {
            flags.insert(.pastTime)
            return finish(&text, schedule: nil, parts: parts, flags: flags)
        }
        return finish(&text, schedule: .once(year: target.year, month: target.month, day: target.day, hour: hour, minute: minute), parts: parts, flags: flags)
    }

    // MARK: - 8. 事项

    private static let verb = "(?:设置|设定|添加|新建|设|定|订|建|加|来)"
    private static let polite = "(?:请|麻烦)?(?:帮我|给我)?"
    private static let trigger = "再?(?:提醒(?:我一下|一下我|我)?|(?:叫|喊|通知)(?:我一下|一下我|我)|叫醒我?)(?:一下|一次)?(?:去|要|该|记得)?"

    /// 吃掉连接残字，再从没被吃掉的原始字符里取事项，最后生成高亮片段。
    private static func finish(_ text: inout Text, schedule: DraftSchedule?, parts: ParsedParts, flags: Set<ParseFlag>) -> ParsedAlarm {
        text.eatConnectors()

        var keep = text.raw.indices.filter { !text.eaten[$0] }
        func current() -> String { String(keep.map { text.raw[$0] }) }
        func trim() {
            while let f = keep.first, isSpaceOrPunctuation(text.raw[f]) { keep.removeFirst() }
            while let l = keep.last, isSpaceOrPunctuation(text.raw[l]) { keep.removeLast() }
        }
        /// 按正则去掉一段：anchored 为 true 时只认开头
        func strip(_ pattern: String, prefixOnly: Bool = false) {
            let s = current(), regex = try! Regex(pattern)
            guard let m = prefixOnly ? s.prefixMatch(of: regex) : s.firstMatch(of: regex) else { return }
            let lo = s.distance(from: s.startIndex, to: m.range.lowerBound)
            keep.removeSubrange(lo..<(lo + s[m.range].count))
        }
        trim()
        strip("\(polite)\(verb)(?:一?个)?的?(?:闹钟|提醒|倒计时)", prefixOnly: true)   // 设闹钟套话，末尾的名词必须有
        if current().contains(try! Regex("的(?:闹钟|提醒|倒计时)$")) {                  // 首尾成对的套话一起剥
            strip("的(?:闹钟|提醒|倒计时)$")
            // 开头套话只有紧挨在一个时间片段前面时才剥（「加班的闹钟」的「加」后面是「班」，不剥）
            let s = current()
            if let m = s.prefixMatch(of: try! Regex("\(polite)\(verb)(?:一?个)?")) {
                var next = keep[s[m.range].count - 1] + 1
                while next < text.raw.count, text.raw[next].isWhitespace { next += 1 }
                if next < text.raw.count, text.eaten[next] { keep.removeFirst(s[m.range].count) }
            }
        }
        strip("\(polite)\(trigger)")                                                   // 第一处触发词，连同前面紧挨的礼貌前缀
        while true {                                                                   // 首尾清理，反复做到不再变化
            let before = keep
            trim()
            strip("的时候|我要|我得|要|该", prefixOnly: true)
            trim()
            strip("(?:的闹钟|的提醒|了|吧|啊)$")
            if keep == before { break }
        }
        if current().wholeMatch(of: try! Regex("\(polite)\(verb)(?:一?个)?的?")) != nil { keep = [] }  // 只剩套话残渣

        var spans = text.fragments.map { ParsedSpan(range: text.originalRange($0), kind: .time) }
        var i = 0
        while i < keep.count {
            var j = i
            while j + 1 < keep.count, keep[j + 1] == keep[j] + 1 { j += 1 }
            spans.append(ParsedSpan(range: keep[i]..<(keep[j] + 1), kind: .task))
            i = j + 1
        }
        spans.sort { $0.range.lowerBound < $1.range.lowerBound }
        return ParsedAlarm(schedule: schedule, parts: parts, task: keep.isEmpty ? nil : current(), flags: flags, spans: spans)
    }

    // MARK: - 小工具

    /// 时长片段换算成分钟。带「秒」、小数、百千、超过 4 位的数字串，或数字认不出 → nil（超出范围）。
    private static func durationMinutes(_ hit: String) -> Int? {
        var total = 0
        for m in hit.matches(of: try! Regex("\(durHour)|\(looseN)分钟?|[一三]刻钟|\(durSecond)")) {
            let token = String(hit[m.range])
            if token.hasSuffix("秒") { return nil }
            if token.hasPrefix("半") { total += 30; continue }
            if token.hasSuffix("刻钟") { total += token.hasPrefix("一") ? 15 : 45; continue }
            let number = token.prefix { !"个小分".contains($0) }
            guard !number.contains(where: { ".点百千".contains($0) }), number.count <= 4,
                  let value = ChineseNumber.value(number) else { return nil }
            if token.hasSuffix("个半小时") { total += value * 60 + 30 }
            else if token.hasSuffix("小时") { total += value * 60 }
            else { total += value }
        }
        return total
    }

    /// 「…N号 / N日」里的 N
    private static func dayNumber(_ t: String) -> Int? {
        ChineseNumber.value(String(t.dropLast().reversed().prefix { "0123456789零一二两三四五六七八九十".contains($0) }.reversed()))
    }

    /// 钟点片段 → 时分（不做范围检查）；数字认不出返回 nil。
    private static func parseClock(_ s: String) -> (hour: Int, minute: Int)? {
        if s.contains(":") {
            let parts = s.split(separator: ":")
            return (Int(parts[0])!, Int(parts[1])!)
        }
        let g = groups("(\(n))点(.*)", s)
        guard let h = ChineseNumber.value(g[1]) else { return nil }
        switch g[2] {
        case "", "钟", "整": return (h, 0)
        case "半": return (h, 30)
        case "一刻": return (h, 15)
        case "三刻": return (h, 45)
        default:
            guard let m = ChineseNumber.value(g[2].hasSuffix("分") ? String(g[2].dropLast()) : g[2]) else { return nil }
            return (h, m)
        }
    }

    /// 小时换算表（第 6 步）：返回换算后的小时，以及是否跨到次日。
    private static func convert(_ h: Int, _ p: Period) -> (Int, Bool) {
        if h >= 13 { return (h, false) }
        switch p {
        case .morning: return (h, false)
        case .noon: return (h == 1 || h == 2 ? h + 12 : h, false)
        case .afternoon: return ((1...11).contains(h) ? h + 12 : h, false)
        case .dawn: return (h == 12 ? 0 : h, false)
        case .evening: return (5...11).contains(h) ? (h + 12, false) : (h == 12 ? 0 : h, true)
        case .lateNight: return (6...11).contains(h) ? (h + 12, false) : (h == 12 ? 0 : h, true)
        }
    }

    /// 整段匹配并取出各捕获组（下标 0 是整段；没参与匹配的组是空串）。
    private static func groups(_ pattern: String, _ s: String) -> [String] {
        guard let m = s.wholeMatch(of: try! Regex(pattern)) else { return [] }
        return m.output.map { $0.substring.map(String.init) ?? "" }
    }

    /// 周一 = 1 … 周日 = 7（星期序列里的阿拉伯数字 1 到 7 也认）
    private static func weekdayIndex(_ c: Character) -> Int? {
        if let i = Array("一二三四五六").firstIndex(of: c) { return i + 1 }
        if let i = Array("1234567").firstIndex(of: c) { return i + 1 }
        return c == "日" || c == "天" ? 7 : nil
    }

    private static func halfWidth(_ c: Character) -> Character {
        guard c.unicodeScalars.count == 1, let v = c.unicodeScalars.first?.value else { return c }
        if v == 0x3000 { return " " }
        if (0xFF01...0xFF5E).contains(v), let s = Unicode.Scalar(v - 0xFEE0) { return Character(s) }
        return c
    }

    private static func isSpaceOrPunctuation(_ c: Character) -> Bool { c.isWhitespace || c.isPunctuation }

    // MARK: - 内部类型

    /// 句子和「哪些字已经被吃掉」。匹配只在非空白字符上做（通则 1），下标一律换回原句。
    private struct Text {
        let raw: [Character]       // 原始字符（事项从这里取）
        let chars: [Character]     // 转半角后（只用于匹配）
        let slots: [Int]           // 非空白字符在原句里的下标
        var eaten: [Bool]
        var fragments: [Range<Int>] = []   // 被吃掉的时间片段（slots 下标）
        var clockEnd: Int?                 // 钟点片段的结尾（slots 下标）

        init(raw: [Character], chars: [Character]) {
            self.raw = raw
            self.chars = chars
            slots = chars.indices.filter { !chars[$0].isWhitespace }
            eaten = Array(repeating: false, count: chars.count)
            hidden = eaten
        }

        /// 把匹配到的字藏起来，后面的步骤都匹配不到它们，事项里照样保留。
        mutating func hide(_ pattern: String, notAfter: String) {
            let m = masked, s = String(m)
            for match in s.matches(of: try! Regex(pattern)) {
                let lower = s.distance(from: s.startIndex, to: match.range.lowerBound)
                if lower > 0, notAfter.contains(m[lower - 1]) { continue }
                for k in lower..<(lower + s[match.range].count) { hidden[slots[k]] = true }
            }
        }

        /// 用于匹配的串：去掉空白，吃掉的字换成占位符（下标与 slots 对齐，任何模式都匹配不到占位符）
        var hidden: [Bool]                 // 不参与匹配、但也不算吃掉的字（留给事项）
        private var masked: [Character] { slots.map { eaten[$0] ? "\u{1}" : hidden[$0] ? "\u{2}" : chars[$0] } }
        var matchString: String { String(masked) }
        var uneatenMatchText: String { String(slots.filter { !eaten[$0] }.map { chars[$0] }) }

        func originalRange(_ r: Range<Int>) -> Range<Int> { slots[r.lowerBound]..<(slots[r.upperBound - 1] + 1) }

        /// 在多个模式里取起点最靠前、起点相同取最长的那个匹配（通则 2），吃掉并返回。
        /// notAfter：匹配起点左边那个字不能是这些字（Swift Regex 不支持后顾，所以在这里查）。另外按通则 4 检查数字的左边界。
        mutating func eat(_ patterns: [String], notAfter: String = "", notAfterByPattern: [Int: String] = [:]) -> (index: Int, text: String, slotRange: Range<Int>)? {
            let m = masked, s = String(m)
            var best: (index: Int, range: Range<Int>)?
            for (index, pattern) in patterns.enumerated() {
                for match in s.matches(of: try! Regex(pattern)) {
                    let lower = s.distance(from: s.startIndex, to: match.range.lowerBound)
                    let range = lower..<(lower + s[match.range].count)
                    guard !range.isEmpty else { continue }
                    if lower > 0 {
                        let left = m[lower - 1]
                        if notAfter.contains(left) || notAfterByPattern[index, default: ""].contains(left) { continue }
                        if UtteranceParser.numberChars.contains(m[lower]), UtteranceParser.numberLeftBlock.contains(left) { continue }
                    }
                    if best == nil || lower < best!.range.lowerBound
                        || (lower == best!.range.lowerBound && range.count > best!.range.count) {
                        best = (index, range)
                    }
                    break
                }
            }
            guard let best else { return nil }
            mark(best.range)
            return (best.index, String(m[best.range]), best.range)
        }

        private mutating func mark(_ r: Range<Int>) {
            for i in originalRange(r) { eaten[i] = true }
            fragments.append(r)
        }

        /// 连接残字一并吃掉（通则 5）：两个时间片段之间的「的」；钟点后面的「左右」「的时候」；时间片段前面的「请在」「在」。
        mutating func eatConnectors() {
            guard !fragments.isEmpty else { return }
            func isEaten(_ k: Int) -> Bool { k >= 0 && k < slots.count && eaten[slots[k]] }
            func spells(_ word: String, from k: Int) -> Bool {
                let w = Array(word)
                return k >= 0 && k + w.count <= slots.count
                    && (0..<w.count).allSatisfy { !eaten[slots[k + $0]] && chars[slots[k + $0]] == w[$0] }
            }
            for k in slots.indices where chars[slots[k]] == "的" && !eaten[slots[k]] && isEaten(k - 1) && isEaten(k + 1) {
                mark(k..<(k + 1))
            }
            if let end = clockEnd, let word = ["的时候", "左右"].first(where: { spells($0, from: end) }) {
                mark(end..<(end + word.count))
            }
            for f in fragments {
                if let word = ["请在", "在"].first(where: { spells($0, from: f.lowerBound - $0.count) }),
                   !(word == "在" && f.lowerBound >= 2 && chars[slots[f.lowerBound - 2]] == "现") {  // 「现在」不拆
                    mark((f.lowerBound - word.count)..<f.lowerBound)
                }
            }
        }
    }
}

private struct Day: Comparable {
    var year: Int, month: Int, day: Int
    static func < (a: Day, b: Day) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }
}

private enum Period {
    case dawn, lateNight, morning, noon, afternoon, evening

    init(_ word: String) {
        switch word {
        case "凌晨": self = .dawn
        case "半夜", "夜里", "深夜", "午夜": self = .lateNight
        case "中午": self = .noon
        case "下午", "傍晚": self = .afternoon
        case "晚上", "夜晚", "晚间", "晚": self = .evening
        default: self = .morning
        }
    }

    /// 有时段没钟点时的默认小时；半夜一组没有默认值
    var defaultHour: Int? {
        switch self {
        case .morning: 7
        case .noon: 12
        case .afternoon: 15
        case .evening: 20
        case .dawn: 5
        case .lateNight: nil
        }
    }
}

private struct DayMath {
    let cal: Calendar
    let now: Date

    var today: Day { day(of: now) }
    /// 今天是周几：周一 = 1 … 周日 = 7
    var todayWeekday: Int { (cal.component(.weekday, from: now) + 5) % 7 + 1 }

    func today(plus n: Int) -> Day { adding(n, to: today) }

    func adding(_ n: Int, to d: Day) -> Day {
        let start = cal.date(from: DateComponents(year: d.year, month: d.month, day: d.day))!
        return day(of: cal.date(byAdding: .day, value: n, to: start)!)
    }

    func isValid(_ d: Day) -> Bool {
        DateComponents(year: d.year, month: d.month, day: d.day).isValidDate(in: cal)
    }

    func fire(_ d: Day, _ hour: Int, _ minute: Int) -> Date? {
        ClockFace.date(year: d.year, month: d.month, day: d.day, hour: hour, minute: minute, calendar: cal)
    }

    private func day(of date: Date) -> Day {
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return Day(year: c.year!, month: c.month!, day: c.day!)
    }
}
