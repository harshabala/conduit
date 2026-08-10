import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var appModel: AppModel
    @ObservedObject var runtime: RuntimeManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ConduitTheme.space3) {
                sectionHeader("Identity", subtitle: "Used for the next message.")
                identitySection

                HermesEngineControls(appModel: appModel)

                sectionHeader("Work Fast", subtitle: "OpenAI-compatible providers.")
                ConduitCard {
                    VStack(alignment: .leading, spacing: ConduitTheme.space3) {
                        ConduitField(title: "API key", isSecure: true, text: $appModel.openaiAPIKey)
                        ConduitField(title: "Base URL", text: $appModel.openaiBaseURL)
                        ConduitField(title: "Model", text: $appModel.openaiModel)
                    }
                }

                sectionHeader("Deep Work", subtitle: "Google Gemini.")
                ConduitCard {
                    VStack(alignment: .leading, spacing: ConduitTheme.space3) {
                        ConduitField(title: "API key", isSecure: true, text: $appModel.geminiAPIKey)
                        ConduitField(title: "Model", text: $appModel.geminiModel)
                    }
                }

                sectionHeader("Runtime", subtitle: "Local sidecar on this Mac.")
                ConduitCard {
                    VStack(alignment: .leading, spacing: ConduitTheme.space3) {
                        HStack {
                            Text("Session")
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(ConduitTheme.fgSecondary)
                            Spacer()
                            Text(appModel.sessionID)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(ConduitTheme.fgTertiary)
                                .textSelection(.enabled)
                        }
                        Stepper(value: $appModel.runtimePort, in: 1024...65535) {
                            Text("Port \(appModel.runtimePort)")
                                .font(.system(size: 13))
                        }
                        HStack(spacing: 6) {
                            StatusDot(status: appModel.status)
                            Text(appModel.statusDetail)
                                .font(.system(size: 11))
                                .foregroundStyle(ConduitTheme.fgSecondary)
                                .lineLimit(2)
                        }
                    }
                }

                sectionHeader("Permissions", subtitle: "Each capability is separate and user-controlled.")
                permissionsSection

                sectionHeader("Memory", subtitle: "Explicit local snapshots; no automatic vault writes.")
                memorySection

                sectionHeader(
                    "Observability",
                    subtitle: "Approvals and agent actions at a glance."
                )
                observabilitySection

                VStack(spacing: 8) {
                    ConduitPrimaryButton(title: "Save settings", systemImage: "checkmark") {
                        appModel.saveSettings()
                    }
                    if let flash = appModel.settingsFlash {
                        Text(flash)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(ConduitTheme.fgSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(spacing: 8) {
                        ConduitSecondaryButton(title: "Restart runtime") {
                            appModel.saveSettings()
                            runtime.restart()
                        }
                        ConduitSecondaryButton(title: "New session") {
                            appModel.newSession()
                        }
                    }
                }

                ConduitCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Privacy", systemImage: "lock.shield")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(ConduitTheme.ink)
                        Text("Keys live in Keychain (ai.conduit.app). They are sent only to the local sidecar for the current request. The sidecar never writes them to disk.")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(ConduitTheme.fgSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Button("Show onboarding again") {
                    appModel.resetOnboardingForDebug()
                }
                .font(.system(size: 11))
                .foregroundStyle(ConduitTheme.fgTertiary)
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .padding(ConduitTheme.space3)
        }
        .background(ConduitTheme.bg)
    }

    private var identitySection: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(IdentityID.allCases) { id in
                    let selected = appModel.selectedIdentity == id
                    let ready = appModel.identityConfigured(id)
                    Button {
                        appModel.selectedIdentity = id
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected ? ConduitTheme.ink : ConduitTheme.mute)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(id.displayName)
                                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                                    .foregroundStyle(ConduitTheme.ink)
                                Text(id.shortBlurb)
                                    .font(.system(size: 11, weight: .regular))
                                    .foregroundStyle(ConduitTheme.fgSecondary)
                            }
                            Spacer()
                            Text(ready ? "Ready" : "No key")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(ready ? ConduitTheme.success : ConduitTheme.mute)
                        }
                    }
                    .buttonStyle(.plain)
                    if id != IdentityID.allCases.last {
                        Divider().overlay(ConduitTheme.border)
                    }
                }
            }
        }
    }

    private var observabilitySection: some View {
        let actions = appModel.actionLog
        let pending = actions.filter { $0.status == .awaitingApproval }.count
        let succeeded = actions.filter { $0.status == .succeeded }.count
        let r3 = actions.filter { $0.risk == .r3External }.count

        return ConduitCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    metricChip("Actions", "\(actions.count)")
                    metricChip("Pending", "\(pending)")
                    metricChip("OK", "\(succeeded)")
                    metricChip("Approval", "\(r3)")
                }

                Text(
                    actions.isEmpty
                        ? "No agent actions yet. Approvals and computer-use consent appear on Actions."
                        : "Risk, approvals, and evidence live on Actions. This is a summary only."
                )
                .font(.system(size: 11))
                .foregroundStyle(ConduitTheme.fgSecondary)
                .fixedSize(horizontal: false, vertical: true)

                ConduitSecondaryButton(title: "Open Actions") {
                    appModel.selectedTab = .actions
                }
            }
        }
    }

    private var memorySection: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "externaldrive")
                        .foregroundStyle(ConduitTheme.body)
                    Text(appModel.memoryVaultName ?? "No vault connected")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(ConduitTheme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }

                Text("Conduit asks before saving a sanitized Markdown snapshot. The vault is accessed through a security-scoped bookmark and remains local to this Mac.")
                    .font(.system(size: 11))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    ConduitPrimaryButton(title: "Choose vault", systemImage: "folder") {
                        appModel.chooseMemoryVault()
                    }
                    ConduitSecondaryButton(title: "Test access") {
                        appModel.testMemoryVault()
                    }
                }

                if appModel.memoryVaultName != nil {
                    ConduitSecondaryButton(title: "Disconnect vault") {
                        appModel.clearMemoryVault()
                    }
                }

                if let feedback = appModel.memoryFeedback {
                    Text(feedback)
                        .font(.system(size: 11))
                        .foregroundStyle(ConduitTheme.fgSecondary)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var permissionsSection: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 10) {
                permissionRow(
                    title: "Accessibility",
                    detail: "Focus context, Work Mode resizing, and approved UI actions.",
                    granted: appModel.accessibilityTrusted,
                    request: appModel.requestAccessibilityPermission,
                    openSettings: appModel.openAccessibilitySettings
                )
                Divider().overlay(ConduitTheme.border)
                permissionRow(
                    title: "Screen Recording",
                    detail: "Optional local screenshot fallback for an enabled Work Journal session.",
                    granted: appModel.screenRecordingAuthorized,
                    request: appModel.requestScreenRecordingPermission,
                    openSettings: appModel.openScreenRecordingSettings
                )
                Divider().overlay(ConduitTheme.border)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: "cursorarrow.click.2")
                            .foregroundStyle(ConduitTheme.body)
                        Text("Computer use")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(ConduitTheme.ink)
                        Spacer()
                        Text("Per-run approval")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(ConduitTheme.warning)
                    }
                    Text("Hermes computer use is optional, target-bound, and separately approved in Actions. Stop remains available while it is active.")
                        .font(.system(size: 11))
                        .foregroundStyle(ConduitTheme.fgSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ConduitSecondaryButton(title: "Refresh permission status") {
                    appModel.refreshPermissions()
                }
            }
        }
    }

    private func permissionRow(
        title: String,
        detail: String,
        granted: Bool,
        request: @escaping () -> Void,
        openSettings: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(granted ? ConduitTheme.success : ConduitTheme.warning)
                Text(title)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
                Spacer()
                Text(granted ? "Granted" : "Not granted")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(granted ? ConduitTheme.success : ConduitTheme.mute)
            }
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(ConduitTheme.fgSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if !granted {
                HStack(spacing: 8) {
                    ConduitPrimaryButton(title: "Request " + title, action: request)
                    ConduitSecondaryButton(title: "Open Settings", action: openSettings)
                }
            }
        }
    }

    private func metricChip(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(ConduitTheme.ink)
            Text(label.uppercased())
                .font(ConduitTheme.monoCaption(9))
                .tracking(ConduitTheme.monoTracking)
                .foregroundStyle(ConduitTheme.mute)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(ConduitTheme.canvasSoft)
        .clipShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous)
                .strokeBorder(ConduitTheme.hairline, lineWidth: 1)
        )
    }

    private func sectionHeader(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ConduitEyebrow(text: title)
            Text(subtitle)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(ConduitTheme.mute)
        }
        .padding(.top, 4)
    }
}
