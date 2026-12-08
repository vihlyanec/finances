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

    var body: some View {
        let choice = choices.first { $0.value == selection }
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 7) {
                if let icon = choice?.icon {
                    FinanceIcon(icon)
                        .foregroundStyle(choice?.tint ?? Palette.accent)
                }
                Text(choice?.title ?? placeholder)
                    .foregroundStyle(choice == nil ? Palette.muted : Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 3)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.faint)
            }
            .compactFinanceField()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(choice?.title ?? placeholder)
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
                            .frame(height: FinanceLayout.isPhone ? 38 : 29)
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
            .frame(width: 236, height: CGFloat(max(1, min(choices.count, 8))) * (FinanceLayout.isPhone ? 40 : 31) + 10)
            .background(Palette.surface)
            .financePopover()
        }
    }
}

struct FinanceSegments<Value: Hashable>: View {
    @Binding var selection: Value
    let choices: [FinanceOption<Value>]
    let label: String

    var body: some View {
        Group {
            if FinanceLayout.isPhone && choices.count > 4 {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                    options
                }
            } else {
                HStack(spacing: 3) { options }
            }
        }
        .padding(3)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.line)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private var options: some View {
        ForEach(choices) { choice in
            Button {
                selection = choice.value
            } label: {
                HStack(spacing: 5) {
                    if let icon = choice.icon {
                        FinanceIcon(icon)
                    }
                    Text(choice.title).lineLimit(1)
                }
                .padding(.horizontal, FinanceLayout.isPhone ? 4 : 8)
                .frame(maxWidth: .infinity)
                .frame(height: FinanceLayout.isPhone ? 34 : 25)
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
    @State private var shownMonth = Date()

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ru_RU")
        calendar.firstWeekday = 2
        return calendar
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                shownMonth = calendar.dateInterval(of: .month, for: selection)?.start ?? selection
                isOpen.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "calendar").foregroundStyle(Palette.accent)
                    Text(placeholder ?? dateLabel(selection))
                        .foregroundStyle(placeholder == nil ? Palette.text : Palette.muted)
                    Spacer(minLength: 3)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.faint)
                }
                .compactFinanceField()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(placeholder ?? fullDate(selection))
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                monthGrid.financePopover()
            }

            if quickDates {
                HStack(spacing: 4) {
                    quickDate("Сегодня", offset: 0)
                    quickDate("Вчера", offset: -1)
                    quickDate("Позавчера", offset: -2)
                }
            }
        }
    }

    private func quickDate(_ title: String, offset: Int) -> some View {
        let today = calendar.startOfDay(for: Date())
        let date = calendar.date(byAdding: .day, value: offset, to: today) ?? today
        let isSelected = calendar.isDate(date, inSameDayAs: selection)
        return Button {
            choose(date)
        } label: {
            Text(title)
                .padding(.horizontal, 7)
                .frame(height: FinanceLayout.isPhone ? 28 : 22)
                .contentShape(.rect)
        }
        .buttonStyle(CompactChoiceStyle(selected: isSelected, fontSize: 10, fillsIdle: true))
        .disabled(!canChoose(date))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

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
        .frame(width: FinanceLayout.isPhone ? 308 : 258)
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
                .frame(height: FinanceLayout.isPhone ? 38 : 28)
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
        let height: CGFloat = FinanceLayout.isPhone ? 42 : 34
        return self.font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line)
                    .allowsHitTesting(false)
            }
            .contentShape(.rect)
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
                .font(.system(size: fontSize, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Palette.accent : Palette.text)
                .background {
                    RoundedRectangle(cornerRadius: 6).fill(background)
                }
                .opacity(isEnabled ? 1 : 0.42)
                .onHover { hovered = $0 }
        }

        private var background: Color {
            if selected { return Palette.accent.opacity(configuration.isPressed ? 0.22 : 0.14) }
            if isEnabled && (configuration.isPressed || hovered) { return Palette.accent.opacity(0.08) }
            return fillsIdle ? Palette.raised : .clear
        }
    }
}
