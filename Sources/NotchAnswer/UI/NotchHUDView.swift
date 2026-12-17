import AppKit
import NotchAnswerCore
import SwiftUI

/// Compact black capsule beside the camera housing.
///
/// States: one white dot = screen captured; two pulsing white dots = reading
/// and answering; then the answer in the system menu-bar font (regular weight,
/// exactly how macOS renders menu-bar text).
struct NotchHUDView: View {
    let model: HUDModel

    /// The font macOS itself uses for menu-bar items (SF Pro, regular, menu-bar size).
    static let menuBarFont = Font(NSFont.menuBarFont(ofSize: 0))

    private var isVisible: Bool { model.state != .idle }
    private var alignment: Alignment { model.anchor == .besideNotch ? .leading : .center }
    private var scaleAnchor: UnitPoint { model.anchor == .besideNotch ? .leading : .center }

    var body: some View {
        pill
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .opacity(isVisible ? 1 : 0)
            .scaleEffect(isVisible ? 1 : 0.82, anchor: scaleAnchor)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var pill: some View {
        content
            .padding(.horizontal, isDots ? 10 : 11)
            .frame(minWidth: model.pillHeight, minHeight: model.pillHeight, maxHeight: model.pillHeight)
            .background(Capsule(style: .continuous).fill(Color.black))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    }

    private var isDots: Bool { model.state == .capturing || model.state == .working }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .idle:
            Color.clear.frame(width: 6, height: 6)
        case .capturing:
            Dot()
                .transition(.opacity)
        case .working:
            WorkingDots()
                .transition(.opacity)
        case .answer(let text, let confidence):
            Text(text)
                .font(Self.menuBarFont)
                .foregroundStyle(Self.tint(for: confidence))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .transition(.opacity)
        case .error(let code):
            Text("! \(code)")
                .font(Self.menuBarFont)
                .foregroundStyle(Color(red: 1.0, green: 0.48, blue: 0.42))
                .lineLimit(1)
        }
    }

    /// Subtle confidence tint on otherwise menu-bar-white text.
    static func tint(for confidence: AnswerConfidence) -> Color {
        switch confidence {
        case .high: Color(red: 0.55, green: 0.93, blue: 0.64)
        case .medium: Color(red: 1.0, green: 0.82, blue: 0.45)
        case .low: Color.white.opacity(0.62)
        }
    }
}

/// A 6pt white dot.
private struct Dot: View {
    var body: some View {
        Circle()
            .fill(Color.white)
            .frame(width: 6, height: 6)
    }
}

/// Two white dots breathing in alternation while OCR + the model run.
private struct WorkingDots: View {
    /// System "Reduce motion": two steady dots instead of pulsing ones.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            HStack(spacing: 4) { Dot(); Dot() }
        } else {
            pulsing
        }
    }

    private var pulsing: some View {
        HStack(spacing: 4) {
            Dot()
                .phaseAnimator([true, false]) { dot, bright in
                    dot.opacity(bright ? 1 : 0.35)
                } animation: { _ in .easeInOut(duration: 0.5) }
            Dot()
                .phaseAnimator([false, true]) { dot, bright in
                    dot.opacity(bright ? 1 : 0.35)
                } animation: { _ in .easeInOut(duration: 0.5) }
        }
    }
}
