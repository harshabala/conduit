import SwiftUI
import ConduitCore

struct ActionsView: View {
    @ObservedObject var appModel: AppModel
    @ObservedObject var runtime: RuntimeManager

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: ConduitTheme.space3) {
                if let feedback = appModel.actionFeedback {
                    Text(feedback)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(ConduitTheme.fgSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let computerUse = appModel.latestComputerUseEvent {
                    computerUseCard(computerUse)
                }

                // 1. Pending approvals (always first when present)
                if !appModel.pendingApprovals.isEmpty {
                    sectionTitle("Needs your approval")
                    ForEach(appModel.pendingApprovals) { action in
                        ApprovalCard(
                            action: action,
                            onApprove: { appModel.approveAction(id: action.id) },
                            onReject: { appModel.rejectAction(id: action.id) }
                        )
                    }
                }

                // 2. Quick actions (collapsed by default via DisclosureGroup)
                DisclosureGroup {
                    quickActions
                        .padding(.top, 8)
                } label: {
                    sectionTitle("Quick actions")
                }
                .tint(ConduitTheme.mute)

                // 3. Compose
                DisclosureGroup {
                    composeCard
                        .padding(.top, 8)
                } label: {
                    sectionTitle("Compose")
                }
                .tint(ConduitTheme.mute)

                // 4. Audit (only when non-empty)
                if !appModel.actionLog.isEmpty {
                    sectionTitle("Audit log")
                    ForEach(appModel.actionLog.prefix(30)) { action in
                        auditRow(action)
                    }
                }

                // 5. Safety rules (collapsed)
                DisclosureGroup {
                    safetyRulesBody
                        .padding(.top, 6)
                } label: {
                    sectionTitle("Safety rules")
                }
                .tint(ConduitTheme.mute)
            }
            .padding(ConduitTheme.space3)
        }
        .background(ConduitTheme.bg)
    }

    private var safetyRulesBody: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 4) {
                Text("Allowlisted actions only. R2/R3 need approval.")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                Text("Mail is draft-only (you send). No R4, no shell, no password fields.")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(ConduitTheme.fgSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func computerUseCard(_ event: ComputerUseRunEvent) -> some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: event.phase == .blocked ? "hand.raised.fill" : "cursorarrow.click.2")
                        .foregroundStyle(event.phase == .blocked ? ConduitTheme.warning : ConduitTheme.ink)
                    Text("COMPUTER USE")
                        .font(ConduitTheme.monoCaption(10))
                        .tracking(ConduitTheme.monoTracking)
                        .foregroundStyle(ConduitTheme.mute)
                    Spacer()
                    Text(event.phase.rawValue.replacingOccurrences(of: "_", with: " ").uppercased())
                        .font(ConduitTheme.monoCaption(9))
                        .tracking(ConduitTheme.monoTracking)
                        .foregroundStyle(event.phase == .blocked ? ConduitTheme.warning : ConduitTheme.body)
                }
                Text(event.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let target = event.targetApp {
                    labeled("Target", target)
                }
                if let reason = event.revocationReason {
                    labeled("Restriction", reason.rawValue.replacingOccurrences(of: "_", with: " "))
                }
                if event.phase == .started {
                    ConduitSecondaryButton(title: "Stop computer use") {
                        runtime.cancelStream()
                    }
                } else if [.requested, .previewed, .approved].contains(event.phase) {
                    ConduitSecondaryButton(
                        title: event.phase == .approved ? "Revoke approval" : "Cancel request"
                    ) {
                        appModel.revokeComputerUseApproval()
                    }
                } else if event.revocationReason == .permissionUnavailable {
                    ConduitSecondaryButton(title: "Open permissions") {
                        appModel.selectedTab = .settings
                    }
                }
            }
        }
    }

    private func labeled(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(key)
                .foregroundStyle(ConduitTheme.fgTertiary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .foregroundStyle(ConduitTheme.fgSecondary)
        }
        .font(.system(size: 11))
    }

    private var quickActions: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 10) {
                flowButton("Open Notes", icon: "note.text") {
                    appModel.proposeOpenApp(bundleID: "com.apple.Notes", name: "Notes")
                }
                flowButton("Open Finder", icon: "folder") {
                    appModel.proposeOpenApp(bundleID: "com.apple.finder", name: "Finder")
                }
                flowButton("Open Safari", icon: "safari") {
                    appModel.proposeOpenApp(bundleID: "com.apple.Safari", name: "Safari")
                }
                flowButton("Copy objective title", icon: "doc.on.clipboard") {
                    let t = appModel.activeObjective?.title ?? "No active objective"
                    appModel.proposeCopy(t)
                }
            }
        }
    }

    private var composeCard: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: ConduitTheme.space3) {
                ConduitField(
                    title: "Text (notes / insert / copy)",
                    help: "Used for TextEdit doc, insert, or clipboard.",
                    text: $appModel.actionDraftText
                )
                HStack(spacing: 8) {
                    smallAction("TextEdit doc") {
                        appModel.proposeCreateNote(appModel.actionDraftText.isEmpty ? "Notes from Conduit" : appModel.actionDraftText)
                    }
                    smallAction("Insert front") {
                        appModel.proposeInsertText(appModel.actionDraftText)
                    }
                    smallAction("Copy") {
                        appModel.proposeCopy(appModel.actionDraftText)
                    }
                }

                Divider().overlay(ConduitTheme.border)

                ConduitField(title: "URL (https)", text: $appModel.actionDraftURL)
                smallAction("Open URL") {
                    appModel.proposeOpenURL(appModel.actionDraftURL)
                }

                ConduitField(title: "Path to reveal", text: $appModel.actionDraftPath)
                smallAction("Reveal in Finder") {
                    appModel.proposeRevealPath(appModel.actionDraftPath)
                }

                Divider().overlay(ConduitTheme.border)

                ConduitField(title: "Email to", text: $appModel.actionDraftEmail)
                ConduitField(title: "Subject", text: $appModel.actionDraftSubject)
                ConduitField(title: "Body", text: $appModel.actionDraftText)
                smallAction("Prepare mail draft (R3)") {
                    appModel.proposeMailto(
                        to: appModel.actionDraftEmail,
                        subject: appModel.actionDraftSubject,
                        body: appModel.actionDraftText
                    )
                }
            }
        }
    }

    private func auditRow(_ action: ConduitAction) -> some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: action.kind.systemImage)
                        .foregroundStyle(ConduitTheme.body)
                    Text(action.title)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(ConduitTheme.ink)
                    Spacer()
                    Text(action.status.rawValue)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(statusColor(action.status))
                }
                Text("\(action.risk.displayName) · \(action.kind.displayName)")
                    .font(.system(size: 10))
                    .foregroundStyle(ConduitTheme.fgTertiary)
                if !action.evidence.isEmpty {
                    Text(action.evidence)
                        .font(.system(size: 11))
                        .foregroundStyle(ConduitTheme.fgSecondary)
                        .textSelection(.enabled)
                }
                if let err = action.errorMessage, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(ConduitTheme.danger)
                }
            }
        }
    }

    private func statusColor(_ s: ActionRunStatus) -> Color {
        switch s {
        case .succeeded: return ConduitTheme.success
        case .failed, .blocked: return ConduitTheme.danger
        case .awaitingApproval: return ConduitTheme.warning
        case .cancelled: return ConduitTheme.mute
        default: return ConduitTheme.body
        }
    }

    private func sectionTitle(_ t: String) -> some View {
        ConduitEyebrow(text: t)
            .padding(.top, 4)
    }

    private func flowButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: icon)
                Text(title)
                    .font(.system(size: 12, weight: .regular))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10))
                    .foregroundStyle(ConduitTheme.mute)
            }
            .foregroundStyle(ConduitTheme.ink)
            .frame(minHeight: ConduitTheme.minHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .disabled(appModel.isExecutingAction)
    }

    private func smallAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .regular))
                .padding(.horizontal, 12)
                .frame(minHeight: ConduitTheme.minHitTarget)
                .foregroundStyle(ConduitTheme.ink)
                .background(ConduitTheme.canvas)
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(ConduitTheme.outline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .disabled(appModel.isExecutingAction)
    }
}

