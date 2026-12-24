import FinanceCore
import SwiftUI

struct OverviewScreen: View {
    let book: Ledger
    let isDemo: Bool
    let today: Date
    let select: (FinancePage) -> Void
    let edit: (EditorRoute) -> Void
    let showDemo: () -> Void

    var body: some View {
        let forecast = book.forecast(now: today, days: 30)
        VStack(spacing: 16) {
            #if os(iOS)
            mobileBalance(forecast)
            #else
            FinanceLayout.rowOnDesktop(spacing: 16) {
                mainBalance(forecast)
                SpendLimitCard(forecast: forecast, horizon: 30) { select(.analytics) }
                    .frame(width: FinanceLayout.isPhone ? nil : 290)
            }
            #endif

            if book.entries.isEmpty && book.plans.isEmpty && book.accounts.allSatisfy({ $0.openingBalance == 0 }) {
                startCard
            }

            FinanceLayout.rowOnDesktop(spacing: 16) {
                ForecastChart(forecast: forecast) { select(.analytics) }
                upcoming.frame(width: FinanceLayout.isPhone ? nil : 290)
            }

            FinanceLayout.rowOnDesktop(spacing: 16) {
                recent
                accountPreview.frame(width: FinanceLayout.isPhone ? nil : 290)
            }
        }
        .padding(.bottom, 1)
    }

    #if os(iOS)
    private func mobileBalance(_ forecast: Forecast) -> some View {
        let total = book.accounts.reduce(Int64.zero) { $0 + book.balance(for: $1.id, through: today) }
        let hasRisk = forecast.firstShortfall != nil || forecast.firstAccountShortfall != nil
        return FinanceCard {
            VStack(alignment: .leading, spacing: 12) {
                Button { select(.accounts) } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Label("Доступно к тратам", systemImage: "wallet.bifold")
                                .font(.headline)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").foregroundStyle(Palette.accent)
                        }
                        Text(rub(forecast.startingBalance))
                            .font(.largeTitle.weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.58)
                        Text("На всех счетах \(rub(total))")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(Palette.muted)
                    }
                    .foregroundStyle(Palette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(RowHighlightStyle())
                .accessibilityHint("Открыть счета")
                Divider()
                Button { select(.analytics) } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Можно тратить в день")
                                .font(.subheadline)
                                .foregroundStyle(Palette.muted)
                            Text(rub(forecast.safeDaily))
                                .font(.title2.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(Palette.text)
                            if hasRisk {
                                Label(forecastTag(forecast), systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(forecast.firstShortfall != nil ? Palette.negative : Palette.amber)
                                    .font(.subheadline.weight(.medium))
                            } else {
                                Text("С учётом плана на 30 дней")
                                    .font(.footnote)
                                    .foregroundStyle(Palette.muted)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").foregroundStyle(Palette.accent)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(RowHighlightStyle())
                .accessibilityHint("Открыть аналитику")
            }
        }
    }
    #else
    private func mainBalance(_ forecast: Forecast) -> some View {
        let total = book.accounts.reduce(Int64.zero) { $0 + book.balance(for: $1.id, through: today) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Доступно к тратам", systemImage: "wallet.bifold")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.heroLabel)
                Spacer()
                Button { select(.accounts) } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 33, height: 33)
                }
                .buttonStyle(OverviewArrowButtonStyle())
                .accessibilityLabel("Открыть счета")
                .help("Открыть счета")
            }

            Text(rub(forecast.startingBalance))
                .font(.system(size: 47, weight: .semibold))
                .tracking(-2.2)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.52)
                .padding(.top, 5)
                .accessibilityLabel("Доступно к тратам, \(rub(forecast.startingBalance))")

            Spacer(minLength: 10)

