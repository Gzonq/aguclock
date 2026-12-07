import SwiftUI

/// 颜色 token（第 9.1 节）。代码只通过这里引用 Assets 里的颜色集，不写色值。
enum Theme {
    static let bg = Color("bg")
    static let accent = Color("AccentColor")
    /// 橙色底上的文字和图标
    static let onAccent = Color("onAccent")
    /// 取消态、错误、红色标注
    static let danger = Color("danger")
    static let onDanger = Color("onDanger")
    /// 「猜的」字段、黄色标注
    static let warnBg = Color("warnBg")
    static let warnText = Color("warnText")
    /// 聆听时压暗背景
    static let scrim = Color("scrim")
    /// AlarmKit 响铃界面的 tintColor（V18：命名颜色能否在系统进程里解析，真机验证）
    static let alarmTint = Color("AccentColor")
}
