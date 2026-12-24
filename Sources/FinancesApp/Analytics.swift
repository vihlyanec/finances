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
                Text("Прогноз от сегодня")
                    .font(FinanceLayout.isPhone ? .headline : .system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if !FinanceLayout.isPhone { Spacer() }
                FinanceSegments(
                    selection: $horizon,
                    choices: [14, 30, 60, 90].map { FinanceOption($0, title: "\($0) дней") },
                    label: "Горизонт прогноза"
                )
                .frame(width: FinanceLayout.isPhone ? nil : 292)
            }
            metrics {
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
                    Text("Зелёная линия начинается с доступного остатка на начало месяца и растёт с поступлениями. Синяя линия накапливает списания. Разница между линиями показывает свободный остаток на конец дня. График также учитывает переводы, которые меняют свободный остаток.")
                    Text("Прошедшие дни отражают фактические операции, с сегодняшнего дня учитывается и план. Лимит дополнительно учитывает, сколько денег доступно прямо сейчас.")
                    Text("Просроченный разовый платёж учитывается сегодня. Для повторяющегося расхода прогноз добавляет остаток с последней прошедшей даты. Чтобы просроченное поступление снова появилось в прогнозе, перенесите его на ожидаемую дату.")
                }
                .font(FinanceLayout.isPhone ? .body : .system(size: 12))
                .foregroundStyle(Palette.muted)
                .padding(.top, 9)
            } label: {
                Text("Как считается прогноз")
                    .font(FinanceLayout.isPhone ? .headline : .system(size: 13, weight: .semibold))
                    .frame(minHeight: FinanceLayout.isPhone ? 44 : nil)
            }
            .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private func metrics<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        #if os(iOS)
        FinanceCard {
            VStack(alignment: .leading, spacing: 8, content: content)
        }
        #else
        HStack(alignment: .top, spacing: 12, content: content)
        #endif
    }

    private func riskMetric(_ title: String, value: String, detail: String, icon: String, tint: Color) -> some View {
        #if os(iOS)
        MobileAmountRow(icon: icon, tint: tint, title: title, caption: detail,
                        amount: value, amountColor: tint == Palette.negative ? tint : Palette.text)
        #else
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
        #endif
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
                            .font(FinanceLayout.isPhone ? .subheadline : .system(size: 12))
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
        #if os(iOS)
        return VStack(alignment: .leading, spacing: 4) {
            Text(shortDate(day.date)).font(.subheadline.weight(.medium))
            Text(day.isShortfall ? "Не хватает \(rub(Money(clamping: -Int128(day.balance))))" : "Нужен перевод")
                .font(.headline)
                .foregroundStyle(day.isShortfall ? Palette.negative : Palette.amber)
            if !accounts.isEmpty {
                Text(accounts.joined(separator: "\n"))
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
            }
        }
        .monospacedDigit()
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        #else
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
        #endif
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
                        #if os(iOS)
                        VStack(alignment: .leading, spacing: 0) {
                            MobileAmountRow(icon: category?.icon ?? "tag", tint: color,
                                            title: category?.name ?? "Без категории", amount: rub(amount))
                            ProgressView(value: Double(amount), total: Double(max(1, total)))
                                .tint(Palette.accent)
                                .padding(.leading, 52)
                                .accessibilityHidden(true)
                        }
                        #else
                        HStack(spacing: 11) {
                            Glyph(category?.icon ?? "tag", tint: color, size: 31)
                            Text(category?.name ?? "Без категории")
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 136, alignment: .leading)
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
                                .frame(width: 116, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                        #endif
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
        let curve: MonthlyFlowCurve

        var subtitle: String {
            if let lastDay = days.last, today >= lastDay.end { return "С начала месяца · факт" }
            if today < start { return "С начала месяца · прогноз" }
            return "С начала месяца · факт и прогноз"
        }
    }

    private let forecast: Forecast?
    private let month: Month?
    private let open: (() -> Void)?
    private let timeline: [Date]

    @State private var pinned: Date?
    @State private var hover: Date?

    private static let fundsTitle = "Остаток + доходы"
    private static let outflowsTitle = "Расходы"
    private static let outflowDash: [CGFloat] = [5, 3]

    init(forecast: Forecast, open: (() -> Void)? = nil) {
        self.forecast = forecast
        self.open = open
        month = nil
        timeline = forecast.days.map(\.date)
    }

    init(month: Date, days: [MonthlyCashFlowDay], today: Date, shiftMonth: @escaping (Int) -> Void) {
        forecast = nil
        open = nil
        self.month = Month(start: month, days: days, today: today, shift: shiftMonth,
                           curve: MonthlyFlowCurve(start: month, days: days))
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
                    SectionHeading("Хватит ли денег", subtitle: month.subtitle)
                    if !FinanceLayout.isPhone { Spacer(minLength: 8) }
                    HStack(spacing: FinanceLayout.isPhone ? 8 : 5) {
                        pagerButton(-1, previous: "Предыдущий месяц", next: "Следующий месяц") { month.shift(-1) }
                        Text(monthTitle(month.start))
                            .font(FinanceLayout.isPhone ? .headline : .system(size: 12, weight: .semibold))
                            .multilineTextAlignment(.center)
                            .frame(minWidth: FinanceLayout.isPhone ? nil : 113, maxWidth: FinanceLayout.isPhone ? .infinity : nil)
                            .accessibilityAddTraits(.isHeader)
                        pagerButton(1, previous: "Предыдущий месяц", next: "Следующий месяц") { month.shift(1) }
                    }
                    .padding(3)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 9))
                }
                HStack(spacing: 12) {
                    legend(Self.fundsTitle, tint: Palette.positive)
                    legend(Self.outflowsTitle, tint: Palette.accent, dash: Self.outflowDash)
                }
            }
        } else {
            #if os(iOS)
            if let open {
                Button(action: open) {
                    HStack(spacing: 12) {
                        SectionHeading("Прогноз остатка", subtitle: "Доступные деньги на 30 дней")
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").foregroundStyle(Palette.accent)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(RowHighlightStyle())
                .accessibilityHint("Открыть аналитику")
            } else {
                SectionHeading("Прогноз остатка", subtitle: "Доступные деньги с учётом плана")
            }
            #else
            HStack(alignment: .top) {
                SectionHeading("Прогноз остатка", subtitle: "Доступные деньги с учётом плана")
                Spacer(minLength: 5)
                if let open {
                    Button(action: open) { Label("Подробнее", systemImage: "arrow.up.right") }
                        .buttonStyle(FinanceButtonStyle())
                }
            }
            #endif
        }
    }

    private var chart: some View {
        Chart {
            if let month {
                flowMarks(month)
            } else if let forecast {
                balanceMarks(forecast)
            }
        }
        .chartXScale(domain: chartDates, range: .plotDimension(padding: month == nil ? 5 : 0))
        .chartYScale(domain: chartRange)
        .chartXAxis {
            AxisMarks(values: tickDates) { value in
                AxisValueLabel(anchor: tickAnchor(value.as(Date.self))) {
                    if let date = value.as(Date.self) {
                        let label = month == nil ? shortDate(date) : String(Calendar.current.component(.day, from: date))
                        Text(label).font(FinanceLayout.isPhone ? .caption : .system(size: 10)).foregroundStyle(Palette.muted)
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
                        Text(axisAmount(number)).font(FinanceLayout.isPhone ? .caption : .system(size: 10)).foregroundStyle(Palette.muted)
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
        .accessibilityLabel(month == nil ? "График прогнозируемого остатка по дням" : "Начальный остаток с доходами и накопленные расходы")
    }

    private func tickAnchor(_ date: Date?) -> UnitPoint? {
        guard FinanceLayout.isPhone, month == nil, let date else { return nil }
        if date == timeline.first { return .topLeading }
        if date == timeline.last { return .topTrailing }
        return .top
    }

    private func date(at point: CGPoint, in frame: CGRect, proxy: ChartProxy) -> Date? {
        guard frame.contains(point) else { return nil }
        if let markers = month?.curve.markers {
            let localPoint = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
            for marker in markers {
                if let x = proxy.position(forX: marker.point.date),
                   let y = proxy.position(forY: marker.point.funds),
                   hypot(x - localPoint.x, y - localPoint.y) <= (FinanceLayout.isPhone ? 20 : 10) {
                    return marker.day.plotDate
                }
            }
        }
        guard let target = proxy.value(atX: point.x - frame.minX, as: Date.self) else { return nil }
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
    private func flowMarks(_ month: Month) -> some ChartContent {
        let selectedDate = activeDate ?? defaultDate
        ForEach(month.curve.points) { point in
            fundsMark(at: point.date, amount: point.funds)
            outflowsMark(at: point.date, amount: point.outflows)
        }
        if let day = month.days.first(where: { $0.plotDate == selectedDate }) {
            selectionRule(at: day.plotDate)
            PointMark(x: .value("Выбранный день", day.plotDate), y: .value(Self.fundsTitle, wholeRubles(day.fundsTotal)))
                .foregroundStyle(Palette.positive)
                .symbolSize(54)
                .accessibilityHidden(true)
            if day.fundsTotal != day.outflowTotal {
                PointMark(x: .value("Выбранный день", day.plotDate), y: .value(Self.outflowsTitle, wholeRubles(day.outflowTotal)))
                    .foregroundStyle(Palette.accent)
                    .symbolSize(54)
                    .accessibilityHidden(true)
            }
        }
        ForEach(month.curve.markers) { marker in
            PointMark(x: .value("Дата", marker.point.date), y: .value("Начало нехватки", marker.point.funds))
                .foregroundStyle(Palette.negative)
                .symbolSize(67)
                .accessibilityLabel(fullDate(marker.day.date))
                .accessibilityValue("Не хватает \(rub(marker.day.shortfall))")
        }
    }

    private func fundsMark(at date: Date, amount: Double) -> some ChartContent {
        LineMark(
            x: .value("Дата", date), y: .value(Self.fundsTitle, amount),
            series: .value("Линия", Self.fundsTitle)
        )
        .foregroundStyle(Palette.positive)
        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        .interpolationMethod(.linear)
    }

    private func outflowsMark(at date: Date, amount: Double) -> some ChartContent {
        LineMark(
            x: .value("Дата", date), y: .value(Self.outflowsTitle, amount),
            series: .value("Линия", Self.outflowsTitle)
        )
        .foregroundStyle(Palette.accent)
        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: Self.outflowDash))
        .interpolationMethod(.linear)
    }

    private func selectionRule(at date: Date) -> some ChartContent {
        RuleMark(x: .value("Выбранный день", date))
            .foregroundStyle(Palette.faint.opacity(0.7))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .accessibilityHidden(true)
    }

    private func legend(_ title: String, tint: Color, dash: [CGFloat] = []) -> some View {
        HStack(spacing: 5) {
            Path { path in
                path.move(to: CGPoint(x: 1, y: 2))
                path.addLine(to: CGPoint(x: 17, y: 2))
            }
            .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: dash))
            .frame(width: 18, height: 4)
            .accessibilityHidden(true)
            Text(title)
                .font(FinanceLayout.isPhone ? .footnote : .system(size: 11, weight: .medium))
                .foregroundStyle(Palette.muted)
        }
    }

    private var summary: some View {
        let date = activeDate ?? defaultDate
        return Group {
            if let month, let day = month.days.first(where: { $0.plotDate == date }) {
                monthDaySummary(day)
            } else {
                #if os(iOS)
                if let day = forecast?.days.first(where: { $0.date == date }) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(fullDate(day.date))
                                .font(.subheadline.weight(.medium))
                            Spacer(minLength: 0)
                            dayPager(from: date)
                        }
                        Text(rub(day.balance))
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(day.isShortfall ? Palette.negative : Palette.text)
                        if day.income != 0 {
                            Label(signedRub(day.income), systemImage: "arrow.down.left")
                                .foregroundStyle(Palette.positive)
                        }
                        if day.expense != 0 {
                            Label(signedRub(-day.expense), systemImage: "arrow.up.right")
                                .foregroundStyle(Palette.negative)
                        }
                        if day.income == 0 && day.expense == 0 {
                            Text("Без движений в плане").foregroundStyle(Palette.muted)
                        }
                    }
                }
                #else
                HStack(spacing: 8) {
                    if let day = forecast?.days.first(where: { $0.date == date }) { balanceSummary(day) }
                    dayPager(from: date)
                }
                #endif
            }
        }
        .font(FinanceLayout.isPhone ? .subheadline : .system(size: 11, weight: .medium))
        .monospacedDigit()
        .padding(.horizontal, 10)
        .padding(.vertical, month == nil ? 6 : 8)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
    }

    private func monthDaySummary(_ day: MonthlyCashFlowDay) -> some View {
        VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 12 : 7) {
            HStack {
                Text(fullDate(day.date))
                    .font(FinanceLayout.isPhone ? .subheadline.weight(.medium) : .system(size: 12, weight: .semibold))
                Spacer(minLength: 5)
                dayPager(from: day.plotDate)
            }

            if day.shortfall > 0 {
                Label("Не хватает \(rub(day.shortfall))", systemImage: "exclamationmark.circle")
                    .font(FinanceLayout.isPhone ? .title3.weight(.semibold) : .system(size: 19, weight: .semibold))
                    .foregroundStyle(Palette.negative)
            } else {
                Text("Остаток \(rub(day.balance))")
                    .font(FinanceLayout.isPhone ? .title3.weight(.semibold) : .system(size: 19, weight: .semibold))
                if day.accountShortfall > 0 {
                    Label("Нужен перевод \(rub(day.accountShortfall))", systemImage: "arrow.left.arrow.right")
                        .font(FinanceLayout.isPhone ? .body.weight(.medium) : .system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.amber)
                }
            }

            FinanceLayout.rowOnDesktop(spacing: 8) {
                cumulativeMetric(Self.fundsTitle, amount: day.fundsTotal, tint: Palette.positive)
                cumulativeMetric(Self.outflowsTitle, amount: day.outflowTotal, tint: Palette.accent)
            }
        }
    }

    private func cumulativeMetric(_ title: String, amount: Money, tint: Color) -> some View {
        #if os(iOS)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(title).foregroundStyle(Palette.muted)
                Spacer(minLength: 0)
                Text(rub(amount)).font(.body.weight(.medium)).foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).foregroundStyle(Palette.muted)
                Text(rub(amount)).font(.body.weight(.medium)).foregroundStyle(tint)
            }
        }
        .accessibilityElement(children: .combine)
        #else
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(rub(amount))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        #endif
    }

    private func dayPager(from date: Date?) -> some View {
        HStack(spacing: FinanceLayout.isPhone ? 4 : 3) {
            stepButton(-1, from: date)
            stepButton(1, from: date)
        }
        .fixedSize()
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
                .font(FinanceLayout.isPhone ? .body.weight(.semibold) : .system(size: 10, weight: .semibold))
                .frame(width: FinanceLayout.isPhone ? 44 : 24, height: FinanceLayout.isPhone ? 44 : 25)
                .contentShape(.rect)
                #if os(iOS)
                .foregroundStyle(Palette.accent)
                #endif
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
        return (days.first { $0.shortfall > 0 } ?? days.first)?.plotDate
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
            minimum = min(0, wholeRubles(days.first?.openingBalance ?? 0))
            maximum = max(0, wholeRubles(days.last?.fundsTotal ?? 0), wholeRubles(days.last?.outflowTotal ?? 0))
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
        if month != nil {
            return stride(from: 0, to: last, by: 7).map { timeline[$0] }
        }
        if FinanceLayout.isPhone { return [0, last / 2, last].map { timeline[$0] } }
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

private struct MonthlyFlowCurve {
    struct Point: Identifiable {
        let date: Date
        let funds: Double
        let outflows: Double

        var id: Date { date }

        func between(_ next: Point, time: Double, weight: Double) -> Point {
            Point(
                date: date.addingTimeInterval(next.date.timeIntervalSince(date) * time),
                funds: funds + (next.funds - funds) * weight,
                outflows: outflows + (next.outflows - outflows) * weight
            )
        }
    }

    struct ShortfallMarker: Identifiable {
        let point: Point
        let day: MonthlyCashFlowDay

        var id: Date { day.date }
    }

    private(set) var points: [Point] = []
    private(set) var markers: [ShortfallMarker] = []

    init(start: Date, days: [MonthlyCashFlowDay]) {
        guard let first = days.first, let last = days.last else { return }
        var previous = Point(date: start, funds: Double(first.openingBalance) / 100, outflows: 0)
        var previousBalance = first.openingBalance
        points.append(previous)
        if previousBalance < 0, first.balance < 0 {
            markers.append(ShortfallMarker(point: previous, day: first))
        }
        for day in days {
            let next = Point(date: day.plotDate, funds: Double(day.fundsTotal) / 100, outflows: Double(day.outflowTotal) / 100)
            if previous.funds != next.funds || previous.outflows != next.outflows {
                let crossing = Self.crossing(from: previous, to: next, previousBalance: previousBalance, balance: day.balance)
                let intermediate = Self.samples(from: previous, to: next, crossing: crossing)
                points.append(contentsOf: intermediate)
                if let crossing { markers.append(ShortfallMarker(point: crossing, day: day)) }
            }
            points.append(next)
            previous = next
            previousBalance = day.balance
        }
        points.append(Point(date: last.end, funds: previous.funds, outflows: previous.outflows))
    }

    private static func samples(from start: Point, to end: Point, crossing: Point?) -> [Point] {
        let intervals = 12
        var samples = (1..<intervals).map { index in
            let time = Double(index) / Double(intervals)
            // A common weight keeps the gap between the lines monotone throughout the transition.
            return start.between(end, time: time, weight: (1 - cos(.pi * time)) / 2)
        }
        if let crossing, crossing.date > start.date && crossing.date < end.date {
            samples.removeAll { $0.date == crossing.date }
            samples.append(crossing)
            samples.sort { $0.date < $1.date }
        }
        return samples
    }

    private static func crossing(from start: Point, to end: Point, previousBalance: Money, balance: Money) -> Point? {
        guard previousBalance >= 0, balance < 0 else { return nil }
        let weight = Double(previousBalance) / (Double(previousBalance) - Double(balance))
        let time = acos(1 - 2 * weight) / .pi
        let point = start.between(end, time: time, weight: weight)
        return Point(date: point.date, funds: point.funds, outflows: point.funds)
    }
}

private extension MonthlyCashFlowDay {
    var plotDate: Date { date.addingTimeInterval(end.timeIntervalSince(date) / 2) }
}
