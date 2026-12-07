import SwiftUI

@main
struct DayfundApp: App {
    var body: some Scene {
        WindowGroup { Dashboard() }
    }
}

struct Plan: Codable {
    var income: Int
    var savings: Int
    var startDate: DateComponents?
}

private let budgetCalendar = Calendar(identifier: .gregorian)

private func cycleStart(plan: Plan?, on day: Date) -> Date {
    let calendar = budgetCalendar
    let month = calendar.dateInterval(of: .month, for: day)!.start
    guard let components = plan?.startDate, let first = calendar.date(from: components) else { return month }
    if day < first { return first }
    func anchor(in month: Date) -> Date {
        let count = calendar.range(of: .day, in: .month, for: month)!.count
        return calendar.date(byAdding: .day, value: min(components.day ?? 1, count) - 1, to: month)!
    }
    let candidate = anchor(in: month)
    return candidate <= day ? candidate : anchor(in: calendar.date(byAdding: .month, value: -1, to: month)!)
}

struct Expense: Identifiable, Codable {
    var id = UUID()
    var title: String
    var amount: Int
    var date: Date
    var category: String? = nil
    var kind: String? = nil
}

struct MonthlyBill: Codable, Identifiable {
    var id = UUID()
    var name = ""
    var type = "EMI"
    var amount = 0
}

struct Ledger: Codable {
    var dailySavings: [String: Int]?
    var plan: Plan?
    var expenses: [Expense] = []
    var monthlyBills: [MonthlyBill]?
    var reserved: Int { (monthlyBills ?? []).reduce(0) { $0 + $1.amount } }
}

struct SpendingDay: Identifiable {
    let id: Int
    let date: Date
    let target: Int
    let spent: Int
    var difference: Int { target - spent }
}

struct Budget {
    let days: [SpendingDay]
    let daysLeft: Int
    let available: Int
    let salaryLeft: Int
    let todayLimit: Int
    let todayLeft: Int
    let closedDifference: Int
    let start: Date
    let end: Date
    var today: SpendingDay { days.last ?? SpendingDay(id: 0, date: start, target: 0, spent: 0) }

    init(plan: Plan, entries: [Expense], reserved: Int, now: Date) {
        let calendar = budgetCalendar
        let start = cycleStart(plan: plan, on: now)
        self.start = start
        let nextMonth = calendar.dateInterval(of: .month, for: start)!.end
        let nextDay = min(plan.startDate?.day ?? 1, calendar.range(of: .day, in: .month, for: nextMonth)!.count)
        let next = calendar.date(byAdding: .day, value: nextDay - 1, to: nextMonth)!
        end = calendar.date(byAdding: .day, value: -1, to: next)!
        let count = calendar.dateComponents([.day], from: start, to: next).day!
        let current = max(0, calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: now)).day! + 1)
        var totals = Array(repeating: 0, count: count)
        for entry in entries where entry.kind == nil && entry.date >= start && entry.date < next {
            let index = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: entry.date)).day!
            totals[index] += entry.amount
        }
        let pool = plan.income - reserved - plan.savings
        // Distribute the remaining paise across the final days of the month.
        let positive = max(0, pool)
        days = (0..<current).map { index in
            let day = index + 1
            let target = positive / count + (day > count - positive % count ? 1 : 0)
            return SpendingDay(id: day, date: calendar.date(byAdding: .day, value: day - 1, to: start)!, target: target, spent: totals[day - 1])
        }
        daysLeft = min(count, count - current + 1)
        let monthSpent = totals.prefix(current).reduce(0, +)
        salaryLeft = plan.income - monthSpent
        available = pool - monthSpent
        let spentToday = days.last?.spent ?? 0
        let safeToday = max(0, available + spentToday) / daysLeft
        todayLimit = min(days.last?.target ?? 0, safeToday)
        todayLeft = max(0, todayLimit - spentToday)
        closedDifference = days.dropLast().reduce(0) { $0 + $1.difference }
    }
}

func money(_ paise: Int) -> String {
    (Double(paise) / 100).formatted(.currency(code: "INR").locale(Locale(identifier: "en_IN")).precision(.fractionLength(paise % 100 == 0 ? 0 : 2)))
}

