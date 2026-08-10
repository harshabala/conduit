import SwiftUI
import AppKit
import Combine

/// Design tokens mapped from root DESIGN.md (getdesign x.ai analysis).
/// Product shell is dark-first monochrome: near-black canvas, white ink, pill controls.
/// Native substitute for Universal Sans: SF Pro; mono captions use SF Mono tracked uppercase.
enum ConduitTheme {
    // MARK: - xAI palette (DESIGN.md)

    /// Shared canvas sRGB component (0.039 ≈ #0a0a0a) for SwiftUI Color + AppKit NSColor.
    static let canvasSRGB: CGFloat = 0.039
    /// Canvas #0a0a0a
    static let canvas = Color(srgb: canvasSRGB, g: canvasSRGB, b: canvasSRGB)
    /// AppKit twin of `canvas` (panel chrome, etc.).
    static var canvasNSColor: NSColor {
        NSColor(srgbRed: canvasSRGB, green: canvasSRGB, blue: canvasSRGB, alpha: 1)
    }
    /// Canvas soft #1a1c20
    static let canvasSoft = Color(srgb: 0.102, g: 0.110, b: 0.125)
    /// Canvas card #191919
    static let canvasCard = Color(srgb: 0.098, g: 0.098, b: 0.098)
    /// Canvas mid #363a3f
    static let canvasMid = Color(srgb: 0.212, g: 0.227, b: 0.247)
    /// Hairline #212327
    static let hairline = Color(srgb: 0.129, g: 0.137, b: 0.153)
    /// Ink #ffffff
    static let ink = Color.white
    /// Body #dadbdf
    static let body = Color(srgb: 0.855, g: 0.859, b: 0.875)
    /// Mute #7d8187
    static let mute = Color(srgb: 0.490, g: 0.506, b: 0.529)
    /// White primary fill
    static let primary = Color.white
    static let onPrimary = canvas
    /// Outline border translucent white
    static let outline = Color.white.opacity(0.25)
    /// Accent sunset (semantic / rare)
    static let accentSunset = Color(srgb: 1.0, g: 0.478, b: 0.090)
    static let accentDusk = Color(srgb: 0.486, g: 0.227, b: 0.929)

    // MARK: Semantic aliases (product code)

    static var bg: Color { canvas }
    static var bgElevated: Color { canvasCard }
    static var bgMuted: Color { canvasSoft }
    static var fg: Color { ink }
    static var fgSecondary: Color { body }
    static var fgTertiary: Color { mute }
    /// Primary brand action = white (xAI), not teal
    static var accent: Color { primary }
    static var accentSoft: Color { Color.white.opacity(0.08) }
    static var border: Color { hairline }
    static var success: Color { Color(srgb: 0.40, g: 0.85, b: 0.55) }
    static var warning: Color { accentSunset }
    static var danger: Color { Color(srgb: 0.95, g: 0.35, b: 0.35) }
    static var userBubble: Color { Color.white.opacity(0.10) }
    static var assistantBubble: Color { canvasSoft }
    static var systemBubble: Color { accentSunset.opacity(0.15) }

    // MARK: Metrics

    static let space1: CGFloat = 4
    static let space2: CGFloat = 8
    static let space3: CGFloat = 12
    static let space4: CGFloat = 16
    static let space5: CGFloat = 24

    /// Cards 8px (xAI rounded.sm)
    static let radiusCard: CGFloat = 8
    /// Fields 8px
    static let radiusField: CGFloat = 8
    static let radiusOuter: CGFloat = 12
    /// Pill controls — the entire interactive shape system
    static let radiusPill: CGFloat = 999

    static let pressScale: CGFloat = 0.97
    static let pressDuration: Double = 0.14
    static let easeOut = Animation.easeOut(duration: 0.18)
    static let minHitTarget: CGFloat = 44
    /// No drop shadows in xAI system
    static var shadowSoft: Color { Color.clear }

    static func reduceMotion() -> Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static var contentAnimation: Animation? {
        reduceMotion() ? .easeOut(duration: 0.01) : easeOut
    }

    static var pressAnimation: Animation {
        reduceMotion() ? .easeOut(duration: 0.01) : .easeOut(duration: pressDuration)
    }

    // MARK: Type helpers

    /// Section mono eyebrow (Geist Mono substitute: SF Mono, uppercase tracked)
    static func monoCaption(_ size: CGFloat = 11) -> Font {
        .system(size: size, weight: .regular, design: .monospaced)
    }

    static let monoTracking: CGFloat = 1.2
}

/// Tracks the system reduce-motion setting so long-lived presence surfaces
/// react when the user changes it without restarting Conduit.
final class ConduitMotionPreferences: ObservableObject {
    @Published private(set) var reduceMotion: Bool
    private var observer: NSObjectProtocol?

    init() {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refresh()
        }
    }

    deinit {
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    private func refresh() {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

// MARK: - Color helper

private extension Color {
    init(srgb r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1) {
        self.init(nsColor: NSColor(srgbRed: r, green: g, blue: b, alpha: a))
    }
}

// MARK: - Shared components (xAI: white pills / outline pills on dark)

struct StatusDot: View {
    let status: AppStatus

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .accessibilityHidden(true)
    }

    private var color: Color {
        switch status {
        case .ready: return ConduitTheme.success
        case .working, .starting: return ConduitTheme.warning
        case .error: return ConduitTheme.danger
        case .paused: return ConduitTheme.mute
        }
    }
}

struct ConduitCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(ConduitTheme.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ConduitTheme.canvasCard)
            .clipShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous)
                    .strokeBorder(ConduitTheme.hairline, lineWidth: 1)
            )
    }
}