            HStack(spacing: 12) {
                Text("На всех счетах  \(rub(total))")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Palette.heroText.opacity(0.075), in: Capsule())
                Spacer(minLength: 0)
                Text(forecastTag(forecast))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(forecast.firstShortfall == nil ? Palette.heroLabel : Palette.negative)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 23)
        .padding(.vertical, 19)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 167)
        .foregroundStyle(Palette.heroText)
        .background {
            BalanceBackdrop()
        }
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(Palette.heroBorder, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
    #endif

    private func forecastTag(_ forecast: Forecast) -> String {
        if let date = forecast.firstShortfall {
            return "Нехватка с \(shortDate(date))"
        }
        if let date = forecast.firstAccountShortfall {
            return "Риск по счёту \(shortDate(date))"
        }
        return "Прогноз на 30 дней"
    }

    private var startCard: some View {
        FinanceCard(padding: 14) {
            FinanceLayout.rowOnDesktop(spacing: 13, alignment: .center) {
                HStack(spacing: 13) {
                    Glyph(FinanceLayout.isPhone ? "wallet.bifold" : "sparkle.magnifyingglass", size: 37)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Начните с текущих остатков")
                            .font(FinanceLayout.isPhone ? .headline : .system(size: 13, weight: .semibold))
                        Text("Сверьте счета и добавьте ожидаемые поступления и платежи.")
                            .font(FinanceLayout.isPhone ? .subheadline : .system(size: 12))
                            .foregroundStyle(Palette.muted)
                    }
                }
                if !FinanceLayout.isPhone { Spacer(minLength: 6) }
                FinanceLayout.rowOnDesktop(spacing: 8, alignment: .center) {
                    if !isDemo {
                        Button(action: showDemo) {
                            Text("Посмотреть пример").frame(maxWidth: FinanceLayout.isPhone ? .infinity : nil)
                        }
                        .buttonStyle(FinanceButtonStyle())
                    }
                    Button { select(.accounts) } label: {
                        Text("Мои счета").frame(maxWidth: FinanceLayout.isPhone ? .infinity : nil)
                    }
                    .buttonStyle(FinanceButtonStyle(primary: true))
                }
            }
        }
    }

    private var upcoming: some View {
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: 29, to: today) ?? today
        let oneOffs = book.plans.filter { $0.recurrence == nil }
            .map { PlanOccurrence(plan: $0, date: $0.date, calendar: calendar) }
        let repeats = book.plannedOccurrences(from: today, through: end, calendar: calendar)
            .filter { $0.isScheduled && $0.plan.recurrence != nil }
        let actuals = book.actualsByOccurrence(through: today, calendar: calendar)
        let occurrences = (oneOffs + repeats).sorted { $0.date < $1.date }
        let pending = occurrences.lazy.compactMap { occurrence -> (occurrence: PlanOccurrence, remaining: Money)? in
            guard !occurrence.isSkipped else { return nil }
            let remaining = occurrence.plan.amount - actuals[occurrence.id, default: 0]
            return remaining > 0 ? (occurrence, remaining) : nil
        }
        let items = Array(pending.prefix(4))
        return FinanceCard(padding: 17) {
            VStack(alignment: .leading, spacing: 13) {
                HStack(alignment: .top) {
                    SectionHeading("На горизонте", subtitle: "Невыполненные планы")
                    Spacer(minLength: 5)
                    Button { edit(.new(planned: true)) } label: {
                        Image(systemName: "plus").accessibilityLabel("Добавить план")
                    }
                    .buttonStyle(FinanceButtonStyle())
                    .help("Добавить план")
                }
                if items.isEmpty {
                    EmptyNotice("Планов пока нет", detail: "Добавьте ожидаемый доход или расход.", symbol: "calendar.badge.plus")
                    Spacer(minLength: 5)
                } else {
                    VStack(spacing: 2) {
                        ForEach(items, id: \.occurrence.id) { item in
                            let plan = item.occurrence.plan
                            let income = plan.kind == .income
                            Button {
                                edit(.editPlan(item.occurrence))
                            } label: {
                                SummaryRow(
                                    icon: income ? "arrow.down.left" : "arrow.up.right",
                                    color: income ? Palette.positive : Palette.amber,
                                    title: plan.title,
                                    caption: shortDate(item.occurrence.date),
                                    amount: income ? signedRub(item.remaining) : rub(-item.remaining),
                                    amountColor: income ? Palette.positive : Palette.text
                                )
                            }
                            .buttonStyle(RowHighlightStyle())
                        }
                    }
                    Spacer(minLength: 0)
                }

                Button { select(.plan) } label: {
                    Label("Открыть план-факт", systemImage: "arrow.right")
                        .labelStyle(.trailingIcon)
                }
                .buttonStyle(FinanceButtonStyle())
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: FinanceLayout.isPhone ? nil : 272, alignment: .topLeading)
        }
    }

    private var recent: some View {
        let items = book.entries
            .sorted { $0.date > $1.date }
            .prefix(4)
        return FinanceCard(padding: 17) {
            VStack(alignment: .leading, spacing: 12) {
                #if os(iOS)
                mobileLink("Последние операции", page: .operations)
                #else
                HStack {
                    SectionHeading("Последние операции")
                    Spacer()
                    Button { select(.operations) } label: {
                        Label("Все операции", systemImage: "arrow.right")
                            .labelStyle(.trailingIcon)
                    }
                    .buttonStyle(FinanceButtonStyle())
                }
                #endif
                if items.isEmpty {
                    EmptyNotice("Операций пока нет", detail: "Первый доход или расход появится здесь.", symbol: "arrow.left.arrow.right")
                } else {
                    VStack(spacing: 2) {
                        ForEach(items) { entry in
                            let category = book.categories.first { $0.id == entry.categoryID }
                            let account = book.accounts.first { $0.id == entry.accountID }
                            let total = entry.postings.reduce(Int64.zero) { $0 + $1.amount }
                            let color = total > 0 ? Palette.positive : Palette.text
                            Button {
                                #if os(iOS)
                                edit(.editOperation(entry))
                                #else
                                if entry.planID != nil || entry.kind == .interest || entry.kind == .debtIn
                                    || entry.kind == .debtOut || entry.kind == .adjustment {
                                    select(.operations)
                                } else {
                                    edit(.editOperation(entry))
                                }
                                #endif
                            } label: {
                                SummaryRow(
                                    icon: category?.icon ?? entry.defaultGlyph,
                                    color: category.map { Palette.color($0.color) } ?? Palette.accent,
                                    title: entry.title,
                                    caption: [account?.name, shortDate(entry.date)].compactMap { $0 }.joined(separator: " · "),
                                    amount: total == 0 ? rub(entry.amount) : signedRub(total),
                                    amountColor: color
                                )
                            }
                            .buttonStyle(RowHighlightStyle())
                        }
                    }
                }
            }
        }
    }

    #if os(iOS)
    private func mobileLink(_ title: String, page: FinancePage) -> some View {
        Button { select(page) } label: {
            HStack(spacing: 12) {
                SectionHeading(title)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Palette.accent)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(RowHighlightStyle())
        .accessibilityHint("Открыть раздел «\(page.title)»")
    }
    #endif

    private var accountPreview: some View {
        FinanceCard(padding: 17) {
            VStack(alignment: .leading, spacing: 12) {
                #if os(iOS)
                mobileLink("Счета", page: .accounts)
                #else
                HStack {
                    SectionHeading("Счета")
                    Spacer()
                    Button { select(.accounts) } label: {
                        Image(systemName: "arrow.up.right").accessibilityLabel("Все счета")
                    }
                    .buttonStyle(FinanceButtonStyle())
                    .help("Все счета")
                }
                #endif
                VStack(spacing: 2) {
                    ForEach(book.activeAccounts.prefix(3)) { account in
                        Button { select(.accounts) } label: {
                            SummaryRow(
                                icon: account.icon,
                                color: Palette.color(account.color),
                                title: account.name,
                                caption: account.isSpendable ? "К тратам" : "Копилка",
                                amount: rub(book.balance(for: account.id, through: today)),
                                amountColor: Palette.text
                            )
                        }
                        .buttonStyle(RowHighlightStyle())
                    }
                }
            }
        }
    }
}

