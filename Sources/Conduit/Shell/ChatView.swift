import SwiftUI

struct ChatView: View {
    @ObservedObject var appModel: AppModel
    @ObservedObject var runtime: RuntimeManager
    @FocusState private var inputFocused: Bool

    /// Send when draft ready; Stop is always available while streaming.
    private var canSend: Bool {
        !appModel.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !appModel.isStreaming
            && appModel.canChat
    }

    private var canTapSendOrStop: Bool {
        appModel.isStreaming || canSend
    }

    var body: some View {
        VStack(spacing: 0) {
            if appModel.conversationMessages.isEmpty {
                emptyState
            } else {
                messageList
            }

            Divider().overlay(ConduitTheme.border)
            composer
        }
        .onAppear { inputFocused = true }
    }

    // MARK: Empty

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 20)
            ZStack {
                Circle()
                    .strokeBorder(ConduitTheme.outline, lineWidth: 1)
                    .frame(width: 52, height: 52)
                Image(systemName: "text.bubble")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
            }
            VStack(spacing: 8) {
                ConduitEyebrow(text: "Chat")
                Text(appModel.activeObjective == nil ? "Ask about your work" : "Continue the objective")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
                    .tracking(-0.3)
                Text(emptyHint)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(ConduitTheme.body)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .padding(.horizontal, 28)
            }

            VStack(spacing: 8) {
                suggestionChip("Summarize what I should do next")
                suggestionChip("Draft a short status update")
                suggestionChip("Explain this concept simply")
            }
            .padding(.top, 4)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyHint: String {
        if !appModel.canChat {
            return "Add a key in Settings for \(appModel.effectiveIdentity.displayName), then send a message."
        }
        if let obj = appModel.activeObjective {
            return "Active: \(obj.title). Replies use the plan and focused app context (never passwords)."
        }
        return "Messages stream from \(appModel.effectiveIdentity.displayName). Create an objective on the Work tab to ground chats."
    }

    private func suggestionChip(_ text: String) -> some View {
        Button {
            appModel.draft = text
            inputFocused = true
        } label: {
            Text(text)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(ConduitTheme.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(minHeight: ConduitTheme.minHitTarget)
                .background(ConduitTheme.canvas)
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(ConduitTheme.outline, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Use suggestion: \(text)")
    }

    // MARK: Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(appModel.conversationMessages) { message in
                        MessageBubble(message: message)
                            .id(message.id)
                    }
                    if appModel.isStreaming {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                                .accessibilityHidden(true)
                            Text("Thinking…")
                                .font(.system(size: 11))
                                .foregroundStyle(ConduitTheme.fgTertiary)
                        }
                        .padding(.leading, 4)
                        .id("streaming")
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Assistant is thinking")
                    }
                }
                .padding(ConduitTheme.space3)
            }
            .onChange(of: appModel.messages.count) { _, _ in
                scrollToEnd(proxy)
            }
            .onChange(of: appModel.messages.last?.content) { _, _ in
                scrollToEnd(proxy)
            }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        let anim: Animation? = ConduitTheme.reduceMotion() ? nil : .easeOut(duration: 0.12)
        if appModel.isStreaming {
            withAnimation(anim) {
                proxy.scrollTo("streaming", anchor: .bottom)
            }
        } else if let last = appModel.conversationMessages.last {
            withAnimation(anim) {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }

    // MARK: Composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !appModel.canChat {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill")
                        .foregroundStyle(ConduitTheme.warning)
                    Text("Add a \(appModel.effectiveIdentity.displayName) key in Settings.")
                        .font(.system(size: 11))
                        .foregroundStyle(ConduitTheme.fgSecondary)
                    Spacer()
                    Button("Settings") {
                        appModel.selectedTab = .settings
                    }
                    .font(.system(size: 11, weight: .regular))
                    .buttonStyle(.plain)
                    .foregroundStyle(ConduitTheme.ink)
                }
                .padding(8)
                .background(ConduitTheme.canvasSoft)
                .clipShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous)
                        .strokeBorder(ConduitTheme.hairline, lineWidth: 1)
                )
            }

            HStack(alignment: .bottom, spacing: 10) {
                TextField("Message…", text: $appModel.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...6)
                    .foregroundStyle(ConduitTheme.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(ConduitTheme.canvasSoft)
                    .clipShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusField, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: ConduitTheme.radiusField, style: .continuous)
                            .strokeBorder(inputFocused ? ConduitTheme.outline : ConduitTheme.hairline, lineWidth: inputFocused ? 1.5 : 1)
                    )
                    .focused($inputFocused)
                    .onSubmit {
                        if canSend { runtime.sendCurrentDraft() }
                    }
                    .disabled(appModel.isStreaming)
                    .accessibilityLabel("Message")

                SendIconButton(
                    isStreaming: appModel.isStreaming,
                    isEnabled: canTapSendOrStop
                ) {
                    runtime.sendCurrentDraft()
                }
            }
        }
        .padding(ConduitTheme.space3)
        .background(ConduitTheme.bg)
    }
}

private struct MessageBubble: View {
    let message: ChatMessage

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if message.role == .user { Spacer(minLength: 48) }

            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
                Text(roleLabel)
                    .font(ConduitTheme.monoCaption(10))
                    .foregroundStyle(ConduitTheme.mute)
                    .textCase(.uppercase)
                    .tracking(ConduitTheme.monoTracking)

                Text(displayContent)
                    .font(.system(size: 13))
                    .foregroundStyle(ConduitTheme.fg)
                    .textSelection(.enabled)
                    .lineSpacing(2)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(background)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            if message.role != .user { Spacer(minLength: 48) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(roleLabel): \(message.content)")
    }

    private var roleLabel: String {
        switch message.role {
        case .user: return "You"
        case .assistant: return "Conduit"
        case .system: return "System"
        }
    }

    private var displayContent: String {
        if message.role == .assistant && message.content.isEmpty {
            return "…"
        }
        return message.content
    }

    private var background: Color {
        switch message.role {
        case .user: return ConduitTheme.userBubble
        case .assistant: return ConduitTheme.assistantBubble
        case .system: return ConduitTheme.systemBubble
        }
    }
}
