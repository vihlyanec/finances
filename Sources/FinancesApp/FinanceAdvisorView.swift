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
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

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
                    connectCard
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                }
                .scrollBounceBehavior(.basedOnSize)
                #else
                connectCard
                #endif
            }
        }
        .frame(maxWidth: 920, maxHeight: .infinity)
        .padding(.horizontal, FinanceLayout.isPhone ? 16 : 26)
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
        .financeConfirmation("Начать новый чат?", isPresented: $showReset) {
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
            case .failure(let error as CocoaError) where error.code == .userCancelled: break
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
        FinanceCard(padding: FinanceLayout.isPhone ? 16 : 28) {
            VStack(alignment: .leading, spacing: 16) {
                Glyph("bubble.left", size: 44)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Подключи свой ChatGPT")
                        .font(FinanceLayout.isPhone ? .title2.weight(.semibold) : .system(size: 24, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Войди в браузере и разреши использовать свой тариф ChatGPT для ответов на вопросы о бюджете.")
                        .font(FinanceLayout.isPhone ? .body : .system(size: 14))
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if connection.isDisconnecting {
                    HStack(spacing: 9) {
                        ProgressView().controlSize(.small)
                        Text("Отключаю ChatGPT…").foregroundStyle(Palette.muted)
                    }
                } else if connection.isConnecting {
                    FinanceLayout.rowOnDesktop(spacing: 8, alignment: .center) {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Заверши вход в браузере")
                                .foregroundStyle(Palette.muted)
                        }
                        Button("Отмена") { advisor.cancelSignIn() }
                            .buttonStyle(FinanceButtonStyle())
                    }
                } else {
                    FinanceLayout.rowOnDesktop(spacing: 8) {
                        Button { advisor.connect() } label: {
                            Text("Продолжить с ChatGPT")
                                .frame(maxWidth: FinanceLayout.isPhone ? .infinity : nil)
                        }
                        .buttonStyle(FinanceButtonStyle(primary: true))
                        if connection.hasSavedAccount {
                            Button { advisor.connect(useDifferentAccount: true) } label: {
                                Text("Другой аккаунт")
                                    .frame(maxWidth: FinanceLayout.isPhone ? .infinity : nil)
                            }
                            .buttonStyle(FinanceButtonStyle())
                        }
                    }
                }

                if let issue = advisor.issue {
                    Text(issue)
                        .font(FinanceLayout.isPhone ? .subheadline : .system(size: 12))
                        .foregroundStyle(Palette.negative)
                        .textSelection(.enabled)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("При отправке OpenAI получит вопрос, недавние сообщения чата и сводку из «Финансов» с суммами, категориями и привычками в тратах.")
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Link(destination: URL(string: "https://openai.com/policies/privacy-policy/")!) {
                        Text("Политика конфиденциальности OpenAI")
                            .frame(minHeight: FinanceLayout.isPhone ? 44 : nil)
                            .multilineTextAlignment(.leading)
                            .contentShape(.rect)
                    }
                }
                .font(FinanceLayout.isPhone ? .footnote : .system(size: 11))
            }
        }
        .frame(maxWidth: 535, maxHeight: .infinity)
    }

    private var conversation: some View {
        #if os(iOS)
        VStack(spacing: 8) {
            if !compactComposer {
                conversationToolbar
            }
            transcript
            composer
        }
        .toolbar {
            ToolbarItem(placement: .keyboard) {
                Button("Скрыть клавиатуру", systemImage: "keyboard.chevron.compact.down") {
                    composerFocused = false
                }
                .labelStyle(.iconOnly)
            }
        }
        #else
        VStack(spacing: 12) {
            conversationToolbar
            transcript
            chatStatus
            composer
        }
        .padding(14)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 32, style: .continuous).strokeBorder(Palette.line)
                .allowsHitTesting(false)
        }
        #endif
    }

    #if os(iOS)
    private var compactComposer: Bool {
        typeSize.isAccessibilitySize || verticalSizeClass == .compact
    }
    #endif

    @ViewBuilder
    private var chatStatus: some View {
        if let review = advisor.statementReview { reviewRow(review) }
        if !isBookAvailable {
            errorRow("Не удалось открыть хранилище «Финансов». Проверь доступ к нему и перезапусти приложение.")
        } else if let issue = advisor.issue {
            errorRow(issue)
        }
    }

    private var conversationToolbar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: FinanceLayout.isPhone ? 4 : 10) {
                modelMenu
                speedMenu
                if !FinanceLayout.isPhone { Spacer(minLength: 4) }
                if store.isDemo && !FinanceLayout.isPhone { demoIndicator }
                Button {
                    showReset = true
                } label: {
                    if FinanceLayout.isPhone {
                        Image(systemName: "square.and.pencil")
                            .font(.title3)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    } else {
                        Label("Новый чат", systemImage: "square.and.pencil")
                    }
                }
                #if os(macOS)
                .buttonStyle(FinanceButtonStyle())
                #endif
                .accessibilityLabel("Новый чат")
                .disabled(advisor.messages.isEmpty && advisor.draft.isEmpty && advisor.attachment == nil)
                accountMenu
            }
            if store.isDemo && FinanceLayout.isPhone { demoIndicator }
        }
        .font(FinanceLayout.isPhone ? .subheadline : .system(size: 12))
    }

    private var demoIndicator: some View {
        Label("Вымышленные данные", systemImage: "eye")
            .foregroundStyle(Palette.muted)
            .lineLimit(FinanceLayout.isPhone ? nil : 1)
    }

    private var accountMenu: some View {
        Menu {
            if let email = connection.accountEmail {
                Text(email)
                Divider()
            }
            if FinanceLayout.isPhone { Text("Используется твой тариф ChatGPT") }
            Link("Лимиты ChatGPT", destination: usageURL)
            Button("Отключить ChatGPT", role: .destructive) {
                Task { await advisor.disconnect() }
            }
        } label: {
            if FinanceLayout.isPhone {
                Image(systemName: "person.crop.circle")
                    .font(.title3)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            } else {
                Label("Аккаунт ChatGPT", systemImage: "person.crop.circle")
            }
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        #endif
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
            let title = advisor.selectedModel?.name ?? (advisor.isLoadingModels ? "Загрузка моделей…" : "Выбрать модель")
            #if os(iOS)
            HStack(spacing: 4) {
                Text(title)
                    .font(.body.weight(.medium))
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                Image(systemName: "chevron.down")
                    .font(.footnote)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
            #else
            Text(title).lineLimit(1)
            #endif
        }
        #if os(macOS)
        .frame(maxWidth: 170)
        #endif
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
                    .font(.title3)
                    .frame(minWidth: 44, minHeight: 44)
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
        #if os(iOS)
        Button { reviewPresentation = review } label: {
            Label("Проверить выписку (\(review.rows.count))", systemImage: "list.bullet.rectangle")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(FinanceButtonStyle())
        .disabled(!isBookAvailable)
        #else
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
        #endif
    }

    private var transcript: some View {
        ScrollViewReader { reader in
            ScrollView {
                #if os(iOS)
                if compactComposer { conversationToolbar }
                #endif
                if advisor.messages.isEmpty {
                    VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 12 : 13) {
                        Glyph("bubble.left", size: 42)
                        Text("Что хочешь узнать о бюджете?")
                            .font(FinanceLayout.isPhone ? .title2.weight(.semibold) : .system(size: 24, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        Text("Помощник учитывает привычки в тратах по истории операций.")
                            .font(FinanceLayout.isPhone ? .body : .system(size: 13))
                            .foregroundStyle(Palette.muted)
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button {
                                advisor.draft = suggestion
                                composerFocused = true
                            } label: {
                                Label(suggestion, systemImage: "arrow.up.left")
                                    .frame(maxWidth: FinanceLayout.isPhone ? .infinity : nil, alignment: .leading)
                                    .multilineTextAlignment(.leading)
                            }
                            .buttonStyle(FinanceButtonStyle())
                            .disabled(!isBookAvailable)
                        }
                    }
                    .padding(FinanceLayout.isPhone ? 16 : 23)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    #if os(iOS)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 20))
                    #endif
                } else {
                    VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 16 : 18) {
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
                    }
                    .padding(FinanceLayout.isPhone ? 4 : 20)
                }
                #if os(iOS)
                VStack(alignment: .leading, spacing: 8) {
                    chatStatus
                    if compactComposer { dataNotice }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                #endif
                Color.clear.frame(height: 1).id("end").accessibilityHidden(true)
            }
            .defaultScrollAnchor(FinanceLayout.isPhone && advisor.messages.isEmpty ? .top : .bottom, for: .initialOffset)
            .defaultScrollAnchor(FinanceLayout.isPhone && advisor.messages.isEmpty ? .top : .bottom, for: .sizeChanges)
            .onChange(of: advisor.messages.count) { _, _ in
                if !advisor.messages.isEmpty { reader.scrollTo("end", anchor: .bottom) }
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: advisor.issue) { _, issue in
                if issue != nil { reader.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: advisor.attachment?.fileName) { _, file in
                if file != nil && compactComposer { reader.scrollTo("end", anchor: .bottom) }
            }
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(macOS)
        .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 25, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 25, style: .continuous).strokeBorder(Palette.line)
                .allowsHitTesting(false)
        }
        #endif
    }

    private func bubble(_ text: String, fromUser: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(fromUser ? "Ты" : "ИИ-помощник")
                .font(FinanceLayout.isPhone ? .footnote.weight(.medium) : .system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.muted)
            messageText(text, fromUser: fromUser)
                .font(FinanceLayout.isPhone ? .body : .system(size: 14))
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
        FinanceLayout.rowOnDesktop(spacing: FinanceLayout.isPhone ? 8 : 10, alignment: .center) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(Palette.negative)
                    .accessibilityHidden(true)
                Text(text)
                    .font(FinanceLayout.isPhone ? .subheadline : .system(size: 12))
                    .textSelection(.enabled)
            }
            if !FinanceLayout.isPhone { Spacer(minLength: 0) }
            if isBookAvailable && advisor.reachedUsageLimit {
                Link("Управлять лимитом", destination: usageURL)
                    .buttonStyle(FinanceButtonStyle(primary: true))
            } else if isBookAvailable && advisor.canRetry {
                Button("Повторить") { advisor.retry(book: book, asOf: Date()) }
                    .buttonStyle(FinanceButtonStyle())
            }
        }
        .padding(FinanceLayout.isPhone ? 12 : 10)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
    }

    #if os(iOS)
    private var dataNotice: some View {
        Group {
            if advisor.draft.count > 4_000 {
                Text("До 4 000 символов")
                    .foregroundStyle(Palette.negative)
            } else if advisor.attachment != nil {
                Text("Текст выписки отправится в OpenAI для разбора")
            } else {
                Text("Вопрос и сводка трат отправляются в OpenAI")
            }
        }
        .font(.footnote)
        .foregroundStyle(Palette.muted)
    }
    #endif

    private var composer: some View {
        VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 8 : 7) {
            if let attachment = advisor.attachment {
                HStack(spacing: 8) {
                    Label(attachment.fileName, systemImage: "doc.text")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if FinanceLayout.isPhone { Spacer(minLength: 0) }
                    Button {
                        advisor.removeAttachment()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            #if os(iOS)
                            .font(.title3)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                            #endif
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Убрать выписку")
                    .disabled(advisor.isAnswering)
                }
                .font(FinanceLayout.isPhone ? .subheadline : .system(size: 12))
                .padding(.horizontal, FinanceLayout.isPhone ? 12 : 10)
                .padding(.vertical, FinanceLayout.isPhone ? 0 : 6)
                .background(Palette.raised, in: Capsule())
            }
            HStack(alignment: .center, spacing: FinanceLayout.isPhone ? 8 : 10) {
                if advisor.isReadingAttachment {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("Читаю выписку")
                } else {
                    Button {
                        if FinanceLayout.isPhone { composerFocused = false }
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
                    advisor.attachment == nil
                        ? (FinanceLayout.isPhone ? "Задай вопрос" : "Спроси о своих финансах")
                        : (FinanceLayout.isPhone ? "Комментарий" : "Комментарий к выписке"),
                    text: $advisor.draft, axis: .vertical
                )
                    .textFieldStyle(.plain)
                    .font(FinanceLayout.isPhone ? .body : .system(size: 14))
                    #if os(iOS)
                    .lineLimit(1...(compactComposer ? 2 : 4))
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                    .onTapGesture { composerFocused = true }
                    #else
                    .lineLimit(1...4)
                    #endif
                    .focused($composerFocused)
                    .accessibilityLabel("Вопрос о финансах")
                    .disabled(!isBookAvailable)
                    .onKeyPress(.return, phases: .down) { press in
                        if press.modifiers.contains(.shift) { return .ignored }
                        if isBookAvailable && advisor.canSend { sendMessage() }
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
                    Button(action: sendMessage) {
                        if advisor.attachment != nil && !FinanceLayout.isPhone {
                            Text("Разобрать")
                        } else if advisor.attachment != nil {
                            Image(systemName: "doc.text.magnifyingglass")
                                .font(.title3)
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
            .padding(FinanceLayout.isPhone ? 8 : 11)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 23, style: .continuous)
                    .strokeBorder(composerFocused ? Palette.accent.opacity(0.6) : Palette.line)
                    .allowsHitTesting(false)
            }

            #if os(iOS)
            if !compactComposer { dataNotice }
            #else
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
            #endif
        }
    }

    private func sendMessage() {
        if FinanceLayout.isPhone { composerFocused = false }
        advisor.send(book: book, asOf: Date())
    }

    private var composerActionHint: String {
        let action = advisor.attachment == nil ? "Отправить вопрос" : "Разобрать выписку"
        return FinanceLayout.isPhone ? action : "\(action) (Enter)"
    }
}