struct SpendLimitCard: View {
    let forecast: Forecast
    let horizon: Int
    var open: (() -> Void)?

    var body: some View {
        FinanceCard(padding: 17) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Glyph("gauge.with.needle", tint: forecast.firstShortfall == nil ? Palette.positive : Palette.negative, size: 33)
                    Text("Можно тратить")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                    Spacer(minLength: 4)
                    if let open {
                        Button(action: open) {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(FinanceButtonStyle())
                        .accessibilityLabel("Открыть аналитику")
                        .help("Открыть аналитику")
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(rub(forecast.safeDaily, decimals: forecast.safeDaily % 100 != 0))
                        .font(.system(size: 34, weight: .semibold))
                        .tracking(-1.25)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.52)
                    Text("/ день")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.muted)
                        .fixedSize()
                }
                .padding(.top, 10)
                .accessibilityElement(children: .combine)

                Spacer(minLength: 9)
                Text(forecast.firstShortfall == nil ? "С учётом плана на \(horizon) дней" : "В плане есть дни с нехваткой")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(forecast.firstShortfall == nil ? Palette.muted : Palette.negative)
                    .lineLimit(2)
            }
            .frame(height: 133)
        }
    }
}

private struct BalanceBackdrop: View {
    var body: some View {
        LinearGradient(colors: [Palette.heroStart, Palette.heroEnd], startPoint: .leading, endPoint: .bottomTrailing)
            .overlay {
                Canvas { context, size in
                    for index in 0..<18 {
                        let shift = CGFloat(index) * 11
                        var path = Path()
                        path.move(to: CGPoint(x: size.width * 0.22 + shift, y: size.height + 16))
                        path.addCurve(
                            to: CGPoint(x: size.width + 12, y: -84 + shift),
                            control1: CGPoint(x: size.width * 0.62 + shift * 0.39, y: size.height - 70 - shift * 0.28),
                            control2: CGPoint(x: size.width * 0.61, y: size.height * 0.67 + shift * 0.4)
                        )
                        context.stroke(path, with: .color(Palette.heroGlow.opacity(index.isMultiple(of: 4) ? 0.39 : 0.16)), lineWidth: 0.8)
                    }
                }
                .mask {
                    LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: .trailing)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}

private struct OverviewArrowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Palette.heroText)
            .background(Palette.heroText.opacity(configuration.isPressed ? 0.17 : 0.075), in: Circle())
    }
}

