import SwiftUI

struct FinanceOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    let icon: String?
    let tint: Color

    var id: Value { value }

    init(_ value: Value, title: String, icon: String? = nil, tint: Color = Palette.accent) {
        self.value = value
        self.title = title
        self.icon = icon
        self.tint = tint
    }
}

struct FinanceSelect<Value: Hashable>: View {
    @Binding var selection: Value
    let choices: [FinanceOption<Value>]
    let placeholder: String
    let label: String
    @State private var isOpen = false
    #if os(iOS)
    @State private var query = ""
    #endif

    var body: some View {
        let choice = choices.first { $0.value == selection }
        Button {
            #if os(iOS)
            query = ""
            #endif
            isOpen.toggle()
        } label: {
            HStack(spacing: FinanceLayout.isPhone ? 8 : 7) {
                if let icon = choice?.icon {
                    FinanceIcon(icon)
                        #if os(iOS)
                        .font(.title3.weight(.medium))
                        .frame(minWidth: 24)
                        #endif
                        .foregroundStyle(choice?.tint ?? Palette.accent)
                        .accessibilityHidden(true)
                }
                Text(choice?.title ?? placeholder)
                    .foregroundStyle(choice == nil ? Palette.muted : Palette.text)
                    .lineLimit(FinanceLayout.isPhone ? nil : 1)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(FinanceLayout.isPhone ? .footnote.weight(.semibold) : .system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.faint)
            }
            .compactFinanceField()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(choice?.title ?? placeholder)
        #if os(iOS)
        .sheet(isPresented: $isOpen) {
            NavigationStack {
                choiceList
                    .navigationTitle(label)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Отмена", systemImage: "xmark") { isOpen = false }
                                .labelStyle(.iconOnly)
                        }
                    }
            }
            .presentationBackground(Palette.surface)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        #else
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            ScrollView {
                VStack(spacing: 2) {
                    if choices.isEmpty {
                        Text("Нет доступных вариантов")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .padding(9)
                    }
                    ForEach(choices) { option in
                        Button {
                            selection = option.value
                            isOpen = false
                        } label: {
                            HStack(spacing: 8) {
                                if let icon = option.icon {
                                    FinanceIcon(icon)
                                        .foregroundStyle(option.tint)
                                        .frame(width: 17)
                                }
                                Text(option.title)
                                    .lineLimit(1)
                                Spacer(minLength: 7)
                                if option.value == selection {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Palette.accent)
                                        .accessibilityHidden(true)
                                }
                            }
                            .frame(height: 29)
                            .padding(.horizontal, 7)
                            .contentShape(.rect)
                        }
                        .buttonStyle(CompactChoiceStyle(selected: option.value == selection))
                        .accessibilityAddTraits(option.value == selection ? .isSelected : [])
                    }
                }
                .padding(5)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: 236, height: CGFloat(max(1, min(choices.count, 8))) * 31 + 10)
            .background(Palette.surface)
            .financePopover()
        }
        #endif
    }

    #if os(iOS)
    @ViewBuilder
    private var choiceList: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = term.isEmpty ? choices : choices.filter { $0.title.localizedCaseInsensitiveContains(term) }
        let list = List(options) { option in
            Button {
                selection = option.value
                isOpen = false
            } label: {
                HStack(spacing: 12) {
                    if let icon = option.icon {
                        FinanceIcon(icon)
                            .font(.title3.weight(.medium))
                            .foregroundStyle(option.tint)
                            .frame(minWidth: 24)
                            .accessibilityHidden(true)
                    }
                    Text(option.title)
                        .foregroundStyle(Palette.text)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    if option.value == selection {
                        Image(systemName: "checkmark")
                            .foregroundStyle(Palette.accent)
                            .fontWeight(.semibold)
                            .accessibilityHidden(true)
                    }
                }
                .font(.body)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(option.value == selection ? .isSelected : [])
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            if options.isEmpty {
                Text(choices.isEmpty ? "Нет доступных вариантов" : "Ничего не найдено")
                    .font(.body)
                    .foregroundStyle(Palette.muted)
            }
        }
        if choices.count > 10 {
            list.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Поиск")
        } else {
            list
        }
    }
    #endif
}

struct FinanceSegments<Value: Hashable>: View {
    @Binding var selection: Value
    let choices: [FinanceOption<Value>]
    let label: String

    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var typeSize

