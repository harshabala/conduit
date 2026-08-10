import AppKit
import SwiftUI
import ConduitCore

/// CLT/SPM cannot expand `@State` macros; use a class panel model (same pattern as SuperView).
final class WorkPanelModel: ObservableObject {
    @Published var showContext = false
    @Published var showWorkMode = false
    @Published var showCreate = false
    @Published var showRecent = false
    @Published var showJournalDetails = false
}

struct WorkView: View {
    @ObservedObject var appModel: AppModel
    @ObservedObject var focusSensor: FocusSensor
    @ObservedObject var workMode: WorkModeController
    var panelProvider: () -> NSPanel?
    @StateObject private var panel = WorkPanelModel()
    @AppStorage("conduit.workmode_hint_dismissed") private var workModeHintDismissed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ConduitTheme.space3) {
                // Primary job: active objective + plan, or create first objective.
                if let obj = appModel.activeObjective {
                    activeObjectiveCard(obj)
                    planCard(obj)
                    if !workMode.isActive, !workModeHintDismissed {
                        workModeHintChip
                    }
                } else {
                    emptyObjectives
                    ConduitCard {
                        DisclosureGroup("New objective", isExpanded: $panel.showCreate) {
                            createContent
                                .padding(.top, 8)
                        }
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(ConduitTheme.ink)
                        .tint(ConduitTheme.ink)
                    }
                }

                memoryCard
                journalCard

                ConduitCard {
                    DisclosureGroup("Focus context", isExpanded: $panel.showContext) {
                        contextContent
                            .padding(.top, 8)
                    }
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
                    .tint(ConduitTheme.ink)
                }

                ConduitCard {
                    DisclosureGroup("Work Mode layout", isExpanded: $panel.showWorkMode) {
                        workModeContent
                            .padding(.top, 8)
                    }
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
                    .tint(ConduitTheme.ink)
                }

                if !appModel.objectives.isEmpty {
                    ConduitCard {
                        DisclosureGroup("All objectives", isExpanded: $panel.showRecent) {
                            recentListContent
                                .padding(.top, 8)
                        }
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(ConduitTheme.ink)
                        .tint(ConduitTheme.ink)
                    }
                }
            }
            .padding(ConduitTheme.space3)
        }
        .background(ConduitTheme.bg)
    }

    // MARK: Local continuity

    private var memoryCard: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Label("Memory", systemImage: "externaldrive")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(ConduitTheme.ink)
                    Spacer()
                    Text(appModel.memoryVaultName == nil ? "Not connected" : "Connected")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(appModel.memoryVaultName == nil ? ConduitTheme.mute : ConduitTheme.success)
                }
                Text("Save an explicit, local snapshot of this objective and session. Conduit never writes to the vault automatically.")
                    .font(.system(size: 11))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Image(systemName: "folder")
                        .foregroundStyle(ConduitTheme.mute)
                    Text(appModel.memoryVaultName ?? "Choose a vault in Settings")
                        .font(.system(size: 11))
                        .foregroundStyle(ConduitTheme.fgTertiary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }

                ConduitPrimaryButton(
                    title: "Save current session",
                    systemImage: "arrow.down.doc",
                    isEnabled: appModel.memoryVaultName != nil
                        && appModel.activeObjective != nil
                        && appModel.activeSession != nil
                ) {
                    appModel.saveActiveSessionToMemory()
                }

                if let memorySaveHint {
                    Text(memorySaveHint)
                        .font(.system(size: 10))
                        .foregroundStyle(ConduitTheme.fgTertiary)
                        .fixedSize(horizontal: false, vertical: true)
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

    private var memorySaveHint: String? {
        if appModel.memoryVaultName == nil {
            return "Choose a vault in Settings to enable saving."
        }
        if appModel.activeObjective == nil {
            return "Create or resume an objective before saving a snapshot."
        }
        if appModel.activeSession == nil {
            return "Start a session for this objective before saving a snapshot."
        }
        return nil
    }

    private var journalCard: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Label("Work Journal", systemImage: "camera.on.rectangle")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(ConduitTheme.ink)
                    Spacer()
                    Text(journalStateLabel)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(journalStateColor)
                }
                Text("Off by default. Accessibility and focus context come first; screenshots are a local fallback. Secure and excluded apps create visible gaps.")
                    .font(.system(size: 11))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                journalControls

                if let reason = appModel.journalLastGapReason {
                    Label(
                        "Gap: " + reason.rawValue.replacingOccurrences(of: "_", with: " "),
                        systemImage: "pause.circle"
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(ConduitTheme.warning)
                }

                if appModel.journalEvents.isEmpty {
                    Text("No local events yet.")
                        .font(.system(size: 11))
                        .foregroundStyle(ConduitTheme.fgTertiary)
                } else {
                    DisclosureGroup(
                        "Inspect session log (\(appModel.journalEvents.count) events)",
                        isExpanded: $panel.showJournalDetails
                    ) {
                        ScrollView(.vertical, showsIndicators: true) {
                            LazyVStack(alignment: .leading, spacing: 7) {
                                ForEach(appModel.journalEvents) { event in
                                    journalRow(event)
                                }
                            }
                            .padding(.top, 6)
                        }
                        .frame(maxHeight: 280)
                    }
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
                    .tint(ConduitTheme.ink)

                    if !panel.showJournalDetails {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(Array(appModel.journalEvents.prefix(8))) { event in
                                journalRow(event)
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var journalControls: some View {
        switch appModel.journalCaptureState {
        case .off, .ended, .unavailable:
            ConduitPrimaryButton(
                title: appModel.journalCaptureState == .unavailable ? "Try local capture again" : "Enable local capture",
                systemImage: "record.circle",
                isEnabled: appModel.activeSession != nil
            ) {
                appModel.enableJournalCapture()
            }
        case .armed:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Preparing local capture…")
                    .font(.system(size: 11))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                Spacer(minLength: 0)
            }
            .frame(minHeight: ConduitTheme.minHitTarget, alignment: .leading)
        case .capturing:
            HStack(spacing: 8) {
                ConduitSecondaryButton(title: "Pause") {
                    appModel.toggleJournalCapturePause()
                }
                ConduitSecondaryButton(title: "End session") {
                    appModel.endJournalCapture()
                }
            }
        case .paused:
            HStack(spacing: 8) {
                ConduitPrimaryButton(title: "Resume", systemImage: "play.fill") {
                    appModel.toggleJournalCapturePause()
                }
                ConduitSecondaryButton(title: "End session") {
                    appModel.endJournalCapture()
                }
            }
        }
    }

    private func journalRow(_ event: JournalEvent) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: event.kind == .gap ? "pause.circle" : journalIcon(event.kind))
                .font(.system(size: 11))
                .foregroundStyle(event.kind == .gap ? ConduitTheme.warning : ConduitTheme.mute)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.summary)
                    .font(.system(size: 11))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                    .lineLimit(2)
                HStack(spacing: 5) {
                    Text(event.source.rawValue.replacingOccurrences(of: "_", with: " "))
                    if let appName = event.appName {
                        Text("·")
                        Text(appName)
                            .lineLimit(1)
                    }
                    Text("·")
                    Text(event.at, style: .time)
                }
                .font(.system(size: 10))
                .foregroundStyle(ConduitTheme.fgTertiary)
            }
            Spacer(minLength: 0)
            if event.frameRelativePath != nil {
                Button {
                    appModel.revealJournalFrame(event)
                } label: {
                    Image(systemName: "photo")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ConduitTheme.ink)
                        .frame(width: ConduitTheme.minHitTarget, height: ConduitTheme.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Reveal local frame in Finder")
                .accessibilityLabel("Reveal local frame in Finder")
            }
        }
    }

    private func journalIcon(_ kind: JournalEventKind) -> String {
        switch kind {
        case .focus: return "app.badge"
        case .activity: return "waveform"
        case .dayflow: return "clock"
        case .screenshot: return "camera"
        case .gap: return "pause.circle"
        case .system: return "info.circle"
        }
    }

    private var journalStateLabel: String {
        switch appModel.journalCaptureState {
        case .off: return "Off"
        case .armed: return "Preparing"
        case .capturing: return "Capturing"
        case .paused: return "Paused"
        case .ended: return "Ended"
        case .unavailable: return "Unavailable"
        }
    }

    private var journalStateColor: Color {
        switch appModel.journalCaptureState {
        case .capturing: return ConduitTheme.success
        case .paused, .unavailable: return ConduitTheme.warning
        default: return ConduitTheme.mute
        }
    }

    // MARK: Context

    private var contextContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Context", systemImage: "eye")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
                Spacer()
                if appModel.sensingPaused {
                    Text("Paused")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(ConduitTheme.warning)
                }
            }

            if !focusSensor.context.axTrusted {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(ConduitTheme.warning)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Accessibility needed for window titles & Work Mode resize")
                            .font(.system(size: 11))
                            .foregroundStyle(ConduitTheme.fgSecondary)
                        Button("Open Accessibility prompt") {
                            FocusSensor.requestTrust()
                        }
                        .font(.system(size: 11, weight: .regular))
                        .buttonStyle(.plain)
                        .foregroundStyle(ConduitTheme.ink)
                        .frame(minHeight: ConduitTheme.minHitTarget, alignment: .leading)
                    }
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "app.badge")
                    .foregroundStyle(ConduitTheme.body)
                VStack(alignment: .leading, spacing: 2) {
                    Text(focusSensor.context.appName)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(ConduitTheme.ink)
                    Text(focusSensor.context.displayLine)
                        .font(.system(size: 11))
                        .foregroundStyle(ConduitTheme.fgSecondary)
                        .lineLimit(2)
                }
            }

            if focusSensor.context.secureFieldActive {
                Text("Secure field active — content not captured.")
                    .font(.system(size: 11))
                    .foregroundStyle(ConduitTheme.warning)
            }

            Toggle("Pause sensing", isOn: $appModel.sensingPaused)
                .font(.system(size: 12))
                .toggleStyle(.switch)
                .controlSize(.small)
                .frame(minHeight: ConduitTheme.minHitTarget, alignment: .leading)

            if !focusSensor.context.bundleID.isEmpty {
                exclusionToggle
            }
        }
    }

    private var exclusionToggle: some View {
        let bid = focusSensor.context.bundleID
        let excluded = focusSensor.excludedBundleIDs.contains(bid)
        return Button {
            var set = focusSensor.excludedBundleIDs
            if excluded { set.remove(bid) } else { set.insert(bid) }
            focusSensor.setExcluded(set)
        } label: {
            Text(excluded ? "Include this app in sensing" : "Exclude this app from sensing")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(ConduitTheme.ink)
                .frame(maxWidth: .infinity, minHeight: ConduitTheme.minHitTarget, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(excluded ? "Include this app in sensing" : "Exclude this app from sensing")
        .accessibilityAddTraits(excluded ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Work Mode discoverability

    /// Quiet chip when an objective is active but Work Mode is off (once, dismissible).
    private var workModeHintChip: some View {
        HStack(spacing: 8) {
            Button {
                panel.showWorkMode = true
                workModeHintDismissed = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 11))
                    Text("Try Work Mode layout")
                        .font(.system(size: 11, weight: .regular))
                }
                .foregroundStyle(ConduitTheme.fgSecondary)
                .padding(.horizontal, 12)
                .frame(minHeight: ConduitTheme.minHitTarget)
                .background(ConduitTheme.canvas)
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(ConduitTheme.outline, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Try Work Mode layout")
            .accessibilityHint("Expands the Work Mode section")

            Button {
                workModeHintDismissed = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(ConduitTheme.mute)
                    .frame(width: ConduitTheme.minHitTarget, height: ConduitTheme.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss Work Mode hint")

            Spacer(minLength: 0)
        }
    }

    // MARK: Work Mode

    private var workModeContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Work Mode", systemImage: "rectangle.split.2x1")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
                Spacer()
                if workMode.isActive {
                    Text("Active")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(ConduitTheme.success)
                }
            }
            Text("Tiles Conduit on the left and a work app on the right.")
                .font(.system(size: 11))
                .foregroundStyle(ConduitTheme.fgSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(WorkAppTarget.catalog) { app in
                        workAppChip(app)
                    }
                }
            }

            if workMode.isActive {
                ConduitSecondaryButton(title: "Exit Work Mode") {
                    workMode.exit(conduitPanel: panelProvider())
                }
            }

            if let err = workMode.lastError, !err.isEmpty {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(ConduitTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func workAppChip(_ app: WorkAppTarget) -> some View {
        let selected = workMode.workAppBundleID == app.bundleID && workMode.isActive
        return Button {
            workMode.enter(workBundleID: app.bundleID, conduitPanel: panelProvider())
        } label: {
            HStack(spacing: 6) {
                Image(systemName: app.systemImage)
                Text(app.name)
                    .font(.system(size: 11, weight: .regular))
            }
            .padding(.horizontal, 12)
            .frame(minHeight: ConduitTheme.minHitTarget)
            .background(selected ? ConduitTheme.primary : ConduitTheme.canvasSoft)
            .foregroundStyle(selected ? ConduitTheme.onPrimary : ConduitTheme.body)
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(selected ? Color.clear : ConduitTheme.outline, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Work Mode target \(app.name)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Create

    private var createContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            ConduitField(title: "What are you trying to achieve?", text: $appModel.newObjectiveTitle)
            ConduitField(title: "Success looks like (optional)", text: $appModel.newObjectiveOutcome)
            ConduitPrimaryButton(
                title: "Create & resume",
                systemImage: "plus",
                isEnabled: !appModel.newObjectiveTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ) {
                _ = appModel.createObjective(
                    title: appModel.newObjectiveTitle,
                    outcome: appModel.newObjectiveOutcome
                )
            }
        }
    }

    private var emptyObjectives: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("No active objective")
                    .font(.system(size: 14, weight: .regular))
                    .tracking(-0.3)
                    .foregroundStyle(ConduitTheme.ink)
                Text("Create one below. Chat will ground replies in the objective and focused app context.")
                    .font(.system(size: 12))
                    .foregroundStyle(ConduitTheme.fgSecondary)
            }
        }
    }

    // MARK: Active

    private func activeObjectiveCard(_ obj: Objective) -> some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(obj.title)
                            .font(.system(size: 15, weight: .regular))
                            .tracking(-0.3)
                            .foregroundStyle(ConduitTheme.ink)
                        Text(obj.status.displayName)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(ConduitTheme.body)
                    }
                    Spacer()
                    Menu {
                        Button("Mark completed") { appModel.completeActiveObjective() }
                        Button("Abandon", role: .destructive) { appModel.abandonActiveObjective() }
                        Button("Regenerate plan") { appModel.regeneratePlan() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(ConduitTheme.fgSecondary)
                            .frame(minWidth: ConduitTheme.minHitTarget, minHeight: ConduitTheme.minHitTarget)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .accessibilityLabel("Objective actions")
                }
                if !obj.desiredOutcome.isEmpty {
                    Text(obj.desiredOutcome)
                        .font(.system(size: 12))
                        .foregroundStyle(ConduitTheme.fgSecondary)
                }
                if let cur = obj.plan.currentStep {
                    Label(cur.description, systemImage: "arrow.right.circle.fill")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(ConduitTheme.ink)
                }
                Text("Plan rev \(obj.plan.revision) · \(obj.plan.completedCount)/\(obj.plan.steps.count) done")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(ConduitTheme.fgTertiary)
            }
        }
    }

    private func planCard(_ obj: Objective) -> some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 10) {
                ConduitEyebrow(text: "Plan")
                ForEach(obj.plan.steps) { step in
                    planRow(step)
                }
                HStack(spacing: 8) {
                    TextField("Add step…", text: $appModel.draftPlanStep)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(8)
                        .frame(minHeight: ConduitTheme.minHitTarget)
                        .background(ConduitTheme.bgMuted.opacity(0.7))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Button("Add") {
                        appModel.addCustomStep(appModel.draftPlanStep)
                        appModel.draftPlanStep = ""
                    }
                    .font(.system(size: 12, weight: .regular))
                    .buttonStyle(.plain)
                    .foregroundStyle(ConduitTheme.ink)
                    .frame(minWidth: ConduitTheme.minHitTarget, minHeight: ConduitTheme.minHitTarget)
                    .disabled(appModel.draftPlanStep.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func planRow(_ step: PlanStep) -> some View {
        let active = step.status == .inProgress
        return HStack(alignment: .center, spacing: 8) {
            Menu {
                Button("Pending") {
                    appModel.updateStepStatus(stepID: step.id, status: .pending)
                }
                Button("In progress") {
                    appModel.updateStepStatus(stepID: step.id, status: .inProgress)
                }
                Button("Done") {
                    appModel.updateStepStatus(stepID: step.id, status: .done)
                }
                Button("Skipped") {
                    appModel.updateStepStatus(stepID: step.id, status: .skipped)
                }
                Button("Blocked") {
                    appModel.updateStepStatus(stepID: step.id, status: .blocked)
                }
            } label: {
                Image(systemName: stepIcon(step.status))
                    .foregroundStyle(stepColor(step.status))
                    .frame(minWidth: ConduitTheme.minHitTarget, minHeight: ConduitTheme.minHitTarget)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .accessibilityLabel("Step status: \(stepStatusLabel(step.status)), change status")

            VStack(alignment: .leading, spacing: 2) {
                Text(step.description)
                    .font(.system(size: 12, weight: active ? .medium : .regular))
                    .strikethrough(step.status == .done || step.status == .skipped)
                    .foregroundStyle(stepTextColor(step.status))
                Text("\(step.owner.rawValue) · \(step.riskClass.displayName)")
                    .font(.system(size: 10))
                    .foregroundStyle(ConduitTheme.fgTertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, active ? 8 : 0)
        .background(active ? ConduitTheme.primary.opacity(0.06) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous)
                .strokeBorder(active ? ConduitTheme.outline : Color.clear, lineWidth: 1)
        )
    }

    private func stepStatusLabel(_ s: PlanStepStatus) -> String {
        switch s {
        case .pending: return "Pending"
        case .inProgress: return "In progress"
        case .done: return "Done"
        case .skipped: return "Skipped"
        case .blocked: return "Blocked"
        }
    }

    private func stepIcon(_ s: PlanStepStatus) -> String {
        switch s {
        case .pending: return "circle"
        case .inProgress: return "circle.lefthalf.filled"
        case .done: return "checkmark.circle.fill"
        case .skipped: return "forward.circle"
        case .blocked: return "exclamationmark.circle"
        }
    }

    /// Active/in-progress uses ink/body + outline, not decorative brand color.
    private func stepColor(_ s: PlanStepStatus) -> Color {
        switch s {
        case .pending: return ConduitTheme.mute
        case .inProgress: return ConduitTheme.ink
        case .done: return ConduitTheme.success
        case .skipped: return ConduitTheme.body
        case .blocked: return ConduitTheme.danger
        }
    }

    private func stepTextColor(_ s: PlanStepStatus) -> Color {
        switch s {
        case .pending: return ConduitTheme.body
        case .inProgress: return ConduitTheme.ink
        case .done: return ConduitTheme.mute
        case .skipped: return ConduitTheme.mute
        case .blocked: return ConduitTheme.ink
        }
    }

    // MARK: Recent

    private var recentListContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(appModel.objectives.prefix(12)) { obj in
                let selected = obj.id == appModel.activeObjectiveID
                Button {
                    appModel.resumeObjective(obj.id)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(obj.title)
                                .font(.system(size: 12, weight: selected ? .medium : .regular))
                                .foregroundStyle(ConduitTheme.ink)
                                .lineLimit(1)
                            Text(obj.status.displayName)
                                .font(.system(size: 10))
                                .foregroundStyle(ConduitTheme.fgTertiary)
                        }
                        Spacer()
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(ConduitTheme.ink)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: ConduitTheme.minHitTarget)
                    .background(selected ? ConduitTheme.primary.opacity(0.08) : ConduitTheme.bgElevated)
                    .clipShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous)
                            .strokeBorder(
                                selected ? ConduitTheme.outline : ConduitTheme.hairline,
                                lineWidth: 1
                            )
                    )
                    .contentShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(obj.title)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}
