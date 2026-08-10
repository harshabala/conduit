import AppKit
import ConduitCore
import SwiftUI

final class AgentPresenceDockModel: ObservableObject {
    @Published var showNow = false
}

struct AgentPresenceDock: View {
    let snapshot: AgentPresenceSnapshot
    let captureLabel: String?
    let computerUseTarget: String?
    let isStreaming: Bool
    let onStop: () -> Void
    let onToggleCapture: () -> Void
    let onOpenDetails: () -> Void

    private let markSize: CGFloat = 34
    @StateObject private var motion = ConduitMotionPreferences()
    @StateObject private var dock = AgentPresenceDockModel()

    var body: some View {
        HStack(spacing: 9) {
            Button {
                dock.showNow.toggle()
            } label: {
                mark
                    .frame(width: markSize, height: markSize)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint("Shows what Conduit is doing now")
            .popover(isPresented: $dock.showNow, arrowEdge: .bottom) {
                AgentNowPopover(
                    snapshot: snapshot,
                    computerUseTarget: computerUseTarget,
                    isStreaming: isStreaming,
                    onStop: onStop,
                    onOpenDetails: {
                        dock.showNow = false
                        onOpenDetails()
                    }
                )
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ConduitTheme.ink)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if computerUseTarget != nil || isStreaming {
                Button("Stop", action: onStop)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ConduitTheme.ink)
                    .padding(.horizontal, 10)
                    .frame(minHeight: ConduitTheme.minHitTarget)
                    .background(ConduitTheme.canvas)
                    .clipShape(Capsule())
                    .overlay(Capsule().strokeBorder(ConduitTheme.outline, lineWidth: 1))
                    .buttonStyle(PressableScaleStyle())
                    .accessibilityLabel(computerUseTarget == nil ? "Stop response" : "Stop computer use")
            } else if captureLabel != nil {
                Button(action: onToggleCapture) {
                    Image(systemName: captureIsPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ConduitTheme.ink)
                        .frame(width: ConduitTheme.minHitTarget, height: ConduitTheme.minHitTarget)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(captureIsPaused ? "Resume capture" : "Pause capture")
            }
        }
        .padding(.horizontal, ConduitTheme.space3)
        .padding(.vertical, 8)
        .background(ConduitTheme.canvasSoft)
        .overlay(Rectangle().frame(height: 1).foregroundStyle(ConduitTheme.hairline), alignment: .top)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var mark: some View {
        let animated = ConduitMarkMotionPolicy.animates(
            state: snapshot.state,
            phase: snapshot.phase,
            reduceMotion: motion.reduceMotion
        )
        if animated {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                markImage(phase: phase(at: context.date))
            }
        } else {
            markImage(phase: 0)
        }
    }

    private func markImage(phase: CGFloat) -> some View {
        ZStack {
            Image(nsImage: ConduitMarkRenderer.image(
                state: snapshot.state,
                phase: phase,
                size: markSize,
                scale: 2,
                appearance: nil,
                template: false
            ))
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)

            if let computerUseTarget {
                Image(systemName: "cursorarrow.click.2")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(ConduitTheme.warning)
                    .offset(x: 10, y: 10)
                    .accessibilityHidden(true)
                    .accessibilityLabel("Controlling " + computerUseTarget)
            }
        }
    }

    private func phase(at date: Date) -> CGFloat {
        let duration = snapshot.state == .responding ? 1.1 : 2.4
        let elapsed = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: duration)
        return CGFloat(elapsed / duration)
    }

    private var title: String {
        if let computerUseTarget {
            return "Controlling " + computerUseTarget
        }
        switch snapshot.state {
        case .default: return "Ready"
        case .active: return "Active"
        case .thinking: return "Thinking"
        case .responding: return "Responding"
        case .offline: return "Offline"
        }
    }

    private var detail: String {
        if computerUseTarget != nil {
            return snapshot.summary
        }
        if let captureLabel {
            return "Capture " + captureLabel
        }
        return snapshot.summary
    }

    private var captureIsPaused: Bool {
        captureLabel?.localizedCaseInsensitiveContains("paused") ?? false
    }

    private var accessibilityLabel: String {
        if let computerUseTarget {
            return "Conduit, controlling " + computerUseTarget
        }
        return "Conduit, " + title.lowercased()
    }
}

private struct AgentNowPopover: View {
    let snapshot: AgentPresenceSnapshot
    let computerUseTarget: String?
    let isStreaming: Bool
    let onStop: () -> Void
    let onOpenDetails: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(snapshot.state == .offline ? ConduitTheme.danger : ConduitTheme.success)
                    .frame(width: 7, height: 7)
                Text("NOW")
                    .font(ConduitTheme.monoCaption(10))
                    .tracking(ConduitTheme.monoTracking)
                    .foregroundStyle(ConduitTheme.mute)
                Spacer()
                Text(snapshot.state.rawValue.uppercased())
                    .font(ConduitTheme.monoCaption(9))
                    .tracking(ConduitTheme.monoTracking)
                    .foregroundStyle(ConduitTheme.fgTertiary)
            }

            Text(computerUseTarget.map { "Controlling \($0)" } ?? snapshot.summary)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(ConduitTheme.ink)
                .fixedSize(horizontal: false, vertical: true)

            if isStreaming {
                Text("A response is in progress. Conduit is listening for your next instruction.")
                    .font(.system(size: 11))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let target = computerUseTarget {
                Text("Computer use is active in \(target). Stop is available at any time.")
                    .font(.system(size: 11))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                if computerUseTarget != nil || isStreaming {
                    ConduitSecondaryButton(title: "Stop") {
                        onStop()
                    }
                }
                ConduitPrimaryButton(title: "Open details", action: onOpenDetails)
            }
        }
        .padding(16)
        .frame(width: 260)
        .background(ConduitTheme.canvasCard)
    }
}
