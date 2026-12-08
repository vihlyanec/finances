import Foundation

public extension Ledger {
    static func starter(now: Date = Date()) -> Ledger {
        var ledger = Ledger()
        ledger.accounts = [
            Account(name: "Основной счёт", icon: "wallet.bifold.fill", color: "blue", interestStart: now),
            Account(name: "Обязательные платежи", icon: "calendar.badge.clock", color: "amber", isSpendable: false, interestStart: now),
            Account(name: "Резерв", icon: "shield.lefthalf.filled", color: "cyan", isSpendable: false, interestStart: now)
        ]
        ledger.categories = [
            Category(name: "Проекты", kind: .income, icon: "briefcase.fill", color: "blue"),
            Category(name: "Прочий доход", kind: .income, icon: "arrow.down.circle.fill", color: "blue"),
            Category(name: "Продукты", kind: .expense, icon: "cart.fill", color: "green"),
            Category(name: "Дом", kind: .expense, icon: "house.fill", color: "cyan"),
            Category(name: "Транспорт", kind: .expense, icon: "tram.fill", color: "blue"),
            Category(name: "Кафе", kind: .expense, icon: "cup.and.saucer.fill", color: "orange"),
            Category(name: "Подписки", kind: .expense, icon: "play.rectangle.fill", color: "coral"),
            Category(name: "Здоровье", kind: .expense, icon: "heart.fill", color: "red")
        ]
        return ledger
    }

    static func demo(now: Date = Date()) -> Ledger {
        var ledger = starter(now: now)
        let calendar = Calendar.current
        let date = calendar.startOfDay(for: now)
        func relative(_ offset: Int) -> Date {
            calendar.date(byAdding: .day, value: offset, to: date) ?? date
        }

        ledger.accounts[0].openingBalance = 7_000_000
        ledger.accounts[1].openingBalance = 2_500_000
        ledger.accounts[2].openingBalance = 4_000_000
        ledger.accounts[2].annualRate = 12
        ledger.accounts[2].accruesDaily = true

        let main = ledger.accounts[0].id
        let bills = ledger.accounts[1].id
        let reserve = ledger.accounts[2].id
        let project = ledger.categories[0].id
        let grocery = ledger.categories[2].id
        let home = ledger.categories[3].id
        let transportation = ledger.categories[4].id
        let coffee = ledger.categories[5].id
        let subscription = ledger.categories[6].id
        let incomeSplit = [Allocation(accountID: bills, percent: 20), Allocation(accountID: reserve, percent: 10)]
        ledger.allocations = incomeSplit

        let projectPlan = Plan(kind: .income, title: "Демо-проект · этап 2", amount: 10_000_000, date: relative(9), accountID: main, categoryID: project, allocations: incomeSplit)
        ledger.plans = [
            Plan(kind: .expense, title: "Пример аренды", amount: 5_000_000, date: relative(5), accountID: main, categoryID: home),
            Plan(kind: .expense, title: "Пример ежемесячной подписки", amount: 1_500_000, date: relative(3), accountID: bills, categoryID: subscription, recurrence: .monthly),
            Plan(kind: .expense, title: "Пример страхового платежа", amount: 2_500_000, date: relative(7), accountID: main, categoryID: home),
            projectPlan,
            Plan(kind: .expense, title: "Пример платежа за жильё", amount: 1_000_000, date: relative(12), accountID: bills, categoryID: home),
            Plan(kind: .income, title: "Демо-проект · итоговый платёж", amount: 8_000_000, date: relative(21), accountID: main, categoryID: project, allocations: incomeSplit),
            Plan(kind: .expense, title: "Пример будущей поездки", amount: 2_000_000, date: relative(25), accountID: main, categoryID: transportation)
        ]

        ledger.entries = [
            Entry(kind: .income, title: "Демо-проект · этап 1", amount: 2_000_000, date: relative(-6), accountID: main, categoryID: project, allocations: incomeSplit, planID: projectPlan.id),
            Entry(kind: .expense, title: "Пример покупки продуктов", amount: 500_000, date: relative(-1), accountID: main, categoryID: grocery),
            Entry(kind: .expense, title: "Пример оплаты в кафе", amount: 100_000, date: relative(-2), accountID: main, categoryID: coffee),
            Entry(kind: .expense, title: "Пример оплаты проезда", amount: 200_000, date: relative(-3), accountID: main, categoryID: transportation),
            Entry(kind: .transfer, title: "Пример перевода в резерв", amount: 500_000, date: relative(-2), accountID: main, destinationID: reserve)
        ]

        ledger.goals = [
            Goal(name: "Демо-цель · резерв", target: 20_000_000, accountID: reserve, icon: "shield.lefthalf.filled", color: "blue"),
            Goal(name: "Демо-цель · отпуск", target: 10_000_000, saved: 3_000_000, date: relative(112), icon: "airplane", color: "blue")
        ]
        ledger.debts = [
            Debt(name: "Демо-контрагент", direction: .owedToMe, amount: 1_000_000, date: relative(-15), dueDate: relative(17), accountID: main)
        ]
        return ledger
    }
}