func parseMoney(_ text: String) -> Int? {
    let value = text.trimmingCharacters(in: .whitespaces)
        .replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
    guard value.range(of: #"^[0-9]{1,10}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil else { return nil }
    let parts = value.split(separator: ".")
    guard let whole = Int(parts[0]) else { return nil }
    let fraction = parts.count == 2 ? Int((String(parts[1]) + "0").prefix(2)) ?? 0 : 0
    return whole * 100 + fraction
}

private let paper = Color(white: 0.07)
private let accent = Color.white
private let categories = ["Food", "Travel", "Shopping", "Bills", "Other"]
private enum Screen: String, CaseIterable, Identifiable {
    case overview = "Overview", plan = "Salary split", activity = "Activity", insights = "Insights"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .plan: return "arrow.triangle.branch"
        case .activity: return "list.bullet"
        case .insights: return "chart.bar"
        }
    }
}
private extension View {
    func panel() -> some View {
        self.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18))
    }
}
private enum Editor: String, Identifiable {
    case salary, plan, expense
    var id: Self { self }
}

struct Dashboard: View {
    @AppStorage("dayfund.ledger.v1") private var saved = Data()
    @State private var ledger = Ledger()
    @State private var editor: Editor?
    @State private var pendingDelete: Expense?
    @State private var billDraft: MonthlyBill?
    @State private var error: String?
    @State private var locked = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            TabView {
                ForEach(Screen.allCases) { screen in
                    NavigationStack {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 20) {
                                Text(timeline.date.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                                    .font(.caption.monospaced()).tracking(1.4).foregroundStyle(.secondary)
                                switch screen {
                                case .overview:
                                    allowance(now: timeline.date)
                                    dailySummary(now: timeline.date)
                                    pulse(now: timeline.date)
                                case .plan:
                                    planCard()
                                    billsCard()
                                case .activity:
                                    dailyHistory(now: timeline.date)
                                    Button("Add expense") { editor = .expense }.buttonStyle(.borderedProminent).foregroundStyle(paper)
                                    history()
                                case .insights:
                                    pulse(now: timeline.date)
                                    categoryTotals(now: timeline.date)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                        }.background(paper).navigationTitle(screen.rawValue)
                    }.tabItem { Label(screen.rawValue, systemImage: screen.symbol) }
                }
            }
        }
        .tint(accent).preferredColorScheme(.dark)
        .onAppear {
            guard !saved.isEmpty else { return }
            do { ledger = try JSONDecoder().decode(Ledger.self, from: saved) }
            catch { locked = true; self.error = "Your saved ledger could not be opened. Your data is preserved." }
        }
        .disabled(locked)
        .sheet(item: $billDraft) { bill in
            BillForm(bill: bill, existing: (ledger.monthlyBills ?? []).contains { $0.id == bill.id }) { updated in
                var next = ledger
                var bills = next.monthlyBills ?? []
                if let index = bills.firstIndex(where: { $0.id == bill.id }) {
                    if let updated { bills[index] = updated } else { bills.remove(at: index) }
                } else if let updated { bills.append(updated) }
                next.monthlyBills = bills
                save(next)
            }
        }
        .sheet(item: $editor) { kind in
            EntryForm(isPlan: kind != .expense, salaryReceived: kind == .salary, plan: ledger.plan) { plan, expense in
                var next = ledger
                if let plan { next.plan = plan }
                if let expense { next.expenses.append(expense) }
                save(next)
            }
        }
        .alert("Dayfund", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
        .confirmationDialog("Delete this expense?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible, presenting: pendingDelete) { entry in
            Button("Delete " + entry.title, role: .destructive) {
                var next = ledger
                next.expenses.removeAll { $0.id == entry.id }
                save(next)
            }
        }
    }

    private func save(_ next: Ledger) {
        do { saved = try JSONEncoder().encode(next); ledger = next }
        catch { self.error = "Your changes could not be saved. Please try again." }
    }