struct PressableScaleStyle: ButtonStyle {
    var enabled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(
                configuration.isPressed && enabled && !ConduitTheme.reduceMotion()
                    ? ConduitTheme.pressScale
                    : 1
            )
            .animation(ConduitTheme.pressAnimation, value: configuration.isPressed)
            .opacity(enabled ? 1 : 0.45)
    }
}

/// White-filled pill (xAI primary / Sign Up style)
struct ConduitPrimaryButton: View {
    let title: String
    var systemImage: String? = nil
    var isLoading: Bool = false
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: {
            guard isEnabled, !isLoading else { return }
            action()
        }) {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.85)
                        .tint(ConduitTheme.onPrimary)
                        .accessibilityHidden(true)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.system(size: 13, weight: .regular))
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: ConduitTheme.minHitTarget)
            .padding(.horizontal, 16)
            .foregroundStyle(isEnabled ? ConduitTheme.onPrimary : ConduitTheme.mute)
            .background(isEnabled ? ConduitTheme.primary : ConduitTheme.canvasMid)
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressableScaleStyle(enabled: isEnabled && !isLoading))
        .allowsHitTesting(isEnabled && !isLoading)
        .disabled(!isEnabled || isLoading)
        .accessibilityLabel(isLoading ? "\(title), loading" : title)
        .accessibilityAddTraits(.isButton)
    }
}

/// Outline pill (default xAI interactive)
struct ConduitSecondaryButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .regular))
                .frame(maxWidth: .infinity)
                .frame(minHeight: ConduitTheme.minHitTarget)
                .padding(.horizontal, 14)
                .foregroundStyle(ConduitTheme.ink)
                .background(ConduitTheme.canvas)
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(ConduitTheme.outline, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(PressableScaleStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
    }
}

struct ConduitField: View {
    let title: String
    var help: String? = nil
    var isSecure: Bool = false
    @Binding var text: String

    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(ConduitTheme.monoCaption(10))
                .tracking(ConduitTheme.monoTracking)
                .foregroundStyle(ConduitTheme.mute)
                .accessibilityHidden(true)
            Group {
                if isSecure {
                    SecureField("", text: $text)
                } else {
                    TextField("", text: $text)
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 13, weight: .regular))
            .foregroundStyle(ConduitTheme.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: ConduitTheme.minHitTarget)
            .background(ConduitTheme.canvasSoft)
            .clipShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusField, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: ConduitTheme.radiusField, style: .continuous)
                    .strokeBorder(
                        focused ? ConduitTheme.outline : ConduitTheme.hairline,
                        lineWidth: focused ? 1.5 : 1
                    )
            )
            .focused($focused)
            .accessibilityLabel(title)
            .modifier(ConduitFieldAccessibility(help: help, text: text, isSecure: isSecure))
            if let help {
                Text(help)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(ConduitTheme.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Applies optional hint + value without empty-string noise for VoiceOver.
private struct ConduitFieldAccessibility: ViewModifier {
    let help: String?
    let text: String
    let isSecure: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if let help, !help.isEmpty {
            content
                .accessibilityHint(help)
                .accessibilityValue(accessibilityValue)
        } else {
            content
                .accessibilityValue(accessibilityValue)
        }
    }

    private var accessibilityValue: String {
        guard !text.isEmpty else { return "" }
        if isSecure { return "Entered" }
        return text
    }
}

struct SendIconButton: View {
    let isStreaming: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: {
            guard isEnabled else { return }
            action()
        }) {
            ZStack {
                Circle()
                    .fill(fillColor)
                    .frame(width: 40, height: 40)
                    .overlay(
                        Circle().strokeBorder(
                            isStreaming ? Color.clear : ConduitTheme.outline,
                            lineWidth: isStreaming ? 0 : 1
                        )
                    )
                Image(systemName: isStreaming ? "stop.fill" : "arrow.up")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isStreaming ? ConduitTheme.ink : ConduitTheme.onPrimary)
            }
            .frame(width: ConduitTheme.minHitTarget, height: ConduitTheme.minHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .allowsHitTesting(isEnabled)
        .help(isStreaming ? "Stop generating" : "Send")
        .accessibilityLabel(isStreaming ? "Stop generating" : "Send message")
    }

    private var fillColor: Color {
        if isStreaming { return ConduitTheme.danger }
        return isEnabled ? ConduitTheme.primary : ConduitTheme.canvasMid
    }
}

/// Mono uppercase section label (DESIGN.md caption-mono / eyebrow-mono).
struct ConduitEyebrow: View {
    let text: String
    var size: CGFloat = 11

    var body: some View {
        Text(text.uppercased())
            .font(ConduitTheme.monoCaption(size))
            .tracking(ConduitTheme.monoTracking)
            .foregroundStyle(ConduitTheme.mute)
            .textCase(.uppercase)
    }
}
