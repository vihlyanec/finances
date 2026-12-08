import FinanceCore
import SwiftUI
import UniformTypeIdentifiers

struct FinanceAdvisorView: View {
    @ObservedObject var advisor: FinanceAdvisor
    @ObservedObject var connection: ChatGPTConnection
    @ObservedObject var store: AppStore
    @FocusState private var composerFocused: Bool
    @State private var showReset = false
    @State private var showFilePicker = false
    @State private var reviewPresentation: AdvisorStatementReview?

    private let suggestions = [
        "Могу ли я купить телефон за 70 000 ₽?",
        "Как изменились мои траты?",
        "Где я могу сэкономить с учётом моих привычек?"
    ]
    private let usageURL = URL(string: "https://chatgpt.com/settings/usage")!
    private var book: Ledger { store.book }
    private var isBookAvailable: Bool { store.isBookAvailable }

    var body: some View {
        Group {
            if connection.isConnected {
                conversation
            } else {
                #if os(iOS)
                ScrollView {
                    connectCard.frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                #else
                connectCard
                #endif
            }
        }
        .frame(maxWidth: 920, maxHeight: .infinity)
        .padding(.horizontal, FinanceLayout.isPhone ? 12 : 26)
        .padding(.bottom, FinanceLayout.isPhone ? 8 : 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert("Запросы используют твой тариф ChatGPT", isPresented: Binding(
            get: { advisor.showWelcome },
            set: { if !$0 { advisor.acknowledgeWelcome() } }
        )) {
            Button("Понятно") { advisor.acknowledgeWelcome() }
        } message: {
            Text("Расход лимита и настройки приложения доступны в настройках использования ChatGPT.")
        }
        .confirmationDialog("Начать новый чат?", isPresented: $showReset, titleVisibility: .visible) {
            Button("Начать новый чат") { advisor.resetConversation() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Текущая переписка будет закрыта.")
        }
        .onChange(of: connection.isConnected, initial: true) { _, connected in
            if connected {
                advisor.loadModels()
                if !FinanceLayout.isPhone { composerFocused = true }
            }
        }
        .fileImporter(
            isPresented: $showFilePicker, allowedContentTypes: StatementAttachment.contentTypes
        ) { result in
            switch result {
            case .success(let url): advisor.attachStatement(from: url)
            case .failure(let error): advisor.showAttachmentError(error)
            }
        }
        .sheet(item: $reviewPresentation) { review in
            StatementImportView(review: review, store: store) { added in
                advisor.finishStatementReview(added: added)
            } onDiscard: {
                advisor.discardStatementReview()
            }
            .presentationCornerRadius(28)
        }
        .onChange(of: advisor.statementReview?.id, initial: true) { _, _ in
            reviewPresentation = advisor.statementReview
        }
    }

    private var connectCard: some View {
        FinanceCard(padding: FinanceLayout.isPhone ? 18 : 28) {
            VStack(alignment: .leading, spacing: 16) {
                Glyph("bubble.left", size: 44)
                VStack(alignment: .leading, spacing: 7) {
                    Text("Подключи свой ChatGPT")
                        .font(.system(size: 24, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Войди в браузере и разреши использовать свой тариф ChatGPT для ответов на вопросы о бюджете.")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if connection.isDisconnecting {
                    HStack(spacing: 9) {
                        ProgressView().controlSize(.small)
                        Text("Отключаю ChatGPT…").foregroundStyle(Palette.muted)
                    }
                } else if connection.isConnecting {
                    HStack(spacing: 9) {
                        ProgressView().controlSize(.small)
                        Text("Заверши вход в браузере")
                            .foregroundStyle(Palette.muted)
                        Button("Отмена") { advisor.cancelSignIn() }
                            .buttonStyle(FinanceButtonStyle())
                    }
                } else {
                    FinanceLayout.rowOnDesktop(spacing: 9) {
                        Button("Продолжить с ChatGPT") { advisor.connect() }
                            .buttonStyle(FinanceButtonStyle(primary: true))
                        if connection.hasSavedAccount {
                            Button("Другой аккаунт") { advisor.connect(useDifferentAccount: true) }
                                .buttonStyle(FinanceButtonStyle())
                        }
                    }
                }

                if let issue = advisor.issue {
                    Text(issue)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.negative)
                        .textSelection(.enabled)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("При отправке OpenAI получит вопрос, недавние сообщения чата и сводку из «Финансов» с суммами, категориями и привычками в тратах.")
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Link("Политика конфиденциальности OpenAI", destination: URL(string: "https://openai.com/policies/privacy-policy/")!)
                }
                .font(.system(size: 11))
            }
        }
        .frame(maxWidth: 535, maxHeight: .infinity)
    }

    private var conversation: some View {
        VStack(spacing: 12) {
            conversationToolbar
            transcript
            if let review = advisor.statementReview { reviewRow(review) }
            if !isBookAvailable {
                errorRow("Не удалось открыть хранилище «Финансов». Проверь доступ к нему и перезапусти приложение.")
            } else if let issue = advisor.issue {
                errorRow(issue)
            }
            composer
        }
        .padding(FinanceLayout.isPhone ? 9 : 14)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 32, style: .continuous).strokeBorder(Palette.line)
                .allowsHitTesting(false)
        }
    }

    private var conversationToolbar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: FinanceLayout.isPhone ? 6 : 10) {
                modelMenu
                speedMenu
                Spacer(minLength: 4)
                if store.isDemo && !FinanceLayout.isPhone { demoIndicator }
                Button {
                    showReset = true
                } label: {
                    if FinanceLayout.isPhone {
                        Image(systemName: "square.and.pencil")
                    } else {
                        Label("Новый чат", systemImage: "square.and.pencil")
                    }
                }
                .buttonStyle(FinanceButtonStyle())
                .accessibilityLabel("Новый чат")
                .disabled(advisor.messages.isEmpty && advisor.draft.isEmpty)
                accountMenu
            }
            if store.isDemo && FinanceLayout.isPhone { demoIndicator }
        }
        .font(.system(size: 12))
    }

    private var demoIndicator: some View {
        Label("Вымышленные данные", systemImage: "eye")
            .foregroundStyle(Palette.muted)
            .lineLimit(1)
    }

    private var accountMenu: some View {
        Menu {
            if let email = connection.accountEmail {
                Text(email)
                Divider()
            }
            Link("Лимиты ChatGPT", destination: usageURL)
            Button("Отключить ChatGPT", role: .destructive) {
                Task { await advisor.disconnect() }
            }
        } label: {
            if FinanceLayout.isPhone {
                Image(systemName: "person.crop.circle")
                    .frame(minWidth: 42, minHeight: 42)
                    .contentShape(.rect)
            } else {
                Label("Аккаунт ChatGPT", systemImage: "person.crop.circle")
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Аккаунт ChatGPT")
        .disabled(connection.isDisconnecting)
    }

    private var modelMenu: some View {
        Menu {
            ForEach(advisor.models) { model in
                Button {
                    advisor.chooseModel(model)
                } label: {
                    if advisor.selectedModel == model {
                        Label(model.name, systemImage: "checkmark")
                    } else {
                        Text(model.name)
                    }
                }
            }
            if !advisor.models.isEmpty { Divider() }
            Button("Обновить список моделей") { advisor.loadModels(refresh: true) }
                .disabled(advisor.isLoadingModels)
        } label: {
            Text(advisor.selectedModel?.name ?? (advisor.isLoadingModels ? "Загрузка моделей…" : "Выбрать модель"))
                .lineLimit(1)
        }
        .frame(maxWidth: 170)
        .accessibilityLabel("Модель ChatGPT")
        .accessibilityValue(advisor.selectedModel?.name ?? "")
        .help("Выбрать модель ChatGPT")
        .disabled(advisor.isAnswering)
    }

    private var speedMenu: some View {
        Menu {
            ForEach(advisor.selectedModel?.availableSpeeds ?? [.automatic]) { option in
                Button {
                    advisor.chooseSpeed(option)
                } label: {
                    if advisor.speed == option {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Text(option.title)
                    }
                }
            }
        } label: {
            if FinanceLayout.isPhone {
                Image(systemName: "speedometer")
                    .frame(minWidth: 38, minHeight: 42)
                    .contentShape(.rect)
            } else {
                Label(advisor.speed.title, systemImage: "speedometer")
            }
        }
        .fixedSize()
        .accessibilityLabel("Скорость ответа")
        .accessibilityValue(advisor.speed.title)
        .help("Более глубокое обдумывание может занять больше времени")
        .disabled(advisor.isAnswering || advisor.selectedModel == nil)
    }

    private func reviewRow(_ review: AdvisorStatementReview) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "list.bullet.rectangle")
                .foregroundStyle(Palette.accent)
                .accessibilityHidden(true)
            Text("Операций на проверку: \(review.rows.count)")
            Spacer(minLength: 0)
            Button("Проверить выписку") { reviewPresentation = review }
                .buttonStyle(FinanceButtonStyle())
                .disabled(!isBookAvailable)
        }
        .font(.system(size: 12))
        .padding(9)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 14))
    }

    private var transcript: some View {
        ScrollViewReader { reader in
            ScrollView {
                if advisor.messages.isEmpty {
                    VStack(alignment: .leading, spacing: 13) {
                        Glyph("bubble.left", size: 42)
                        Text("Что хочешь узнать о бюджете?")
                            .font(.system(size: 24, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        Text("Помощник учитывает привычки в тратах по истории операций.")
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.muted)
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button {
                                advisor.draft = suggestion
                                composerFocused = true
                            } label: {
                                Label(suggestion, systemImage: "arrow.up.left")
                            }
                            .buttonStyle(FinanceButtonStyle())
                            .disabled(!isBookAvailable)
                        }
                    }
                    .padding(23)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(advisor.messages) { message in
                            bubble(message.text, fromUser: message.role == .user)
                        }
                        if advisor.isAnswering {
                            if advisor.partialAnswer.isEmpty {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text(advisor.attachment == nil ? "Готовлю ответ…" : "Разбираю выписку…")
                                        .foregroundStyle(Palette.muted)
                                }
                                .padding(.vertical, 8)
                            } else {
                                bubble(advisor.partialAnswer, fromUser: false)
                            }
                        }
                        Color.clear.frame(height: 1).id("end")
                            .accessibilityHidden(true)
                    }
                    .padding(20)
                }
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .onChange(of: advisor.messages.count) { _, _ in
                reader.scrollTo("end", anchor: .bottom)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 25, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 25, style: .continuous).strokeBorder(Palette.line)
                .allowsHitTesting(false)
        }
    }

    private func bubble(_ text: String, fromUser: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(fromUser ? "Ты" : "ИИ-помощник")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.muted)
            messageText(text, fromUser: fromUser)
                .font(.system(size: 14))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(fromUser ? 12 : 4)
        .background(fromUser ? Palette.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 18))
        .frame(maxWidth: fromUser ? 560 : 750, alignment: fromUser ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: fromUser ? .trailing : .leading)
        .accessibilityElement(children: .combine)
    }

    private func messageText(_ text: String, fromUser: Bool) -> Text {
        guard !fromUser, var formatted = try? AttributedString(
            markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else { return Text(text) }
        formatted.link = nil
        return Text(formatted)
    }

    private func errorRow(_ text: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(Palette.negative)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 12))
                .textSelection(.enabled)
            Spacer(minLength: 0)
            if isBookAvailable && advisor.reachedUsageLimit {
                Link("Управлять лимитом", destination: usageURL)
                    .buttonStyle(FinanceButtonStyle(primary: true))
            } else if isBookAvailable && advisor.canRetry {
                Button("Повторить") { advisor.retry(book: book, asOf: Date()) }
                    .buttonStyle(FinanceButtonStyle())
            }
        }
        .padding(10)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let attachment = advisor.attachment {
                HStack(spacing: 7) {
                    Label(attachment.fileName, systemImage: "doc.text")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button {
                        advisor.removeAttachment()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Убрать выписку")
                    .disabled(advisor.isAnswering)
                }
                .font(.system(size: 12))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Palette.raised, in: Capsule())
            }
            HStack(alignment: .center, spacing: 10) {
                if advisor.isReadingAttachment {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("Читаю выписку")
                } else {
                    Button {
                        showFilePicker = true
                    } label: {
                        Image(systemName: "paperclip")
                    }
                    .buttonStyle(FinanceButtonStyle())
                    .accessibilityLabel("Прикрепить выписку")
                    .help(advisor.statementReview == nil ? "Прикрепить файл выписки" : "Сначала проверь текущую выписку")
                    .disabled(advisor.isAnswering || advisor.statementReview != nil || !isBookAvailable)
                }
                TextField(
                    advisor.attachment == nil ? "Спроси о своих финансах" : "Комментарий к выписке",
                    text: $advisor.draft, axis: .vertical
                )
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .lineLimit(1...4)
                    .focused($composerFocused)
                    .accessibilityLabel("Вопрос о финансах")
                    .disabled(!isBookAvailable)
                    .onKeyPress(.return, phases: .down) { press in
                        if press.modifiers.contains(.shift) { return .ignored }
                        if isBookAvailable && advisor.canSend { advisor.send(book: book, asOf: Date()) }
                        return .handled
                    }

                if advisor.isAnswering {
                    Button {
                        advisor.stopAnswer()
                    } label: {
                        Image(systemName: "stop.fill")
                    }
                    .buttonStyle(FinanceButtonStyle())
                    .accessibilityLabel("Остановить ответ")
                } else {
                    Button {
                        advisor.send(book: book, asOf: Date())
                    } label: {
                        if advisor.attachment != nil {
                            Text("Разобрать")
                        } else {
                            Image(systemName: "arrow.up")
                        }
                    }
                    .buttonStyle(FinanceButtonStyle(primary: true))
                    .accessibilityLabel(advisor.attachment == nil ? "Отправить вопрос" : "Разобрать выписку")
                    .help(composerActionHint)
                    .disabled(!isBookAvailable || !advisor.canSend)
                }
            }
            .padding(11)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 23, style: .continuous)
                    .strokeBorder(composerFocused ? Palette.accent.opacity(0.6) : Palette.line)
                    .allowsHitTesting(false)
            }

            FinanceLayout.rowOnDesktop(spacing: 7) {
                HStack(spacing: 7) {
                    Text("Используется твой тариф ChatGPT")
                    Link("Управлять лимитом", destination: usageURL)
                }
                if !FinanceLayout.isPhone { Spacer(minLength: 0) }
                if advisor.draft.count > 4_000 {
                    Text("До 4 000 символов")
                        .foregroundStyle(Palette.negative)
                } else if advisor.attachment != nil {
                    Text("Текст выписки отправится в OpenAI для разбора")
                } else {
                    Text("Вопрос и сводка трат отправляются в OpenAI")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(Palette.muted)
        }
    }

    private var composerActionHint: String {
        let action = advisor.attachment == nil ? "Отправить вопрос" : "Разобрать выписку"
        return FinanceLayout.isPhone ? action : "\(action) (Enter)"
    }
}