    private var columns: Int {
        if typeSize.isAccessibilitySize { return 1 }
        if typeSize > .large || choices.contains(where: { $0.icon != nil }) { return 2 }
        return choices.count > 4 ? 3 : max(choices.count, 1)
    }
    #endif

    var body: some View {
        Group {
            #if os(iOS)
            VStack(spacing: 4) {
                ForEach(Array(stride(from: 0, to: choices.count, by: columns)), id: \.self) { index in
                    HStack(spacing: 4) {
                        options(choices[index..<min(index + columns, choices.count)])
                    }
                }
            }
            #else
            HStack(spacing: 3) { options(choices[...]) }
            #endif
        }
        .padding(FinanceLayout.isPhone ? 4 : 3)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: FinanceLayout.isPhone ? 12 : 9))
        .overlay {
            RoundedRectangle(cornerRadius: FinanceLayout.isPhone ? 12 : 9).strokeBorder(Palette.line)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private func options(_ options: ArraySlice<FinanceOption<Value>>) -> some View {
        ForEach(options) { choice in
            Button {
                selection = choice.value
            } label: {
                HStack(spacing: FinanceLayout.isPhone ? 8 : 5) {
                    if let icon = choice.icon {
                        FinanceIcon(icon)
                            #if os(iOS)
                            .font(.title3.weight(.medium))
                            .frame(minWidth: 24)
                            #endif
                            .accessibilityHidden(true)
                    }
                    Text(choice.title)
                        .lineLimit(FinanceLayout.isPhone ? nil : 1)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, FinanceLayout.isPhone ? 4 : 8)
                .padding(.vertical, FinanceLayout.isPhone ? 4 : 0)
                .frame(maxWidth: .infinity, minHeight: FinanceLayout.isPhone ? 44 : 25)
                .contentShape(.rect)
            }
            .buttonStyle(CompactChoiceStyle(selected: selection == choice.value))
            .accessibilityAddTraits(selection == choice.value ? .isSelected : [])
        }
    }
}

struct FinanceDateField: View {
    @Binding var selection: Date
    var range: ClosedRange<Date>? = nil
    var quickDates = true
    var label = "Дата"
    var placeholder: String? = nil
    var onSelect: (() -> Void)? = nil

