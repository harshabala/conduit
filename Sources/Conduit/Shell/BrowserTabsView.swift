import ConduitCore
import SwiftUI

/// Settings card: per-browser consent, page-text opt-in, excluded sites. Everything is off by default.
struct BrowserTabsView: View {
    @ObservedObject var appModel: AppModel

    var body: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: ConduitTheme.space3) {
                ForEach(BrowserKind.allCases, id: \.rawValue) { b in
                    HStack {
                        Text(b.displayName).font(.system(size: 13)).foregroundStyle(ConduitTheme.ink)
                        Spacer()
                        if appModel.tabSettings.consentedBrowsers.contains(b) {
                            Button("Read tabs") { Task { await appModel.readTabs(b) } }
                            Button("Revoke") { appModel.revokeTabConsent(b) }
                        } else {
                            Button("Ask to allow") { appModel.requestTabConsent(b) }
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ConduitTheme.ink)
                }
                Toggle("Include text of the front tab (Safari only)", isOn: Binding(
                    get: { appModel.tabSettings.readPageText },
                    set: { appModel.tabSettings.readPageText = $0; appModel.saveTabSettings() }
                ))
                .font(.system(size: 12))
                ConduitField(
                    title: "Never read these sites",
                    help: "Comma separated, for example mybank.com, mail.example.com",
                    text: Binding(
                        get: { appModel.tabSettings.excludedSites.joined(separator: ", ") },
                        set: { appModel.tabSettings.excludedSites = ProfileQuestionnaire.list(from: $0) }
                    )
                )
                Button("Save exclusions") { appModel.saveTabSettings() }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(ConduitTheme.ink)
                if let n = appModel.tabNotice {
                    Text(n).font(.system(size: 11)).foregroundStyle(ConduitTheme.fgSecondary)
                }
                if let snap = appModel.lastTabSnapshot {
                    ForEach(snap.tabs.prefix(10), id: \.url) { t in
                        Text("\(t.isFront ? "• " : "")\(t.title)")
                            .font(.system(size: 11)).foregroundStyle(ConduitTheme.mute).lineLimit(1)
                    }
                }
            }
        }
    }
}
