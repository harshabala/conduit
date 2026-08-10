import SwiftUI

struct OnboardingView: View {
    @ObservedObject var appModel: AppModel
    @ObservedObject var runtime: RuntimeManager

    var body: some View {
        VStack(spacing: 0) {
            progress
                .padding(.horizontal, ConduitTheme.space4)
                .padding(.top, ConduitTheme.space4)
                .padding(.bottom, ConduitTheme.space3)

            // Scroll so footer/Continue never falls outside the panel
            ScrollView {
                Group {
                    switch appModel.onboardingStep {
                    case .welcome:
                        welcomeStep
                    case .connect:
                        connectStep
                    case .ready:
                        readyStep
                    }
                }
                .padding(.horizontal, ConduitTheme.space4)
                .padding(.bottom, ConduitTheme.space3)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            footer
                .padding(ConduitTheme.space4)
                .background(ConduitTheme.bg)
        }
        .background(ConduitTheme.bg)
        .onAppear {
            // Keep onboarding on provider identities only
            if !AppModel.onboardingIdentities.contains(appModel.selectedIdentity) {
                appModel.selectedIdentity = .workFast
            }
        }
    }

    // MARK: - Progress

    private var progress: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingStep.allCases, id: \.rawValue) { step in
                Capsule()
                    .fill(step.rawValue <= appModel.onboardingStep.rawValue ? ConduitTheme.primary : ConduitTheme.canvasMid)
                    .frame(height: 3)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(appModel.onboardingStep.rawValue + 1) of \(OnboardingStep.allCases.count)")
    }