    @State private var isOpen = false
    #if os(iOS)
    @State private var draftDate = Date()
    #else
    @State private var shownMonth = Date()
    #endif

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ru_RU")
        calendar.firstWeekday = 2
        return calendar
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 8 : 5) {
            Button {
                #if os(iOS)
                draftDate = range.map { min(max(selection, $0.lowerBound), $0.upperBound) } ?? selection
                #else
                shownMonth = calendar.dateInterval(of: .month, for: selection)?.start ?? selection
                #endif
                isOpen.toggle()
            } label: {
                HStack(spacing: FinanceLayout.isPhone ? 8 : 7) {
                    Image(systemName: "calendar")
                        #if os(iOS)
                        .font(.title3.weight(.medium))
                        .frame(minWidth: 24)
                        #endif
                        .foregroundStyle(Palette.accent)
                    Text(placeholder ?? dateLabel(selection))
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(placeholder == nil ? Palette.text : Palette.muted)
                    Spacer(minLength: 3)
                    Image(systemName: "chevron.down")
                        .font(FinanceLayout.isPhone ? .footnote.weight(.semibold) : .system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.faint)
                }
                .compactFinanceField()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(placeholder ?? fullDate(selection))
            #if os(iOS)
            .sheet(isPresented: $isOpen) {
                NavigationStack {
                    ScrollView {
                        DatePicker(label, selection: $draftDate,
                                   in: range ?? Date.distantPast...Date.distantFuture,
                                   displayedComponents: .date)
                            .datePickerStyle(.graphical)
                            .labelsHidden()
                            .padding(.horizontal, 12)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .navigationTitle(label)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Отмена", systemImage: "xmark") { isOpen = false }
                                .labelStyle(.iconOnly)
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Готово") { choose(calendar.startOfDay(for: draftDate)) }
                        }
                    }
                }
                .tint(Palette.accent)
                .environment(\.locale, Locale(identifier: "ru_RU"))
                .presentationBackground(Palette.surface)
                .presentationDetents([.height(456), .large])
                .presentationDragIndicator(.visible)
            }
            #else
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                monthGrid.financePopover()
            }
            #endif

            if quickDates {
                #if os(iOS)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { quickDateButtons }
                    VStack(spacing: 8) { quickDateButtons }
                }
                #else
                HStack(spacing: 4) { quickDateButtons }
                #endif
            }
        }
    }

    @ViewBuilder
    private var quickDateButtons: some View {
        quickDate("Сегодня", offset: 0)
        quickDate("Вчера", offset: -1)
        quickDate("Позавчера", offset: -2)
    }

    private func quickDate(_ title: String, offset: Int) -> some View {
        let today = calendar.startOfDay(for: Date())
        let date = calendar.date(byAdding: .day, value: offset, to: today) ?? today
        let isSelected = calendar.isDate(date, inSameDayAs: selection)
        return Button {
            choose(date)
        } label: {
            Text(title)
                .padding(.horizontal, FinanceLayout.isPhone ? 8 : 7)
                .frame(maxWidth: FinanceLayout.isPhone ? .infinity : nil, minHeight: FinanceLayout.isPhone ? 44 : 22)
                .contentShape(.rect)
        }
        .buttonStyle(CompactChoiceStyle(selected: isSelected, fontSize: 10, fillsIdle: true))
        .disabled(!canChoose(date))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    #if os(macOS)
    private var monthGrid: some View {
        VStack(spacing: 7) {
            HStack(spacing: 5) {
                monthButton(-1)
                Text(monthTitle(shownMonth))
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                monthButton(1)
            }
            HStack(spacing: 3) {
                ForEach(["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"], id: \.self) { name in
                    Text(name)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Palette.faint)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
                ForEach(gridDates, id: \.self) { date in
                    dayButton(date)
                }
            }
        }
        .padding(10)
        .frame(width: 258)
        .foregroundStyle(Palette.text)
        .background(Palette.surface)
    }

    private var gridDates: [Date] {
        let first = calendar.dateInterval(of: .month, for: shownMonth)?.start ?? shownMonth
        let leading = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let days = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
        let weeks = (leading + days + 6) / 7
        return (0..<(weeks * 7)).compactMap { calendar.date(byAdding: .day, value: $0 - leading, to: first) }
    }

    private func dayButton(_ date: Date) -> some View {
        let selected = calendar.isDate(date, inSameDayAs: selection)
        let inMonth = calendar.isDate(date, equalTo: shownMonth, toGranularity: .month)
        let isToday = calendar.isDateInToday(date)
        return Button {
            choose(date)
        } label: {
            Text(String(calendar.component(.day, from: date)))
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .overlay {
                    if isToday && !selected {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.accent.opacity(0.35))
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(CompactChoiceStyle(selected: selected))
        .opacity(inMonth || selected ? 1 : 0.62)
        .disabled(!canChoose(date))
        .accessibilityLabel(fullDate(date))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func monthButton(_ offset: Int) -> some View {
        let destination = calendar.date(byAdding: .month, value: offset, to: shownMonth) ?? shownMonth
        return Button {
            shownMonth = destination
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 26, height: 25)
                .contentShape(.rect)
        }
        .buttonStyle(CompactChoiceStyle())
        .disabled(!canShow(destination))
        .accessibilityLabel(offset < 0 ? "Предыдущий месяц" : "Следующий месяц")
    }

    #endif

    private func dateLabel(_ date: Date) -> String {
        if calendar.isDate(date, equalTo: Date(), toGranularity: .year) {
            return date.formatted(Date.FormatStyle().day().month(.wide).locale(Locale(identifier: "ru_RU")))
        }
        return fullDate(date)
    }

    private func canShow(_ month: Date) -> Bool {
        guard let range, let dates = calendar.dateInterval(of: .month, for: month) else { return true }
        return dates.start <= calendar.startOfDay(for: range.upperBound)
            && dates.end > calendar.startOfDay(for: range.lowerBound)
    }

    private func canChoose(_ date: Date) -> Bool {
        guard let range else { return true }
        let day = calendar.startOfDay(for: date)
        return day >= calendar.startOfDay(for: range.lowerBound) && day <= calendar.startOfDay(for: range.upperBound)
    }

    private func choose(_ date: Date) {
        guard canChoose(date) else { return }
        if let range {
            selection = min(max(date, range.lowerBound), range.upperBound)
        } else {
            selection = date
        }
        onSelect?()
        isOpen = false
    }
}

extension View {
    func compactFinanceField() -> some View {
        #if os(iOS)
        return self.font(.body)
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line)
                    .allowsHitTesting(false)
            }
            .contentShape(.rect)
        #else
        let height: CGFloat = 34
        return self.font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line)
                    .allowsHitTesting(false)
            }
            .contentShape(.rect)
        #endif
    }
}