private struct SummaryRow: View {
    let icon: String
    let color: Color
    let title: String
    let caption: String
    let amount: String
    let amountColor: Color

    var body: some View {
        #if os(iOS)
        MobileAmountRow(icon: icon, tint: color, title: title, caption: caption,
                        amount: amount, amountColor: amountColor)
        #else
        HStack(spacing: 9) {
            Glyph(icon, tint: color, size: 31)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Text(caption)
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 3)
            Text(amount)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(amountColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        #endif
    }
}

struct RowHighlightStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: Configuration
        @State private var hovered = false

        var body: some View {
            configuration.label
                #if os(iOS)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
                #endif
                .background(
                    Palette.accent.opacity(configuration.isPressed ? 0.12 : hovered ? 0.07 : 0),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .onHover { hovered = $0 }
        }
    }
}

private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon
        }
    }
}

private extension LabelStyle where Self == TrailingIconLabelStyle {
    static var trailingIcon: TrailingIconLabelStyle { .init() }
}

private extension Entry {
    var defaultGlyph: String {
        switch kind {
        case .income: "arrow.down.left"
        case .expense: "arrow.up.right"
        case .transfer: "arrow.left.arrow.right"
        case .adjustment: "checkmark.circle"
        case .interest: "percent"
        case .debtIn, .debtOut: "person.2"
        }
    }
}
