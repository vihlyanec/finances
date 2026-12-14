import Charts
import FinanceCore
import SwiftUI

struct AnalyticsScreen: View {
    let book: Ledger
    let today: Date
    @State private var horizon = 30
    @State private var showMethod = false
    @State private var selectedMonth: Date?

    var body: some View {
        let forecast = book.forecast(now: today, days: horizon)
        let calendar = Calendar.current
        let month = calendar.dateInterval(of: .month, for: selectedMonth ?? today)?.start ?? today
        let shortfall = Money(clamping: max(0, -Int128(forecast.lowestBalance)))

        VStack(alignment: .leading, spacing: 12) {
            ForecastChart(
                month: month,
                days: book.monthlyCashFlow(for: month, now: today, calendar: calendar),
                today: today
            ) { direction in
                selectedMonth = calendar.date(byAdding: .month, value: direction, to: month)
            }
            .id(month)

            FinanceLayout.rowOnDesktop(spacing: 8) {
                Text("Прогноз от сегодня").font(.system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if !FinanceLayout.isPhone { Spacer() }
                FinanceSegments(
                    selection: $horizon,
                    choices: [14, 30, 60, 90].map { FinanceOption($0, title: "\($0) дней") },
                    label: "Горизонт прогноза"
                )
                .frame(width: FinanceLayout.isPhone ? nil : 292)
            }
            FinanceLayout.rowOnDesktop(spacing: 12) {
                riskMetric(
                    "Можно тратить в день",
                    value: rub(forecast.safeDaily),
                    detail: forecast.firstShortfall == nil ? "С учётом плана на \(horizon) дней" : "В плане есть дни с нехваткой",
                    icon: "gauge.with.needle",
                    tint: forecast.firstShortfall == nil ? Palette.accent : Palette.negative
                )
                riskMetric(
                    shortfall > 0 ? "Максимальная нехватка" : "Минимум по прогнозу",
                    value: rub(shortfall > 0 ? shortfall : forecast.lowestBalance),
                    detail: forecast.lowestDay.map { fullDate($0.date) } ?? "Сегодня",
                    icon: "arrow.down.to.line",
                    tint: forecast.lowestBalance < 0 ? Palette.negative : Palette.accent
                )
                riskMetric(
                    "В конце периода",
                    value: rub(forecast.endingBalance),
                    detail: forecast.days.last.map { fullDate($0.date) } ?? "Сегодня",
                    icon: "flag.checkered",
                    tint: forecast.endingBalance < 0 ? Palette.negative : Palette.accent
                )
            }

            riskTable(forecast)

            expenseBreakdown(month: month, now: today)

            DisclosureGroup(isExpanded: $showMethod) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Приложение берёт текущие остатки и добавляет по датам невыполненные планы с учётом повторов, ожидаемые платежи по долгам и расчётные проценты по счетам.")
                    Text("Лимит показывает, какую одинаковую сумму можно тратить каждый день выбранного периода, сохраняя неотрицательный доступный остаток. Он учитывает доступные деньги и суммы для покрытия минуса по другим счетам. Будущие проценты видны в прогнозе, но исключены из лимита, так как расходы снижают начисления.")
                    Text("Календарь показывает свободный остаток на конец дня. Прошедшие дни отражают фактические операции, с сегодняшнего дня учитывается и план. Лимит дополнительно учитывает, сколько денег доступно прямо сейчас.")
                    Text("Просроченный разовый платёж учитывается сегодня. Для повторяющегося расхода прогноз добавляет остаток с последней прошедшей даты. Чтобы просроченное поступление снова появилось в прогнозе, перенесите его на ожидаемую дату.")
                }
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .padding(.top, 9)
            } label: {
                Text("Как считается прогноз")
                    .font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 4)
        }
    }

    private func riskMetric(_ title: String, value: String, detail: String, icon: String, tint: Color) -> some View {
        FinanceCard(padding: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Glyph(icon, tint: tint, size: 22)
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                }
                Text(value)
                    .font(.system(size: 23, weight: .semibold))
                    .tracking(-0.55)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.54)
                    .foregroundStyle(tint == Palette.negative ? tint : Palette.text)
                Text(detail)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
        }
    }

    private func riskTable(_ forecast: Forecast) -> some View {
        let riskyDays = forecast.days.filter { $0.isShortfall || !$0.overdrawnAccountIDs.isEmpty }
        return FinanceCard(padding: 13) {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeading("Дни риска", subtitle: "Ближайшие \(horizon) дней от сегодня")
                if riskyDays.isEmpty {
                    HStack(spacing: 9) {
                        Glyph("checkmark", size: 30)
                        Text("На этом горизонте плановых просадок не видно.")
                            .foregroundStyle(Palette.muted)
                            .font(.system(size: 12))
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(riskyDays) { day in
                            riskRow(day)
                            if day.id != riskyDays.last?.id { Divider().overlay(Palette.line) }
                        }
                    }
                }
            }
        }
    }

    private func riskRow(_ day: ForecastDay) -> some View {
        let accounts = book.accounts.compactMap { account -> String? in
            guard day.overdrawnAccountIDs.contains(account.id),
                  let balance = day.accountBalances[account.id] else { return nil }
            return "\(account.name) \(rub(balance))"
        }
        return HStack(spacing: 10) {
            Glyph(day.isShortfall ? "exclamationmark.triangle" : "arrow.left.arrow.right", tint: day.isShortfall ? Palette.negative : Palette.amber, size: 25)
            Text(shortDate(day.date))
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 77, alignment: .leading)
            if !accounts.isEmpty {
                Text(accounts.joined(separator: "  ·  "))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 10)
            Text(day.isShortfall ? "Не хватает \(rub(Money(clamping: -Int128(day.balance))))" : "Нужен перевод")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(day.isShortfall ? Palette.negative : Palette.amber)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func expenseBreakdown(month: Date, now: Date) -> some View {
        let calendar = Calendar.current
        let period = calendar.dateInterval(of: .month, for: month)
        let today = calendar.startOfDay(for: now)
        let groups = Dictionary(grouping: book.entries.filter {
            guard let period else { return false }
            return $0.kind == .expense
                && calendar.startOfDay(for: $0.date) <= today
                && $0.date >= period.start && $0.date < period.end
        }, by: \.categoryID)
        let totals = groups.map { id, entries in
            let category = book.categories.first { $0.id == id }
            return (id, category, entries.reduce(Int64.zero) { $0 + $1.amount })
        }.sorted { $0.2 > $1.2 }
        let total = totals.reduce(Int64.zero) { $0 + $1.2 }

        return FinanceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeading("Расходы по категориям", subtitle: monthTitle(month))
                if totals.isEmpty {
                    EmptyNotice("Расходов за месяц пока нет", detail: "Здесь появятся внесённые расходы.", symbol: "chart.bar.xaxis")
                } else {
                    ForEach(totals, id: \.0) { _, category, amount in
                        let color = category.map { Palette.color($0.color) } ?? Palette.muted
                        HStack(spacing: 11) {
                            Glyph(category?.icon ?? "tag", tint: color, size: 31)
                            Text(category?.name ?? "Без категории")
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: FinanceLayout.isPhone ? 108 : 136, alignment: .leading)
                                .lineLimit(1)
                            GeometryReader { proxy in
                                Capsule()
                                    .fill(color.opacity(0.70))
                                    .frame(width: proxy.size.width * Double(amount) / Double(max(1, total)))
                            }
                            .frame(height: 6)
                            .background(Palette.raised, in: Capsule())
                            .accessibilityHidden(true)
                            Text(rub(amount))
                                .font(.system(size: 12, weight: .semibold))
                                .monospacedDigit()
                                .frame(width: FinanceLayout.isPhone ? 86 : 116, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

struct ForecastChart: View {
    private struct Month {
        let start: Date
        let days: [MonthlyCashFlowDay]
        let today: Date
        let shift: (Int) -> Void

        var subtitle: String {
            if let lastDay = days.last, today >= lastDay.end { return "Фактические суммы по дням" }
            if today < start { return "Прогноз по дням" }
            return "Факт и прогноз по дням"
        }
    }

    private let forecast: Forecast?
    private let month: Month?
    private let open: (() -> Void)?
    private let timeline: [Date]

    @State private var pinned: Date?
    @State private var hover: Date?

    init(forecast: Forecast, open: (() -> Void)? = nil) {
        self.forecast = forecast
        self.open = open
        month = nil
        timeline = forecast.days.map(\.date)
    }

    init(month: Date, days: [MonthlyCashFlowDay], today: Date, shiftMonth: @escaping (Int) -> Void) {
        forecast = nil
        open = nil
        self.month = Month(start: month, days: days, today: today, shift: shiftMonth)
        timeline = days.map(\.plotDate)
    }

    var body: some View {
        FinanceCard(padding: month == nil ? 17 : 13) {
            VStack(alignment: .leading, spacing: month == nil ? 12 : 9) {
                header
                if timeline.isEmpty {
                    EmptyNotice("Нет дней для прогноза", detail: "Выберите другой месяц.", symbol: "calendar")
                } else {
                    chart
                        .frame(height: month == nil ? 172 : 228)
                        .padding(.trailing, 4)
                    summary
                }
            }
        }
    }

    @ViewBuilder
    private var header: some View {
        if let month {
            VStack(alignment: .leading, spacing: 8) {
                FinanceLayout.rowOnDesktop(spacing: 8) {
                    SectionHeading("Доходы, расходы и остаток", subtitle: month.subtitle)
                    if !FinanceLayout.isPhone { Spacer(minLength: 8) }
                    HStack(spacing: 5) {
                        pagerButton(-1, previous: "Предыдущий месяц", next: "Следующий месяц") { month.shift(-1) }
                        Text(monthTitle(month.start))
                            .font(.system(size: 12, weight: .semibold))
                            .frame(minWidth: 113)
                            .accessibilityAddTraits(.isHeader)
                        pagerButton(1, previous: "Предыдущий месяц", next: "Следующий месяц") { month.shift(1) }
                    }
                    .padding(3)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 9))
                }
                HStack(spacing: 12) {
                    legend("Доходы", tint: Palette.positive, isColumn: true)
                    legend("Расходы", tint: Palette.negative, isColumn: true)
                    legend("Свободный остаток", tint: Palette.accent)
                }
            }
        } else {
            HStack(alignment: .top) {
                SectionHeading("Прогноз остатка", subtitle: "Доступные деньги с учётом плана")
                Spacer(minLength: 5)
                if let open {
                    Button(action: open) { Label("Подробнее", systemImage: "arrow.up.right") }
                        .buttonStyle(FinanceButtonStyle())
                }
            }
        }
    }

    private var chart: some View {
        Chart {
            if let month {
                flowMarks(month.days)
            } else if let forecast {
                balanceMarks(forecast)
            }
        }
        .chartXScale(domain: chartDates, range: .plotDimension(padding: month == nil ? 5 : 0))
        .chartYScale(domain: chartRange)
        .chartXAxis {
            AxisMarks(values: tickDates) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        let label = month == nil ? shortDate(date) : String(Calendar.current.component(.day, from: date))
                        Text(label).font(.system(size: 10)).foregroundStyle(Palette.muted)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6))
                    .foregroundStyle(Palette.line)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(axisAmount(number)).font(.system(size: 10)).foregroundStyle(Palette.muted)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let frame = geometry[anchor]
                    Rectangle()
                        .fill(.clear)
                        .contentShape(.rect)
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let point):
                                hover = date(at: point, in: frame, proxy: proxy)
                            case .ended:
                                hover = nil
                            }
                        }
                        .onTapGesture { point in
                            if let date = date(at: point, in: frame, proxy: proxy) { pinned = date }
                        }
                        .accessibilityHidden(true)

                    if let hovered = hover, month != nil, let offset = proxy.position(forX: hovered) {
                        Text(fullDate(hovered))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 7))
                            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.line) }
                            .position(x: min(max(frame.minX + offset, frame.minX + 76), frame.maxX - 76), y: frame.minY + 13)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .accessibilityLabel(month == nil ? "График прогнозируемого остатка по дням" : "Доходы, расходы и свободный остаток по дням месяца")
    }

    private func date(at point: CGPoint, in frame: CGRect, proxy: ChartProxy) -> Date? {
        guard frame.contains(point), let target = proxy.value(atX: point.x - frame.minX, as: Date.self) else { return nil }
        return timeline.min {
            abs($0.timeIntervalSince(target)) < abs($1.timeIntervalSince(target))
        }
    }

    @ChartContentBuilder
    private func balanceMarks(_ forecast: Forecast) -> some ChartContent {
        ForEach(forecast.days) { day in
            AreaMark(x: .value("Дата", day.date), y: .value("Остаток", wholeRubles(day.balance)))
                .interpolationMethod(.monotone)
                .foregroundStyle(.linearGradient(
                    colors: [Palette.accent.opacity(0.23), Palette.accent.opacity(0.03)],
                    startPoint: .top,
                    endPoint: .bottom
                ))
        }
        RuleMark(y: .value("Ноль", 0))
            .foregroundStyle(Palette.faint.opacity(0.55))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
        ForEach(forecast.days) { day in
            LineMark(x: .value("Дата", day.date), y: .value("Остаток", wholeRubles(day.balance)))
                .foregroundStyle(Palette.accent)
                .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.monotone)
        }
        ForEach(forecast.days.filter(\.isShortfall)) { day in
            PointMark(x: .value("Дата", day.date), y: .value("Остаток", wholeRubles(day.balance)))
                .foregroundStyle(Palette.negative)
                .symbolSize(19)
        }
        if let day = forecast.days.first(where: { $0.date == activeDate }) {
            selectionRule(at: day.date)
            PointMark(x: .value("Выбранный день", day.date), y: .value("Остаток", wholeRubles(day.balance)))
                .foregroundStyle(day.isShortfall ? Palette.negative : Palette.accent)
                .symbolSize(63)
        }
    }

    @ChartContentBuilder
    private func flowMarks(_ days: [MonthlyCashFlowDay]) -> some ChartContent {
        let selectedDate = activeDate ?? defaultDate
        ForEach(days) { day in
            if day.income > 0 {
                flowBar(day, title: "Доходы", value: wholeRubles(day.income), tint: Palette.positive)
            }
            if day.expense > 0 {
                flowBar(day, title: "Расходы", value: -wholeRubles(day.expense), tint: Palette.negative)
            }
        }
        RuleMark(y: .value("Ноль", 0.0))
            .foregroundStyle(Palette.faint)
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
        ForEach(days) { day in
            LineMark(x: .value("Дата", day.plotDate), y: .value("Свободный остаток", wholeRubles(day.balance)))
                .foregroundStyle(Palette.accent)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.linear)
        }
        ForEach(days.filter { $0.shortfall > 0 || $0.accountShortfall > 0 }) { day in
            PointMark(x: .value("Дата", day.plotDate), y: .value("Свободный остаток", wholeRubles(day.balance)))
                .foregroundStyle(balanceTint(day))
                .symbolSize(22)
        }
        if let day = days.first(where: { $0.plotDate == selectedDate }) {
            selectionRule(at: day.plotDate)
            PointMark(x: .value("Выбранный день", day.plotDate), y: .value("Свободный остаток", wholeRubles(day.balance)))
                .foregroundStyle(balanceTint(day))
                .symbolSize(64)
        }
    }

    private func flowBar(_ day: MonthlyCashFlowDay, title: String, value: Double, tint: Color) -> some ChartContent {
        let halfWidth = day.end.timeIntervalSince(day.date) * 0.28
        return RectangleMark(
            xStart: .value("Начало столбца", day.plotDate.addingTimeInterval(-halfWidth)),
            xEnd: .value("Конец столбца", day.plotDate.addingTimeInterval(halfWidth)),
            yStart: .value(title, min(0, value)),
            yEnd: .value(title, max(0, value))
        )
        .foregroundStyle(tint.opacity(0.65))
    }

    private func balanceTint(_ day: MonthlyCashFlowDay) -> Color {
        if day.shortfall > 0 { return Palette.negative }
        return day.accountShortfall > 0 ? Palette.amber : Palette.accent
    }

    private func selectionRule(at date: Date) -> some ChartContent {
        RuleMark(x: .value("Выбранный день", date))
            .foregroundStyle(Palette.faint.opacity(0.7))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .accessibilityHidden(true)
    }

    private func legend(_ title: String, tint: Color, isColumn: Bool = false) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(tint.opacity(isColumn ? 0.55 : 1))
                .frame(width: isColumn ? 5 : 12, height: isColumn ? 11 : 2)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.muted)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var summary: some View {
        let date = activeDate ?? defaultDate
        return Group {
            if let month, let day = month.days.first(where: { $0.plotDate == date }) {
                monthDaySummary(day)
            } else {
                HStack(spacing: 8) {
                    if let day = forecast?.days.first(where: { $0.date == date }) { balanceSummary(day) }
                    dayPager(from: date)
                }
            }
        }
        .font(.system(size: 11, weight: .medium))
        .monospacedDigit()
        .padding(.horizontal, 10)
        .padding(.vertical, month == nil ? 6 : 8)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
    }

    private func monthDaySummary(_ day: MonthlyCashFlowDay) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(fullDate(day.date))
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 5)
                dayPager(from: day.plotDate)
            }

            HStack(alignment: .top, spacing: 8) {
                dailyMetric("Доходы", amount: day.income, tint: Palette.positive)
                dailyMetric("Расходы", amount: day.expense, tint: Palette.negative)
                dailyMetric("Остаток на конец дня", amount: day.balance, tint: balanceTint(day))
            }

            if day.shortfall > 0 {
                dailyWarning("Не хватает \(rub(day.shortfall))", symbol: "exclamationmark.triangle", tint: Palette.negative)
            } else if day.accountShortfall > 0 {
                dailyWarning("Нужен перевод \(rub(day.accountShortfall))", symbol: "arrow.left.arrow.right", tint: Palette.amber)
            }

            Text("С начала месяца · доходы \(rub(day.incomeTotal)) · расходы \(rub(day.expenseTotal))")
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func dailyMetric(_ title: String, amount: Money, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .foregroundStyle(Palette.muted)
                .lineLimit(2, reservesSpace: FinanceLayout.isPhone)
                .fixedSize(horizontal: false, vertical: true)
            Text(rub(amount))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func dailyWarning(_ title: String, symbol: String, tint: Color) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(tint)
    }

    private func dayPager(from date: Date?) -> some View {
        HStack(spacing: 3) {
            stepButton(-1, from: date)
            stepButton(1, from: date)
        }
    }

    @ViewBuilder
    private func balanceSummary(_ day: ForecastDay) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(shortDate(day.date)).foregroundStyle(Palette.muted)
            Text(rub(day.balance))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(day.isShortfall ? Palette.negative : Palette.text)
        }
        .accessibilityElement(children: .combine)
        Spacer(minLength: 2)
        if day.income != 0 || day.expense != 0 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) {
                    if day.income != 0 {
                        Label(signedRub(day.income), systemImage: "arrow.down.left")
                            .foregroundStyle(Palette.positive)
                    }
                    if day.expense != 0 {
                        Label(signedRub(-day.expense), systemImage: "arrow.up.right")
                            .foregroundStyle(Palette.negative)
                    }
                }
                Image(systemName: "calendar.badge.clock").foregroundStyle(Palette.muted)
                    .help("Поступления \(rub(day.income)), списания \(rub(day.expense))")
            }
        } else {
            Text("Без движений в плане")
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
        }
    }

    private func stepButton(_ offset: Int, from date: Date?) -> some View {
        let target = (timeline.firstIndex { $0 == date } ?? 0) + offset
        let enabled = timeline.indices.contains(target)
        return pagerButton(offset, previous: "Предыдущий день", next: "Следующий день") {
            guard enabled else { return }
            hover = nil
            pinned = timeline[target]
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.34)
    }

    private func pagerButton(_ direction: Int, previous: String, next: String, action: @escaping () -> Void) -> some View {
        let label = direction < 0 ? previous : next
        return Button(action: action) {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 24, height: 25)
        }
        .buttonStyle(RowHighlightStyle())
        .accessibilityLabel(label)
        .help(label)
    }

    private var activeDate: Date? { hover ?? pinned }

    private var defaultDate: Date? {
        guard let month else { return timeline.first }
        let upcoming = month.days.drop { $0.end <= month.today }
        let days = upcoming.isEmpty ? month.days[...] : upcoming
        return (days.first { $0.shortfall > 0 } ?? days.first { $0.accountShortfall > 0 } ?? days.first)?.plotDate
    }

    private var chartDates: ClosedRange<Date> {
        if let days = month?.days, let first = days.first, let last = days.last {
            return first.date...last.end
        }
        let first = timeline.first ?? .now
        let last = timeline.last ?? first
        return first...max(last, first.addingTimeInterval(60))
    }

    private var chartRange: ClosedRange<Double> {
        let minimum: Double
        let maximum: Double
        if let days = month?.days {
            minimum = min(0, wholeRubles(days.map(\.balance).min() ?? 0), -wholeRubles(days.map(\.expense).max() ?? 0))
            maximum = max(0, wholeRubles(days.map(\.balance).max() ?? 0), wholeRubles(days.map(\.income).max() ?? 0))
        } else {
            minimum = min(0, wholeRubles(forecast?.lowestBalance ?? 0))
            maximum = max(0, wholeRubles(forecast?.days.map(\.balance).max() ?? 0))
        }
        let padding = max(1, (maximum - minimum) * 0.12)
        return (minimum - padding)...(maximum + padding)
    }

    private var tickDates: [Date] {
        let last = timeline.count - 1
        guard last > 3 else { return timeline }
        return [0, last / 4, last / 2, last * 3 / 4, last].map { timeline[$0] }
    }

    private func wholeRubles(_ amount: Money) -> Double { Double(amount) / 100 }

    private func axisAmount(_ number: Double) -> String {
        switch abs(number) {
        case 1_000_000...:
            return (number / 1_000_000).formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "ru_RU"))) + " млн"
        case 1_000...:
            return (number / 1_000).formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "ru_RU"))) + " тыс."
        default:
            return number.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "ru_RU")))
        }
    }
}

private extension MonthlyCashFlowDay {
    var plotDate: Date { date.addingTimeInterval(end.timeIntervalSince(date) / 2) }
}