struct ApprovalCard: View {
    let action: ConduitAction
    let onApprove: () -> Void
    let onReject: () -> Void

    var body: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "hand.raised")
                        .foregroundStyle(ConduitTheme.ink)
                    Text("APPROVAL REQUIRED")
                        .font(ConduitTheme.monoCaption(10))
                        .tracking(ConduitTheme.monoTracking)
                        .foregroundStyle(ConduitTheme.mute)
                    Spacer()
                    Text(action.risk.displayName.uppercased())
                        .font(ConduitTheme.monoCaption(9))
                        .tracking(ConduitTheme.monoTracking)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .overlay(Capsule().strokeBorder(ConduitTheme.outline, lineWidth: 1))
                        .foregroundStyle(ConduitTheme.ink)
                }
                Text(action.title)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
                Text(action.detail)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(ConduitTheme.body)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 4) {
                    labeled("Effect", action.kind.displayName)
                    labeled("Reversible", action.risk == .r3External ? "External surface — review carefully" : "Local / reversible")
                    if let step = action.planStepID {
                        labeled("Plan step", String(step.prefix(12)))
                    }
                }
                .font(.system(size: 11))

                HStack(spacing: 8) {
                    ConduitSecondaryButton(title: "Reject", action: onReject)
                    ConduitPrimaryButton(title: "Approve & run", systemImage: "checkmark", action: onApprove)
                }
            }
        }
    }

    private func labeled(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k)
                .foregroundStyle(ConduitTheme.fgTertiary)
                .frame(width: 72, alignment: .leading)
            Text(v)
                .foregroundStyle(ConduitTheme.fgSecondary)
        }
    }
}
