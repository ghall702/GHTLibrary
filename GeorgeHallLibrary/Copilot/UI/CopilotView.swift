import SwiftUI

/// Ask Copilot: a full-window, always-light screen over the reader. Every
/// conversation belongs to this book and this person.
struct CopilotView: View {
    @Bindable var model: CopilotViewModel
    let onClose: () -> Void

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 768
            HStack(spacing: 0) {
                if wide {
                    sidebar
                    Rectangle().fill(Aurora.hairline).frame(width: 1)
                }
                VStack(spacing: 0) {
                    header(wide: wide)
                    ZStack {
                        AuroraBackground()
                        VStack(spacing: 0) {
                            thread(wide: wide)
                            composer
                        }
                    }
                }
            }
        }
        .background(Aurora.canvas)
        .foregroundStyle(Aurora.ink)
        .environment(\.colorScheme, .light)
        .tint(Aurora.violet)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Copilot")
        .accessibilityAddTraits(.isModal)
        .onExitCommand(perform: onClose)
        .sheet(item: $model.preview) { item in
            CopilotSheetPreview(item: item)
        }
    }

    // MARK: Sidebar (wide windows)

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                CopilotLogo(size: 28)
                Text("Ask Copilot").font(.system(size: 18, weight: .semibold))
            }
            .padding(.bottom, 4)

            Button(action: model.newChat) {
                Label("New chat", systemImage: "plus")
                    .font(.system(size: 14, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(CopilotCardButtonStyle(radius: 12))
            .accessibilityLabel("New chat")

            Text("THIS BOOK")
                .font(.system(size: 12, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Aurora.muted)
                .padding(.top, 8)

            historyControl(compact: false)
            Spacer()
        }
        .padding(16)
        .frame(width: 256)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(FrostedPanel(opacity: 0.72, blur: 10))
    }

    @ViewBuilder
    private func historyControl(compact: Bool) -> some View {
        if model.chat.reviewing {
            Text("Showing your earlier chat.").font(.system(size: 13)).foregroundStyle(Aurora.muted)
        } else if model.chat.canReview {
            Button(action: model.review) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(Aurora.violet)
                        .font(.system(size: 15, weight: .medium))
                    Text("Review previous Copilot conversation")
                        .font(.system(size: 14, weight: .medium))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: compact ? 520 : .infinity, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(CopilotCardButtonStyle(radius: 12))
            .accessibilityLabel("Review previous Copilot conversation")
        } else if model.chat.historyLoaded || !model.isOnline {
            Text("No earlier chats yet.").font(.system(size: 13)).foregroundStyle(Aurora.muted)
        }
    }

    // MARK: Header

    private func header(wide: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if !wide { CopilotLogo(size: 26) }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask Copilot about this book")
                        .font(.system(size: 15, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(model.bookTitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Aurora.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 8)
                if !wide {
                    Button(action: model.newChat) {
                        Text("New chat")
                            .font(.system(size: 13, weight: .medium))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 32)
                    }
                    .buttonStyle(CopilotCardButtonStyle(radius: 16))
                    .accessibilityLabel("New chat")
                }
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Close Copilot")
                .accessibilityLabel("Close Copilot")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            RainbowLine()
        }
        .background(FrostedPanel(opacity: 0.6, blur: 8))
    }

    // MARK: Thread

    private func thread(wide: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !wide, model.chat.canReview || model.chat.reviewing {
                        historyControl(compact: true)
                    }
                    if let notice = model.notice {
                        NoticeRow(text: notice, onDismiss: model.dismissNotice)
                    }
                    if model.showsEmptyState {
                        emptyState(wide: wide)
                    }
                    ForEach(model.items) { item in
                        ThreadRow(item: item, model: model)
                            .id(item.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(16)
                .frame(maxWidth: 768)
                .frame(maxWidth: .infinity)
            }
            .scrollContentBackground(.hidden)
            .onChange(of: model.scrollTick) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    @ViewBuilder
    private func emptyState(wide: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            CopilotLogo(size: 24)
            VStack(alignment: .leading, spacing: 6) {
                (Text("Hi! I'm Copilot. I can help you with ") + Text(model.bookTitle).bold() + Text(". I can make:"))
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(["Flashcards (PDF)", "A summary or recap sheet", "Phonics sound sheets and key quotes",
                             "Answers to your questions about the book"], id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").foregroundStyle(Aurora.muted)
                            Text(line)
                        }
                    }
                }
                Text("Pick a button below or type your own question.")
            }
            .font(.system(size: 14))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
        }

        if !model.isOnline {
            OfflineSheets(model: model)
        } else if model.suggestionsLoading && model.suggestions.isEmpty {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Copilot is reading the book to suggest questions…").foregroundStyle(Aurora.muted)
            }
            .font(.system(size: 13))
        } else {
            let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: wide ? 3 : 1)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(Array(model.suggestions.enumerated()), id: \.element.id) { index, suggestion in
                    SuggestionCard(suggestion: suggestion, makeIndex: index) {
                        model.ask(suggestion.prompt)
                    }
                    .disabled(model.isAnswering)
                }
            }
        }
    }

    // MARK: Composer

    private var composer: some View {
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 10) {
                ZStack(alignment: .topLeading) {
                    if model.draft.isEmpty {
                        Text("Ask about this page or book…")
                            .font(.system(size: 14))
                            .foregroundStyle(Aurora.placeholder)
                            .padding(.leading, 5)
                            .padding(.top, 2)
                            .allowsHitTesting(false)
                    }
                    ComposerTextView(text: $model.draft, limit: model.maxQuestionCharacters,
                                     isEnabled: model.isOnline, onSubmit: model.sendDraft)
                }
                .frame(height: 60)

                Button(action: model.sendDraft) {
                    ZStack {
                        if model.isAnswering {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).glowText()
                        }
                    }
                    .frame(width: 36, height: 36)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                }
                .buttonStyle(GlowButtonStyle(shape: Circle().inset(by: 4)))
                .disabled(!model.canSend)
                .help("Send question")
                .accessibilityLabel("Send question")
            }
            .padding(12)
            .background(Aurora.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Aurora.rainbow, lineWidth: 2))
            .shadow(color: Aurora.violet.opacity(0.4), radius: 15, y: 10)
            .opacity(model.isOnline ? 1 : 0.6)

            Text("Copilot can get things wrong. Check important answers against the book.")
                .font(.system(size: 12))
                .foregroundStyle(Aurora.muted)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .padding(.top, 6)
        .frame(maxWidth: 768)
        .frame(maxWidth: .infinity)
    }
}