    // MARK: - Steps

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: ConduitTheme.space4) {
            Group {
                if let mark = BrandAssets.appMark(pointSize: BrandAssets.onboardingMarkPoints) {
                    Image(nsImage: mark)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: BrandAssets.onboardingMarkPoints, height: BrandAssets.onboardingMarkPoints)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                } else {
                    ZStack {
                        Circle()
                            .strokeBorder(ConduitTheme.outline, lineWidth: 1)
                            .frame(width: BrandAssets.onboardingMarkPoints, height: BrandAssets.onboardingMarkPoints)
                        Image(systemName: "bolt.horizontal")
                            .font(.system(size: 36, weight: .regular))
                            .foregroundStyle(ConduitTheme.ink)
                    }
                }
            }
            .padding(.top, ConduitTheme.space3)

            VStack(alignment: .leading, spacing: 8) {
                ConduitEyebrow(text: "Conduit")
                Text("Your work companion")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
                    .tracking(-0.5)
                Text("Menu bar rail. Local runtime. Keys on this Mac only. Start with chat, grow into objectives and safe actions.")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(ConduitTheme.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(3)
            }

            VStack(spacing: 8) {
                featureRow(icon: "lock.fill", title: "Keys stay local", subtitle: "Stored in Keychain, never logged")
                featureRow(icon: "arrow.triangle.branch", title: "Two identities", subtitle: "Work Fast or Deep Work — switch anytime")
                featureRow(icon: "rectangle.split.2x1", title: "Built for Work Mode", subtitle: "Objectives and app context come next")
            }
        }
    }

    private var connectStep: some View {
        VStack(alignment: .leading, spacing: ConduitTheme.space3) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Connect a model")
                    .font(.system(size: 20, weight: .regular))
                    .tracking(-0.3)
                    .foregroundStyle(ConduitTheme.ink)
                Text("Add at least one key. You can change or add the other later in Settings.")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, ConduitTheme.space2)

            identityPicker

            if appModel.selectedIdentity == .workFast {
                ConduitCard {
                    VStack(alignment: .leading, spacing: ConduitTheme.space3) {
                        ConduitField(
                            title: "API key",
                            help: "OpenAI, OpenRouter, xAI/Grok, or any OpenAI-compatible endpoint.",
                            isSecure: true,
                            text: $appModel.openaiAPIKey
                        )
                        ConduitField(
                            title: "Base URL",
                            help: "Default is api.openai.com. Change for OpenRouter or local proxies.",
                            text: $appModel.openaiBaseURL
                        )
                        ConduitField(title: "Model", text: $appModel.openaiModel)
                    }
                }
            } else {
                ConduitCard {
                    VStack(alignment: .leading, spacing: ConduitTheme.space3) {
                        ConduitField(
                            title: "Gemini API key",
                            help: "From Google AI Studio. Used only for Deep Work.",
                            isSecure: true,
                            text: $appModel.geminiAPIKey
                        )
                        ConduitField(title: "Model", text: $appModel.geminiModel)
                    }
                }
            }

            if !appModel.identityConfigured(appModel.selectedIdentity) {
                Text("Optional for now — you can skip and add a Grok/xAI or other key later in Settings.")
                    .font(.system(size: 11))
                    .foregroundStyle(ConduitTheme.fgTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var readyStep: some View {
        VStack(alignment: .leading, spacing: ConduitTheme.space4) {
            ZStack {
                Circle()
                    .fill(ConduitTheme.success.opacity(0.15))
                    .frame(width: 64, height: 64)
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(ConduitTheme.success)
            }
            .padding(.top, ConduitTheme.space3)

            VStack(alignment: .leading, spacing: 8) {
                Text(appModel.hasAnyIdentity ? "You’re set" : "You’re in")
                    .font(.system(size: 22, weight: .regular))
                    .tracking(-0.3)
                    .foregroundStyle(ConduitTheme.ink)
                Text(readyBlurb)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(3)
            }

            ConduitCard {
                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        appModel.hasAnyIdentity
                            ? appModel.selectedIdentity.displayName
                            : "Add Grok in Settings",
                        systemImage: appModel.hasAnyIdentity ? "sparkles" : "key.fill"
                    )
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
                    Text(
                        appModel.hasAnyIdentity
                            ? appModel.selectedIdentity.shortBlurb
                            : "Work Fast accepts OpenAI-compatible keys — including xAI Grok. Open Settings → paste key + base URL → Save."
                    )
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        StatusDot(status: appModel.status)
                        Text(appModel.statusDetail)
                            .font(.system(size: 11))
                            .foregroundStyle(ConduitTheme.fgTertiary)
                            .lineLimit(2)
                    }
                    .padding(.top, 4)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Runtime status: \(appModel.status.rawValue). \(appModel.statusDetail)")
                }
            }

            permissionDoctorCard

            if appModel.status == .error {
                ConduitSecondaryButton(title: "Restart runtime") {
                    runtime.restart()
                }
                .accessibilityHint("Stops and restarts the local Conduit runtime")
            }
        }
    }

    private var readyBlurb: String {
        if appModel.hasAnyIdentity {
            return "Default identity: \(appModel.selectedIdentity.displayName). Runtime: \(appModel.status.rawValue.lowercased()). Ask something when you’re ready."
        }
        return "You skipped keys for now. Runtime: \(appModel.status.rawValue.lowercased()). Add your Grok (or other) API key in Settings whenever you want to chat."
    }

    private var permissionDoctorCard: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 9) {
                Label("Permission doctor", systemImage: "checkmark.shield")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
                Text("Accessibility helps Conduit understand focus and resize Work Mode. Screen Recording is optional and only used after you enable local capture. Computer use always asks separately per run.")
                    .font(.system(size: 11))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                permissionDoctorRow(
                    title: "Accessibility",
                    granted: appModel.accessibilityTrusted,
                    action: appModel.requestAccessibilityPermission
                )
                permissionDoctorRow(
                    title: "Screen Recording",
                    granted: appModel.screenRecordingAuthorized,
                    action: appModel.requestScreenRecordingPermission
                )

                ConduitSecondaryButton(title: "Refresh permission status") {
                    appModel.refreshPermissions()
                }
            }
        }
    }

    private func permissionDoctorRow(
        title: String,
        granted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(granted ? ConduitTheme.success : ConduitTheme.mute)
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(ConduitTheme.fgSecondary)
            Spacer(minLength: 4)
            if !granted {
                    Button("Request " + title) {
                        action()
                    }
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(ConduitTheme.ink)
                .buttonStyle(.plain)
                .frame(minHeight: ConduitTheme.minHitTarget)
            } else {
                Text("Granted")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(ConduitTheme.success)
            }
        }
    }

    private var identityPicker: some View {
        HStack(spacing: 8) {
            ForEach(AppModel.onboardingIdentities) { id in
                Button {
                    appModel.selectedIdentity = id
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(id.displayName)
                            .font(.system(size: 12, weight: appModel.selectedIdentity == id ? .medium : .regular))
                        Text(id.providerLabel)
                            .font(.system(size: 10, weight: .regular))
                            .foregroundStyle(
                                appModel.selectedIdentity == id
                                    ? ConduitTheme.onPrimary.opacity(0.7)
                                    : ConduitTheme.fgTertiary
                            )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: ConduitTheme.minHitTarget)
                    .padding(10)
                    .background(
                        appModel.selectedIdentity == id
                            ? ConduitTheme.primary
                            : ConduitTheme.canvasCard
                    )
                    .foregroundStyle(
                        appModel.selectedIdentity == id
                            ? ConduitTheme.onPrimary
                            : ConduitTheme.ink
                    )
                    .clipShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous)
                            .strokeBorder(
                                appModel.selectedIdentity == id ? Color.clear : ConduitTheme.hairline,
                                lineWidth: 1
                            )
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(id.displayName), \(id.providerLabel)")
                .accessibilityAddTraits(appModel.selectedIdentity == id ? [.isSelected, .isButton] : .isButton)
            }
        }
    }

    private func featureRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(ConduitTheme.ink)
                .frame(width: 28, height: 28)
                .background(ConduitTheme.canvas)
                .clipShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous)
                        .strokeBorder(ConduitTheme.outline, lineWidth: 1)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
                Text(subtitle)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(ConduitTheme.fgSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(ConduitTheme.canvasCard)
        .clipShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous)
                .strokeBorder(ConduitTheme.hairline, lineWidth: 1)
        )
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: 8) {
            if appModel.onboardingStep == .connect && !hasConnectKey {
                Text("No key yet? Skip and add Grok/xAI under Settings anytime.")
                    .font(.system(size: 11))
                    .foregroundStyle(ConduitTheme.fgTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                if appModel.onboardingStep != .welcome {
                    ConduitSecondaryButton(title: "Back") {
                        goBack()
                    }
                }
                if appModel.onboardingStep == .connect && !hasConnectKey {
                    ConduitSecondaryButton(title: "Skip for now") {
                        skipConnect()
                    }
                }
                ConduitPrimaryButton(
                    title: primaryTitle,
                    systemImage: primaryIcon,
                    isEnabled: true
                ) {
                    advance()
                }
            }
        }
    }

    private var primaryTitle: String {
        switch appModel.onboardingStep {
        case .welcome: return "Continue"
        case .connect:
            return hasConnectKey ? "Save & continue" : "Continue without key"
        case .ready: return "Start using Conduit"
        }
    }

    private var primaryIcon: String? {
        appModel.onboardingStep == .ready ? "arrow.right" : nil
    }

    /// Any onboarding identity already has a key pasted.
    private var hasConnectKey: Bool {
        if appModel.identityConfigured(appModel.selectedIdentity) { return true }
        return AppModel.onboardingIdentities.contains { appModel.identityConfigured($0) }
    }

    private func goBack() {
        guard let prev = OnboardingStep(rawValue: appModel.onboardingStep.rawValue - 1) else { return }
        appModel.onboardingStep = prev
    }

    private func skipConnect() {
        // Keep Work Fast as default for Grok/OpenAI-compatible setup later
        if !AppModel.onboardingIdentities.contains(appModel.selectedIdentity) {
            appModel.selectedIdentity = .workFast
        }
        appModel.saveSettings()
        appModel.onboardingStep = .ready
    }

    private func advance() {
        switch appModel.onboardingStep {
        case .welcome:
            appModel.onboardingStep = .connect
        case .connect:
            if hasConnectKey {
                if !appModel.identityConfigured(appModel.selectedIdentity),
                   let ready = AppModel.onboardingIdentities.first(where: { appModel.identityConfigured($0) }) {
                    appModel.selectedIdentity = ready
                }
            } else if !AppModel.onboardingIdentities.contains(appModel.selectedIdentity) {
                appModel.selectedIdentity = .workFast
            }
            appModel.saveSettings()
            appModel.onboardingStep = .ready
        case .ready:
            appModel.completeOnboarding()
        }
    }
}
