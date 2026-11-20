import SwiftUI
import Charts
import FocusCore

struct HealthView: View {
    @ObservedObject var store: HealthStore
    @ObservedObject var sessionStore: SessionStore

    @AppStorage("healthTracker") private var tracker: HealthTracker = .adderall
    @State private var backdateKind: HealthKind = .fap
    @State private var justLogged: UUID?
    @State private var showBackdate = false
    @State private var backdate = Date()
    @State private var cachedWeeks: [HealthWeek] = []

    private let accent = Color(red: 0.62, green: 0.48, blue: 0.95)

    private var weeks: [HealthWeek] { cachedWeeks }

    private var weeksCacheKey: String {
        let ev = store.events(tracker)
        return "\(tracker.rawValue)|\(ev.count)|\(ev.first?.id.uuidString ?? "")|\(sessionStore.sessions.count)"
    }

    private func refreshWeeks() {
        cachedWeeks = store.weeks(tracker, count: 12, sessionStore: sessionStore)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Picker("", selection: $tracker) {
                    ForEach(HealthTracker.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if tracker == .adderall {
                    AdderallCheckInCard(store: .shared) { day, trends in
                        AdderallCheckInWindowController.shared.open(day: day, trends: trends)
                    }
                    AdderallDayView(store: store)
                    DisclosureGroup("Weekly trends") {
                        VStack(spacing: 14) { statsRow; chartCard; weeksCard }
                            .padding(.top, 12)
                    }
                    .font(.system(size: 13, weight: .medium))
                } else {
                    logCard
                    statsRow
                    chartCard
                    weeksCard
                    recentCard
                }
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 18)
        }
        .onAppear {
            store.refresh()
            refreshWeeks()
        }
        .onChange(of: weeksCacheKey) { _, _ in refreshWeeks() }
    }