    private func allowance(now: Date) -> some View {
        let budget = ledger.plan.map { budgetFor($0, now: now) }
        return VStack(alignment: .leading, spacing: 14) {
            Label("LEFT TO SPEND TODAY", systemImage: "sun.max").font(.subheadline.weight(.semibold)).foregroundStyle(accent)
            Text(budget.map { money($0.todayLeft) } ?? "Safe to spend")
                .font(.system(size: 52, weight: .bold, design: .rounded)).minimumScaleFactor(0.5).lineLimit(1)
            if let budget {
                Text(budget.start.formatted(.dateTime.day().month(.abbreviated)) + " – " + budget.end.formatted(.dateTime.day().month(.abbreviated))).font(.subheadline)
                if budget.days.isEmpty { Text("Your spending cycle starts on " + budget.start.formatted(date: .abbreviated, time: .omitted)) }
                spendingBar(spent: budget.today.spent, limit: budget.todayLimit, color: accent)
                Text(money(budget.today.spent) + " spent of " + money(budget.todayLimit) + " daily limit")
                if budget.today.spent > budget.todayLimit {
                    Text(money(budget.today.spent - budget.todayLimit) + " over today’s limit").font(.headline)
                }
            } else { Text("Set a savings goal to unlock your daily limit.") }
            Button(budget == nil ? "Add salary" : "Add expense") { editor = budget == nil ? .salary : .expense }
                .buttonStyle(.borderedProminent).tint(accent).foregroundStyle(paper)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(24).foregroundStyle(.white)
            .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 24))
    }

    private func budgetFor(_ plan: Plan, now: Date) -> Budget {
        Budget(plan: plan, entries: ledger.expenses, reserved: ledger.reserved, now: now)
    }

    private func spendingBar(spent: Int, limit: Int, color: Color) -> some View {
        let fraction = limit > 0 ? min(1, Double(spent) / Double(limit)) : (spent > 0 ? 1.0 : 0.0)
        return ProgressView(value: fraction)
            .progressViewStyle(.linear)
            .tint(spent > limit ? .red : color)
            .accessibilityLabel("Daily spending")
            .accessibilityValue(money(spent) + " spent of " + money(limit))
    }

    @ViewBuilder private func dailySummary(now: Date) -> some View {
        if let plan = ledger.plan {
            let budget = budgetFor(plan, now: now)
            VStack(alignment: .leading, spacing: 12) {
                Text("Your spending target").font(.title2.bold())
                metric("Today’s target", budget.today.target)
                metric("Spent today", budget.today.spent)
                metric(budget.today.difference < 0 ? "Over target today" : "Under target so far", abs(budget.today.difference))
                Divider()
                metric(budget.closedDifference < 0 ? "Over target through yesterday" : "Extra saved through yesterday", abs(budget.closedDifference))
                metric("Salary after logged expenses", budget.salaryLeft)
                metric(budget.available < 0 ? "Monthly shortfall" : "Spendable after bills and savings", abs(budget.available))
                Text("Targets use your current salary minus bills and savings goal. Days with no logged expenses count as zero spending.").font(.footnote).foregroundStyle(.secondary)
            }.panel()
        }
    }

    @ViewBuilder private func dailyHistory(now: Date) -> some View {
        if let plan = ledger.plan {
            let budget = budgetFor(plan, now: now)
            DisclosureGroup("Day-by-day spending") {
                if budget.days.isEmpty { Text("Tracking starts " + budget.start.formatted(date: .abbreviated, time: .omitted)) }
                ForEach(budget.days.reversed()) { day in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(day.date.formatted(.dateTime.day().month(.wide))).font(.headline)
                        Text("Target " + money(day.target) + " · Spent " + money(day.spent))
                        spendingBar(spent: day.spent, limit: day.target, color: accent)
                        Text(day.difference == 0 ? "On target" : money(abs(day.difference)) + (day.difference < 0 ? " over target" : day.id == budget.today.id ? " under so far" : " saved")).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                }
            }.panel()
        }
    }

    private func planCard() -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Label("MONTHLY INCOME", systemImage: "wallet.pass").font(.caption.monospaced()).foregroundStyle(accent)
            Text(ledger.plan.map { money($0.income) } ?? "—").font(.largeTitle.bold())
            if let plan = ledger.plan {
                ProgressView(value: Double(plan.savings), total: Double(plan.income))
                metric("Savings goal", plan.savings)
                metric("Monthly bills", ledger.reserved)
                let pool = plan.income - plan.savings - ledger.reserved
                metric(pool < 0 ? "Monthly shortfall" : "Monthly spending pool", abs(pool))
            }
            Button("Add salary") { editor = .salary }.buttonStyle(.borderedProminent).foregroundStyle(paper)
            if ledger.plan != nil { Button("Edit plan") { editor = .plan } }
        }.panel()
    }

    private func billsCard() -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Monthly bills").font(.title2.bold())
            Text("Reserve each bill once per month. Skip the separate expense entry when you pay it.").font(.subheadline).foregroundStyle(.secondary)
            ForEach(ledger.monthlyBills ?? []) { bill in
                Button { billDraft = bill } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(bill.name).font(.headline)
                            Text(bill.type).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(money(bill.amount)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption)
                    }.padding(.vertical, 5)
                }.buttonStyle(.plain)
            }
            Button("Add monthly bill") { billDraft = MonthlyBill() }.buttonStyle(.bordered)
        }.panel()
    }

    private func pulse(now: Date) -> some View {
        let calendar = Calendar.current
        let days = (-6...0).compactMap { calendar.date(byAdding: .day, value: $0, to: now) }
        let amounts = days.map { day in ledger.expenses.filter { $0.kind == nil && calendar.isDate($0.date, inSameDayAs: day) }.reduce(0) { $0 + $1.amount } }
        let peak = max(1, amounts.max() ?? 0)
        return VStack(alignment: .leading, spacing: 16) {
            Text("Spending pulse").font(.title2.bold())
            Text("Last 7 days").font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .bottom) {
                ForEach(days.indices, id: \.self) { i in
                    VStack {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.06))
                            RoundedRectangle(cornerRadius: 5).fill(i == days.count - 1 ? accent : Color.gray)
                                .frame(height: max(2, 88 * CGFloat(amounts[i]) / CGFloat(peak)))
                        }.frame(height: 88)
                        Text(days[i].formatted(.dateTime.weekday(.abbreviated))).font(.caption2)
                    }.accessibilityElement(children: .ignore).accessibilityLabel(days[i].formatted(.dateTime.weekday(.wide)) + ", " + money(amounts[i]))
                }
            }
        }.panel()
    }

    private func categoryTotals(now: Date) -> some View {
        let start = cycleStart(plan: ledger.plan, on: now)
        let tomorrow = budgetCalendar.date(byAdding: .day, value: 1, to: budgetCalendar.startOfDay(for: now))!
        let entries = ledger.expenses.filter { $0.kind == nil && $0.date >= start && $0.date < tomorrow }
        let groups = Dictionary(grouping: entries) { $0.category ?? "Other" }
        return VStack(alignment: .leading, spacing: 12) {
            Text("By category").font(.title2.bold())
            Text("This cycle").font(.caption).foregroundStyle(.secondary)
            if groups.isEmpty { Text("Log an expense to see where your money goes.").foregroundStyle(.secondary) }
            ForEach(groups.keys.sorted(), id: \.self) { key in
                metric(key, (groups[key] ?? []).reduce(0) { $0 + $1.amount })
            }
        }.panel()
    }

    @ViewBuilder private func history() -> some View {
        Text("Expense history").font(.title2.weight(.semibold))
        let entries = ledger.expenses.filter { $0.kind == nil }
        if entries.isEmpty {
            Text("Add your first expense. Include any spending from earlier this month so today’s limit is accurate.").foregroundStyle(.secondary)
        } else {
            LazyVStack(spacing: 12) {
                ForEach(entries.sorted { $0.date > $1.date }) { expense in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(expense.title).font(.headline)
                            Text(expense.date, style: .date).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(money(expense.amount)).monospacedDigit()
                        Button { pendingDelete = expense } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44)
                        }.accessibilityLabel("Delete " + expense.title)
                    }
                    Divider()
                }
            }
        }
    }

    private func metric(_ label: String, _ amount: Int) -> some View {
        HStack { Text(label); Spacer(); Text(money(amount)).fontWeight(.semibold).monospacedDigit() }
    }
}

