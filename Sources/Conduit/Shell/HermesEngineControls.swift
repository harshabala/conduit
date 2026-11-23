import SwiftUI

/// Agent toggles. Settings is the only home — do not also place these in Advanced.
/// Always routes through AppModel auto-persist setters — do not bind `$useHermesEngine` directly.
struct HermesEngineControls: View {
    @ObservedObject var appModel: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: ConduitTheme.space2) {
            Toggle(
                "Use agent for Chat (Advanced)",
                isOn: Binding(
                    get: { appModel.useHermesEngine },
                    set: { appModel.setUseHermesEngine($0) }
                )
            )
            .font(.system(size: 12))
            .toggleStyle(.switch)
            .controlSize(.small)

            Toggle(
                "Allow computer use with agent",
                isOn: Binding(
                    get: { appModel.hermesComputerUse },
                    set: { appModel.setHermesComputerUse($0) }
                )
            )
            .font(.system(size: 12))
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(!appModel.useHermesEngine && appModel.selectedIdentity != .hermes)
        }
    }
}