    // MARK: - Log

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                label(tracker.displayName)
                Spacer()
                TimelineView(.everyMinute) { ctx in
                    Text(lastText(now: ctx.date))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                ForEach(tracker.kinds) { kind in
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { justLogged = store.log(kind) }
                        let id = justLogged
                        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                            if justLogged == id { withAnimation { justLogged = nil } }
                        }
                    } label: {
                        Group {
                            if tracker.kinds.count == 1 {
                                Label("Log now", systemImage: "plus")
                                    .font(.system(size: 13, weight: .semibold))
                            } else {
                                VStack(spacing: 0) {
                                    Text("+\(kind.amount)")
                                        .font(.system(size: 13, weight: .bold, design: .rounded))
                                    Text(kind.displayName.replacingOccurrences(of: " \(kind.amount)", with: ""))
                                        .font(.system(size: 9, weight: .semibold))
                                        .opacity(0.85)
                                }
                            }
                        }
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(accent.opacity(0.85)))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plainHit)
                }

                Button {
                    backdate = Date()
                    backdateKind = tracker.kinds.first ?? .fap
                    showBackdate = true
                } label: {
                    Image(systemName: "calendar.badge.plus")
                        .font(.system(size: 13))
                        .frame(width: 36, height: 34)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12)))
                }
                .buttonStyle(.plainHit)
                .help("Log at an earlier time")
                .popover(isPresented: $showBackdate, arrowEdge: .bottom) { backdatePopover }
            }

            if let id = justLogged {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Logged").foregroundStyle(.secondary)
                    Spacer()
                    Button("Undo") {
                        store.delete(id: id)
                        withAnimation { justLogged = nil }
                    }
                    .buttonStyle(.plainHit)
                    .foregroundStyle(accent)
                }
                .font(.system(size: 11, weight: .medium))
                .transition(.opacity)
            }
        }
        .padding(12)
        .contentCard()
    }

    private var backdatePopover: some View {
        VStack(spacing: 10) {
            if tracker.kinds.count > 1 {
                Picker("", selection: $backdateKind) {
                    ForEach(tracker.kinds) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            DatePicker("", selection: $backdate, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
                .datePickerStyle(.graphical)
            Button("Log at this time") {
                store.log(backdateKind, at: backdate)
                showBackdate = false
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(12)
    }

    private func lastText(now: Date) -> String {
        if tracker == .adderall, let dose = store.latestToday(.adderall, now: now) {
            let mins = Int(now.timeIntervalSince(dose.date) / 60)
            return "\(dose.kind.displayName) at \(dose.date.formatted(date: .omitted, time: .shortened)) · \(durationText(minutes: Double(mins))) ago"
        }
        guard let days = store.daysSinceLast(tracker) else { return "Nothing logged yet" }
        switch days {
        case 0: return "Last: today"
        case 1: return "Last: yesterday"
        default: return "Last: \(days) days ago"
        }
    }

    // MARK: - Stats

    private var statsRow: some View {
        let w = weeks
        let thisWeek = w.last?.total ?? 0
        let lastWeek = w.dropLast().last?.total ?? 0
        let firstWeek = store.events(tracker).last.map { store.weekStart($0.date) } ?? .distantFuture
        let prior = w.dropLast().suffix(8).filter { $0.start >= firstWeek }
        let avg = prior.isEmpty ? 0 : Double(prior.map(\.total).reduce(0, +)) / Double(prior.count)
        let unit = tracker.unit
        let dash = "—"
        return HStack(spacing: 8) {
            stat("\(thisWeek)\(unit)", "this week")
            stat(prior.isEmpty ? dash : "\(lastWeek)\(unit)", "last week")
            stat(prior.isEmpty ? dash : unit.isEmpty ? String(format: "%.1f", avg) : "\(Int(avg.rounded()))\(unit)",
                 prior.count < 8 ? "\(prior.count)-wk avg" : "8-wk avg")
            stat(store.events(tracker).count < 2 ? dash : "\(store.longestGapDays(tracker))d", "longest gap")
        }
    }

    private func stat(_ value: String, _ caption: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 17, weight: .bold, design: .rounded))
            Text(caption).font(.system(size: 9)).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .contentCard(cornerRadius: 14)
    }

    // MARK: - Chart

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            label(tracker.unit.isEmpty ? "Per week, last 12 weeks" : "mg per week, last 12 weeks")
            Chart(weeks) { w in
                BarMark(
                    x: .value("Week", w.start, unit: .weekOfYear),
                    y: .value("Total", w.total)
                )
                .foregroundStyle(accent.gradient)
                .cornerRadius(3)
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine()
                    AxisValueLabel().font(.system(size: 8))
                }
            }
            .chartXAxis {
                AxisMarks(values: weeks.reversed().enumerated().filter { $0.offset % 3 == 0 }.map(\.element.start)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day()).font(.system(size: 8))
                }
            }
            .frame(height: 110)
        }
        .padding(12)
        .contentCard()
    }

    // MARK: - Weeks vs focus

    private var weeksCard: some View {
        let w = Array(weeks.suffix(8).reversed())
        let maxCount = max(1, w.map(\.total).max() ?? 1)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Week").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
                Spacer()
                Text("Focus").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
            }
            ForEach(w) { week in
                HStack(spacing: 8) {
                    Text(week.start, format: .dateTime.month(.abbreviated).day())
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .leading)
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(accent.opacity(0.7))
                            .frame(width: max(2, geo.size.width * CGFloat(week.total) / CGFloat(maxCount)))
                            .opacity(week.total == 0 ? 0.25 : 1)
                    }
                    .frame(height: 8)
                    Text("\(week.total)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .frame(width: 28, alignment: .trailing)
                    Text(String(format: "%.1fh", week.focusHours))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }
            }
            ForEach([onOffInsight, focusInsight].compactMap { $0 }, id: \.self) { insight in
                Text(insight)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .padding(12)
        .contentCard()
    }

    /// Splits completed weeks at the median count and compares average focus
    /// hours — the "does this track with procrastination?" question.
    private var focusInsight: String? {
        let done = weeks.dropLast().filter { $0.focusHours > 0 }
        guard done.count >= 4 else { return nil }
        let sorted = done.map(\.total).sorted()
        let median = sorted[sorted.count / 2]
        let heavy = done.filter { $0.total > median }
        let light = done.filter { $0.total <= median }
        guard !heavy.isEmpty, !light.isEmpty else { return nil }
        let avg: ([HealthWeek]) -> Double = { $0.map(\.focusHours).reduce(0, +) / Double($0.count) }
        return String(format: "Weeks with more than %d%@: %.1fh focus on average, vs %.1fh in the rest.",
                      median, tracker.unit, avg(heavy), avg(light))
    }

    private var onOffInsight: String? {
        guard tracker == .adderall, let r = store.focusOnVsOff(tracker, sessionStore: sessionStore) else { return nil }
        return String(format: "Dose days: %.1fh focus on average (%d days), vs %.1fh on days off (%d days).",
                      r.on, r.onDays, r.off, r.offDays)
    }

    // MARK: - Recent

    private var recentCard: some View {
        let recent = Array(store.events(tracker).prefix(12))
        return VStack(alignment: .leading, spacing: 6) {
            label("Recent")
            if recent.isEmpty {
                Text("Tap Log now each time. Patterns show up after a few weeks.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            ForEach(recent) { e in
                HStack {
                    Text(e.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    if tracker.kinds.count > 1 {
                        Text(e.kind.displayName).foregroundStyle(accent)
                    }
                    Spacer()
                    Text(e.date, format: .dateTime.hour().minute())
                        .foregroundStyle(.secondary)
                    Button {
                        store.delete(id: e.id)
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 9)).iconTarget(28, height: 18)
                    }
                    .buttonStyle(.plainHit)
                    .padding(.horizontal, -9).padding(.vertical, -4)
                    .foregroundStyle(.tertiary)
                    .help("Delete")
                }
                .font(.system(size: 11))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentCard()
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
    }
}