private struct BillForm: View {
    let bill: MonthlyBill
    let existing: Bool
    let submit: (MonthlyBill?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var type: String
    @State private var amount: String
    @State private var confirmRemoval = false

    init(bill: MonthlyBill, existing: Bool, submit: @escaping (MonthlyBill?) -> Void) {
        self.bill = bill
        self.existing = existing
        self.submit = submit
        _name = State(initialValue: bill.name)
        _type = State(initialValue: bill.type)
        _amount = State(initialValue: existing ? String(format: "%.2f", Double(bill.amount) / 100) : "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Bill name") { TextField("e.g. Bike loan", text: $name) }
                Picker("Type", selection: $type) {
                    ForEach(["EMI", "Membership", "Other"], id: \.self) { Text($0) }
                }
                Section("Monthly amount (₹)") { TextField("0.00", text: $amount).keyboardType(.decimalPad) }
                if existing {
                    Button("Remove monthly bill", role: .destructive) { confirmRemoval = true }
                }
            }
            .navigationTitle(existing ? "Edit monthly bill" : "Add monthly bill")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let value = parseMoney(amount), value > 0 else { return }
                        submit(MonthlyBill(id: bill.id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), type: type, amount: value))
                        dismiss()
                    }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (parseMoney(amount) ?? 0) <= 0)
                }
            }
            .confirmationDialog("Remove this bill from your monthly plan?", isPresented: $confirmRemoval, titleVisibility: .visible) {
                Button("Remove bill", role: .destructive) { submit(nil); dismiss() }
            }
        }
    }
}