/// Frosted white panel: white at the given opacity over a blur (not a grey material).
private struct FrostedPanel: View {
    let opacity: Double
    let blur: CGFloat

    var body: some View {
        ZStack {
            VisualEffectBlur()
            Color.white.opacity(opacity)
        }
    }
}

private struct VisualEffectBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .withinWindow
        view.state = .active
        view.appearance = NSAppearance(named: .aqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

private struct SuggestionCard: View {
    let suggestion: CopilotSuggestion
    let makeIndex: Int
    let action: () -> Void

    private var icon: String {
        guard suggestion.isMake else { return "questionmark.bubble" }
        return ["checklist", "book", "square.stack.3d.up"][min(makeIndex, 2)]
    }

    var body: some View {
        if suggestion.isMake {
            Button(action: action) {
                content(iconColor: .white, chip: Color.white.opacity(0.25))
                    .glowText()
            }
            .buttonStyle(GlowButtonStyle(shape: RoundedRectangle(cornerRadius: 16)))
        } else {
            Button(action: action) {
                content(iconColor: Aurora.chipIcon, chip: Aurora.chipBackground)
                    .foregroundStyle(Aurora.ink)
            }
            .buttonStyle(CopilotCardButtonStyle(radius: 16))
        }
    }

    private func content(iconColor: Color, chip: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 36, height: 36)
                .background(chip, in: RoundedRectangle(cornerRadius: 8))
            Text(suggestion.label)
                .font(.system(size: 14, weight: .medium))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(suggestion.label)
    }
}

private struct ThreadRow: View {
    let item: CopilotThreadItem
    let model: CopilotViewModel

    var body: some View {
        switch item.role {
        case .user:
            HStack {
                Spacer(minLength: 56)
                Text(item.text)
                    .font(.system(size: 14))
                    .textSelection(.enabled)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Aurora.card, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Aurora.hairline))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .assistant:
            HStack(alignment: .top, spacing: 10) {
                CopilotLogo(size: 22)
                VStack(alignment: .leading, spacing: 10) {
                    if item.status == .thinking && item.text.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Copilot is thinking…").foregroundStyle(Aurora.muted)
                        }
                        .font(.system(size: 14))
                    }
                    if !item.text.isEmpty {
                        MarkdownText(text: item.text).font(.system(size: 14))
                    }
                    ForEach(item.files) { file in
                        FileCard(file: file, state: model.downloadState(file)) { model.openSheet(file) }
                    }
                    if case let .failed(failure) = item.status {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(failure.message).font(.system(size: 14)).foregroundStyle(Aurora.muted)
                            if failure.canRetry {
                                Button("Try again") { model.retry(item.id) }
                                    .buttonStyle(CopilotCardButtonStyle(radius: 12))
                                    .controlSize(.regular)
                                    .padding(.vertical, 2)
                                    .font(.system(size: 13, weight: .semibold))
                                    .frame(minHeight: 44)
                                    .disabled(model.isAnswering)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

struct FileCard: View {
    let file: CopilotFile
    let state: CopilotDownloadState
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.doc")
                .font(.system(size: 20))
                .foregroundStyle(Aurora.violet)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.title).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.tail)
                if !file.label.isEmpty {
                    Text(file.label).font(.system(size: 12)).foregroundStyle(Aurora.muted)
                }
            }
            Spacer(minLength: 8)
            Button(action: action) {
                ZStack {
                    if state == .downloading {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        Text(state == .downloaded ? "Open" : "Download PDF")
                            .font(.system(size: 12, weight: .semibold))
                            .glowText()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(minWidth: 100, minHeight: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(GlowButtonStyle(shape: Capsule().inset(by: 4)))
            .disabled(state == .downloading)
            .accessibilityLabel(state == .downloaded ? "Open \(file.title)" : "Download PDF")
        }
        .padding(12)
        .background(Aurora.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Aurora.hairline))
    }
}

private struct OfflineSheets: View {
    let model: CopilotViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(CopilotFailure.offlineText)
                .font(.system(size: 14))
                .foregroundStyle(Aurora.muted)
            ForEach(model.cachedSheets) { file in
                FileCard(file: file, state: .downloaded) { model.openSheet(file) }
            }
        }
    }
}

private struct NoticeRow: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(text).font(.system(size: 13))
            Spacer(minLength: 0)
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Aurora.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Aurora.hairline))
    }
}