private struct CompactChoiceStyle: ButtonStyle {
    var selected = false
    var fontSize: CGFloat = 12
    var fillsIdle = false

    func makeBody(configuration: Configuration) -> some View {
        CompactChoice(
            configuration: configuration,
            selected: selected,
            fontSize: fontSize,
            fillsIdle: fillsIdle
        )
    }

    private struct CompactChoice: View {
        let configuration: Configuration
        let selected: Bool
        let fontSize: CGFloat
        let fillsIdle: Bool
        @State private var hovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(FinanceLayout.isPhone
                      ? .subheadline.weight(selected ? .semibold : .medium)
                      : .system(size: fontSize, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Palette.accent : Palette.text)
                .background {
                    RoundedRectangle(cornerRadius: FinanceLayout.isPhone ? 8 : 6).fill(background)
                }
                .opacity(isEnabled ? 1 : 0.42)
                .onHover { hovered = $0 }
        }

        private var background: Color {
            if FinanceLayout.isPhone && selected && !fillsIdle && !configuration.isPressed {
                return Palette.surface
            }
            if selected { return Palette.accent.opacity(configuration.isPressed ? 0.22 : 0.14) }
            if isEnabled && (configuration.isPressed || hovered) { return Palette.accent.opacity(0.08) }
            return fillsIdle ? Palette.raised : .clear
        }
    }
}

#if os(iOS)
/// Tapping the title or margins toggles once, while dragging the switch remains native.
struct PhoneEditorSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
                .fixedSize(horizontal: false, vertical: true)
                .allowsHitTesting(false)
            Spacer(minLength: 0)
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Palette.accent)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .background {
            Color.clear
                .contentShape(.rect)
                .onTapGesture { configuration.isOn.toggle() }
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

private struct PhoneEditorFocusKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

/// Editors share a single scroll view so focusing a field never swaps its hierarchy.
struct PhoneEditorForm<Content: View>: View {
    let title: String
    let submitTitle: String
    @Binding var issue: String?
    let submit: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var hasFocusedField = false

    private var submitInToolbar: Bool {
        heightClass == .compact || typeSize.isAccessibilitySize
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content() }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            .onPreferenceChange(PhoneEditorFocusKey.self) { hasFocusedField = $0 }
            .background(Palette.canvas)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !submitInToolbar {
                    Button(action: submit) {
                        Text(submitTitle)
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .contentShape(.rect)
                    }
                    .buttonStyle(FinanceButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Palette.canvas)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                        .keyboardShortcut(.cancelAction)
                }
                if submitInToolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(submitTitle, systemImage: "checkmark", action: submit)
                            .labelStyle(.iconOnly)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                if hasFocusedField {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Скрыть клавиатуру", systemImage: "keyboard.chevron.compact.down") {
                            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                            to: nil, from: nil, for: nil)
                        }
                        .labelStyle(.iconOnly)
                    }
                }
            }
            .alert("Не удалось сохранить", isPresented: Binding(
                get: { issue != nil }, set: { if !$0 { issue = nil } }
            )) {
                Button("Закрыть", role: .cancel) { issue = nil }
            } message: {
                Text(issue ?? "")
            }
        }
        .tint(Palette.accent)
        .environment(\.locale, Locale(identifier: "ru_RU"))
    }
}

struct PhoneEditorInput: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var unit: String? = nil
    var allowsNegative = false
    var isNote = false
    var emphasized = false

    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundStyle(Palette.faint),
                      axis: isNote ? .vertical : .horizontal)
                .textFieldStyle(.plain)
                .lineLimit(1...(isNote ? 4 : 1))
                .font(unit == nil ? .body : (emphasized ? Font.title2.weight(.semibold) : Font.body).monospacedDigit())
                .keyboardType(unit == nil ? .default : allowsNegative ? .numbersAndPunctuation : .decimalPad)
                .focused($focused)
                .frame(minHeight: 44)
                .accessibilityLabel(label)
            if let unit {
                Text(unit)
                    .font(emphasized ? .title2 : .body)
                    .foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
            }
        }
        .compactFinanceField()
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Palette.accent, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .onTapGesture { focused = true }
        .preference(key: PhoneEditorFocusKey.self, value: focused)
    }
}
#endif