private struct EntryForm: View {
    let isPlan: Bool
    let salaryReceived: Bool
    let submit: (Plan?, Expense?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var first: String
    @State private var second: String
    @State private var title = ""
    @State private var date = Date()
    @State private var category = "Other"

    init(isPlan: Bool, salaryReceived: Bool, plan: Plan?, submit: @escaping (Plan?, Expense?) -> Void) {
        self.salaryReceived = salaryReceived
        _date = State(initialValue: isPlan ? (plan.flatMap { p in p.startDate.flatMap { budgetCalendar.date(from: $0) } ?? budgetCalendar.dateInterval(of: .month, for: .now)?.start } ?? Date()) : Date())
        self.isPlan = isPlan
        self.submit = submit
        _first = State(initialValue: isPlan ? plan.map { String(format: "%.2f", Double($0.income) / 100) } ?? "" : "")
        _second = State(initialValue: plan.map { String(format: "%.2f", Double($0.savings) / 100) } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                if isPlan {
                    Section("Monthly income (₹)") { TextField("e.g. 10000", text: $first).keyboardType(.decimalPad) }
                    Section("Monthly savings goal (₹)") { TextField("e.g. 2000", text: $second).keyboardType(.decimalPad) }
                    if salaryReceived {
                        Text("Saving starts a new salary cycle today. Today’s expenses count toward Day 1.").font(.footnote)
                    } else {
                        DatePicker("Cycle start date", selection: $date, displayedComponents: .date)
                    }
                    if let income = parseMoney(first), let goal = parseMoney(second), goal > income {
                        Text("Your savings goal must fit within your income.").foregroundStyle(.red)
                    }
                } else {
                    Section("Expense") { TextField("What was it for?", text: $title) }
                    Section("Amount (₹)") { TextField("0.00", text: $first).keyboardType(.decimalPad) }
                    Picker("Category", selection: $category) { ForEach(categories, id: \.self) { Text($0) } }
                    DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                }
            }.navigationTitle(salaryReceived ? "Add salary" : (isPlan ? "Monthly plan" : "Add expense"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let amount = parseMoney(first), valid else { return }
                        if isPlan, let savings = parseMoney(second) { submit(Plan(income: amount, savings: savings, startDate: budgetCalendar.dateComponents([.year, .month, .day], from: salaryReceived ? Date() : date)), nil) }
                        else { submit(nil, Expense(title: title.trimmingCharacters(in: .whitespacesAndNewlines), amount: amount, date: date, category: category)) }
                        dismiss()
                    }.disabled(!valid)
                }
            }
        }
    }

    private var valid: Bool {
        guard let amount = parseMoney(first), amount > 0 else { return false }
        if isPlan { return parseMoney(second).map { $0 <= amount } ?? false }
        return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
