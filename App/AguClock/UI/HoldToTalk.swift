import SwiftUI
import UIKit

/// 按住手势：包一个 UILongPressGestureRecognizer(minimumPressDuration: 0)（5.1）。
/// SwiftUI 的按住手势在被系统打断时不保证回调结束，会出现「松手了还在录」，所以不用它。
struct HoldGesture: UIGestureRecognizerRepresentable {
    let onAction: (HoldAction) -> Void

    final class Coordinator {
        var start: CGPoint = .zero
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = 0
        g.allowableMovement = .greatestFiniteMagnitude
        return g
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let point = context.converter.location(in: .global)
        if recognizer.state == .began { context.coordinator.start = point }
        onAction(HoldAction.from(recognizer.state, dy: point.y - context.coordinator.start.y))
    }
}

/// 首页底部的主按钮。全程是同一个视图，放在 safeAreaInset(edge: .bottom) 里，不进 List。
struct HoldToTalkButton: View {
    let session: ListeningSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var holding: Bool { session.phase == .starting || session.phase == .listening }

    var body: some View {
        let cancelling = holding && session.inCancelZone
        Label(holding ? (cancelling ? "松开取消" : "松手确认 · 上滑取消") : "按住，告诉我几点叫你", systemImage: "mic.fill")
            .font(.headline.bold())
            .foregroundStyle(cancelling ? Theme.onDanger : Theme.onAccent)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Capsule().fill(cancelling ? Theme.danger : Theme.accent))
            .scaleEffect(cancelling && !reduceMotion ? 0.92 : 1)      // 减弱动态时只变色和文案
            .animation(reduceMotion ? nil : .spring(duration: 0.25), value: cancelling)
            .opacity(session.acceptsPress || holding ? 1 : 0.5)        // 收尾期间不可按（会话也会拒绝）
            .contentShape(Capsule())
            .gesture(HoldGesture { session.apply($0) })
            .sensoryFeedback(.start, trigger: session.phase == .listening) { _, new in new }   // 可以说了
            .sensoryFeedback(.warning, trigger: cancelling) { _, new in new }                  // 越过取消阈值震一下
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("按住说话设闹钟")
            .accessibilityHint("也可以用右上角的加号手动设")
            .accessibilityAddTraits(.isButton)
            .padding(.horizontal)
            .padding(.bottom, 8)
    }
}

/// 聆听层（9.4 朴素版）：纯文字转写、音量条、提示和取消态。盖在首页上、不拦触摸。
struct ListeningOverlay: View {
    let session: ListeningSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if session.showsOverlay {
            ZStack {
                Theme.scrim.ignoresSafeArea()
                VStack(spacing: 16) {
                    if let status = session.statusText {
                        Text(status)
                            .font(.headline)
                            .foregroundStyle(session.inCancelZone ? Theme.danger : .secondary)
                    }
                    Text(session.transcript.isEmpty ? " " : session.transcript)
                        .font(.title2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                    // 减弱动态时不画会动的音量条，只留「我在听…」
                    if session.phase == .listening && !reduceMotion {
                        LevelBar(level: session.level, tint: session.inCancelZone ? Theme.danger : Theme.accent)
                    }
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                .padding(.horizontal, 24)
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }
}

/// 一条随真实音量伸缩的条（B1b 换成波形）
private struct LevelBar: View {
    let level: Float
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            Capsule()
                .fill(tint)
                .frame(width: max(8, geo.size.width * CGFloat(level)))
                .frame(maxWidth: .infinity)
                .animation(.linear(duration: 0.1), value: level)
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}
