import ConduitCore
import SwiftUI

/// Short questionnaire that fills the owner profile. Answers are saved as plain files
/// (see `ProfileStore`); nothing leaves the Mac.
/// CLT/SPM cannot expand `@State` macros; a small class holds the draft (same pattern as WorkView).
final class ProfilePanelModel: ObservableObject {
    @Published var answers: [ProfileQuestion.Field: String] = [:]
    @Published var expanded = false
}

struct ProfileView: View {
    @ObservedObject var appModel: AppModel
    @StateObject private var panel = ProfilePanelModel()

    var body: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: ConduitTheme.space3) {
                HStack {
                    Text(summary)
                        .font(.system(size: 12))
                        .foregroundStyle(ConduitTheme.fgSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(panel.expanded ? "Close" : (appModel.profile.hasBaseCV ? "Edit" : "Start")) {
                        if !panel.expanded { loadAnswers() }
                        panel.expanded.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ConduitTheme.ink)
                    .accessibilityLabel(panel.expanded ? "Close profile questionnaire" : "Edit profile")
                }
                if let notice = appModel.profileNotice {
                    Text(notice)
                        .font(.system(size: 11))
                        .foregroundStyle(ConduitTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if panel.expanded {
                    ForEach(ProfileQuestionnaire.questions) { question in
                        field(for: question)
                    }
                    ConduitPrimaryButton(title: "Save profile", systemImage: "checkmark") {
                        save()
                    }
                    Text("Saved as plain files in Application Support/Conduit/Profile. Stays on this Mac.")
                        .font(.system(size: 10))
                        .foregroundStyle(ConduitTheme.mute)
                }
            }
        }
    }

    private var summary: String {
        let missing = ProfileQuestionnaire.missingRequired(in: appModel.profile)
        if appModel.profile.hasBaseCV, missing.isEmpty {
            let p = appModel.profile.profile
            return "Profile ready: \(p.targetRoles.count) role(s), \(p.locations.count) location(s)."
        }
        return "Answer a few questions so Conduit can work toward your goals."
    }

    @ViewBuilder
    private func field(for question: ProfileQuestion) -> some View {
        let binding = Binding<String>(
            get: { panel.answers[question.field] ?? "" },
            set: { panel.answers[question.field] = $0 }
        )
        if question.multiline {
            VStack(alignment: .leading, spacing: 6) {
                Text(question.prompt.uppercased())
                    .font(ConduitTheme.monoCaption(10))
                    .tracking(ConduitTheme.monoTracking)
                    .foregroundStyle(ConduitTheme.mute)
                TextEditor(text: binding)
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 90)
                    .padding(6)
                    .background(ConduitTheme.canvasSoft)
                    .clipShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusField, style: .continuous))
                    .accessibilityLabel(question.prompt)
                    .accessibilityHint(question.hint)
                Text(question.hint)
                    .font(.system(size: 10))
                    .foregroundStyle(ConduitTheme.mute)
            }
        } else {
            ConduitField(title: question.prompt, help: question.hint, text: binding)
        }
    }

    private func loadAnswers() {
        let b = appModel.profile
        panel.answers[.baseCV] = b.baseCVText
        panel.answers[.targetRoles] = b.profile.targetRoles.joined(separator: ", ")
        panel.answers[.locations] = b.profile.locations.joined(separator: ", ")
        panel.answers[.salaryFloor] = b.profile.salaryFloor.map(String.init) ?? ""
        panel.answers[.constraints] = b.profile.constraints
        panel.answers[.writingSample] = ""
    }

    private func save() {
        var bundle = appModel.profile
        for question in ProfileQuestionnaire.questions {
            ProfileQuestionnaire.apply(panel.answers[question.field] ?? "", to: question.field, in: &bundle)
        }
        if appModel.saveProfile(bundle) { panel.expanded = false }
    }
}
