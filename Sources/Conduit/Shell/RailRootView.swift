import AppKit
import SwiftUI

struct RailRootView: View {
    @ObservedObject var appModel: AppModel
    @ObservedObject var runtime: RuntimeManager
    @ObservedObject var focusSensor: FocusSensor
    @ObservedObject var workMode: WorkModeController
    var panelProvider: () -> NSPanel?

    private var pendingCount: Int { appModel.pendingApprovals.count }

    var body: some View {
        Group {
            if appModel.hasCompletedOnboarding {
                mainRail
            } else {
                OnboardingView(appModel: appModel, runtime: runtime)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ConduitTheme.bg)
        .onReceive(focusSensor.$context) { ctx in
            appModel.lastFocusContext = ctx
            if !appModel.sensingPaused {
                appModel.recordFocusEvent(ctx)
            }
        }
    }

    private var mainRail: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(ConduitTheme.border)

            if let pending = appModel.pendingApprovals.first {
                approvalBanner(pending)
            } else if let feedback = appModel.actionFeedback {
                actionFeedbackBanner(feedback)
            }

            tabBar
                .padding(.horizontal, ConduitTheme.space3)
                .padding(.vertical, ConduitTheme.space2)

            Group {
                switch appModel.selectedTab {
                case .superApp:
                    SuperView(appModel: appModel, runtime: runtime)
                case .work:
                    WorkView(
                        appModel: appModel,
                        focusSensor: focusSensor,
                        workMode: workMode,
                        panelProvider: panelProvider
                    )
                case .chat:
                    ChatView(appModel: appModel, runtime: runtime)
                case .actions:
                    ActionsView(appModel: appModel)
                case .settings:
                    SettingsView(appModel: appModel, runtime: runtime)
                }
            }
        }
    }

    private func approvalBanner(_ action: ConduitAction) -> some View {
        let title: String = pendingCount > 1
            ? "Approval needed (\(pendingCount))"
            : "Approval needed"

        return HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .foregroundStyle(ConduitTheme.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ConduitTheme.ink)
                Text(action.title)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("Reject") {
                appModel.rejectAction(id: action.id)
            }
            .font(.system(size: 11, weight: .regular))
            .foregroundStyle(ConduitTheme.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .overlay(Capsule().strokeBorder(ConduitTheme.outline, lineWidth: 1))
            .buttonStyle(.plain)
            .frame(minHeight: ConduitTheme.minHitTarget)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Reject \(action.title)")

            Button("Approve") {
                appModel.approveAction(id: action.id)
            }
            .font(.system(size: 11, weight: .regular))
            .foregroundStyle(ConduitTheme.onPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(ConduitTheme.primary)
            .clipShape(Capsule())
            .buttonStyle(.plain)
            .frame(minHeight: ConduitTheme.minHitTarget)
            .keyboardShortcut(.defaultAction)
            .accessibilityLabel("Approve \(action.title)")
        }
        .padding(.horizontal, ConduitTheme.space3)
        .padding(.vertical, 10)
        .frame(minHeight: ConduitTheme.minHitTarget)
        .background(ConduitTheme.canvasSoft)
        .overlay(Rectangle().frame(height: 1).foregroundStyle(ConduitTheme.hairline), alignment: .bottom)
        .accessibilityElement(children: .contain)
    }

    private func actionFeedbackBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(ConduitTheme.mute)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(ConduitTheme.fgSecondary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button {
                appModel.actionFeedback = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ConduitTheme.mute)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss feedback")
        }
        .padding(.horizontal, ConduitTheme.space3)
        .padding(.vertical, 8)
        .background(ConduitTheme.canvasSoft)
        .overlay(Rectangle().frame(height: 1).foregroundStyle(ConduitTheme.hairline), alignment: .bottom)
    }

    private var headerAccessibilityLabel: String {
        var parts: [String] = ["Conduit", appModel.status.rawValue]
        if let title = appModel.activeObjective?.title, !title.isEmpty {
            parts.append(title)
        }
        if workMode.isActive {
            parts.append("Work mode active")
        }
        if pendingCount > 0 {
            parts.append("\(pendingCount) pending approval\(pendingCount == 1 ? "" : "s")")
        }
        return parts.joined(separator: ", ")
    }

    private var header: some View {
        HStack(spacing: 10) {
            Group {
                if let mark = BrandAssets.appMark(pointSize: BrandAssets.railMarkPoints) {
                    Image(nsImage: mark)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: BrandAssets.railMarkPoints, height: BrandAssets.railMarkPoints)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                } else {
                    ZStack {
                        Circle()
                            .strokeBorder(ConduitTheme.outline, lineWidth: 1)
                            .frame(width: BrandAssets.railMarkPoints, height: BrandAssets.railMarkPoints)
                        Image(systemName: "bolt.horizontal")
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(ConduitTheme.ink)
                    }
                }
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Conduit")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
                    .tracking(-0.3)
                HStack(spacing: 6) {
                    StatusDot(status: appModel.status)
                    Text(appModel.status.rawValue.uppercased())
                        .font(ConduitTheme.monoCaption(10))
                        .tracking(ConduitTheme.monoTracking)
                        .foregroundStyle(ConduitTheme.mute)
                    if let title = appModel.activeObjective?.title {
                        Text(title)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(ConduitTheme.mute)
                            .lineLimit(1)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(headerAccessibilityLabel)

            Spacer(minLength: 8)

            if workMode.isActive {
                Text("WORK MODE")
                    .font(ConduitTheme.monoCaption(9))
                    .tracking(ConduitTheme.monoTracking)
                    .foregroundStyle(ConduitTheme.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .overlay(Capsule().strokeBorder(ConduitTheme.outline, lineWidth: 1))
                    .accessibilityLabel("Work mode active")
            }

            identityControl
        }
        .padding(.horizontal, ConduitTheme.space3)
        .padding(.vertical, ConduitTheme.space3)
        .background(ConduitTheme.canvas)
        .overlay(Rectangle().frame(height: 1).foregroundStyle(ConduitTheme.hairline), alignment: .bottom)
    }

    /// Outline control, not a filled pill. Opens Settings, where identity is switched.
    private var identityControl: some View {
        Button {
            appModel.selectedTab = .settings
        } label: {
            VStack(alignment: .trailing, spacing: 1) {
                Text(appModel.selectedIdentity.displayName.uppercased())
                    .font(ConduitTheme.monoCaption(9))
                    .tracking(ConduitTheme.monoTracking)
                    .foregroundStyle(ConduitTheme.ink)
                Text("Switch in Settings")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(ConduitTheme.body)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minHeight: ConduitTheme.minHitTarget)
            .overlay(Capsule().strokeBorder(ConduitTheme.outline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Identity, \(appModel.selectedIdentity.displayName). Switch in Settings")
    }

    private var tabBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(RailTab.primaryTabs) { tab in
                    primaryTabButton(tab)
                }
            }
            .padding(3)
            .background(ConduitTheme.canvasSoft)
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(ConduitTheme.hairline, lineWidth: 1))

            if pendingCount > 0 {
                Text("\(pendingCount)")
                    .font(ConduitTheme.monoCaption(10))
                    .tracking(ConduitTheme.monoTracking)
                    .foregroundStyle(ConduitTheme.onPrimary)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 22)
                    .background(ConduitTheme.danger)
                    .clipShape(Capsule())
                    .accessibilityLabel("\(pendingCount) pending approval\(pendingCount == 1 ? "" : "s")")
            }

            HStack(spacing: 4) {
                secondaryIconTab(.settings, hint: "Settings")
                secondaryIconTab(.superApp, hint: "Advanced engines")
            }
        }
    }

    private func primaryTabButton(_ tab: RailTab) -> some View {
        let selected = appModel.selectedTab == tab
        let showBadge = tab == .actions && pendingCount > 0
        return Button {
            appModel.selectedTab = tab
        } label: {
            HStack(spacing: 4) {
                Text(tab.title)
                    .font(.system(size: 12, weight: .regular))
                if showBadge {
                    Text("\(pendingCount)")
                        .font(ConduitTheme.monoCaption(9))
                        .tracking(ConduitTheme.monoTracking)
                        // Inherit tab foreground: black on white pill, white on canvas.
                        .foregroundStyle(selected ? ConduitTheme.onPrimary : ConduitTheme.ink)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: ConduitTheme.minHitTarget)
            .padding(.vertical, 6)
            .foregroundStyle(selected ? ConduitTheme.onPrimary : ConduitTheme.body)
            .background(
                Group {
                    if selected {
                        Capsule().fill(ConduitTheme.primary)
                    }
                }
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showBadge ? "\(tab.title), \(pendingCount) pending" : tab.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    private func secondaryIconTab(_ tab: RailTab, hint: String) -> some View {
        let selected = appModel.selectedTab == tab
        return Button {
            appModel.selectedTab = tab
        } label: {
            Image(systemName: tab.systemImage)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(selected ? ConduitTheme.onPrimary : ConduitTheme.body)
                .frame(width: ConduitTheme.minHitTarget, height: ConduitTheme.minHitTarget)
                .background(
                    Circle().fill(selected ? ConduitTheme.primary : ConduitTheme.canvasSoft)
                )
                .overlay(
                    Circle().strokeBorder(selected ? Color.clear : ConduitTheme.outline, lineWidth: 1)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(tab.title)
        .accessibilityLabel(tab.title)
        .accessibilityHint(hint)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}
