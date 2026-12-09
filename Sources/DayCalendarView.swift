import AppKit
import FocusCore
import SwiftUI

/// A change the Day page asks the Dashboard to make to the log.
enum DayEdit: Equatable {
    /// Log [start, end) as a category ("Break" for a break).
    case log(start: Date, end: Date, label: String)
    /// Leave [start, end) untracked.
    case clear(start: Date, end: Date)
}

/// Focus minutes for one day of the two-week strip.
struct DayStripDay: Identifiable, Equatable {
    let date: Date
    let minutes: Double
    var id: Date { date }
}

/// A drag over the log: a new stretch from an anchor, or a block's edge.
fileprivate struct CalendarDrag: Equatable {
    enum Mode: Equatable {
        case range(anchor: Date)
        case top(DayStory.Tracked)
        case bottom(DayStory.Tracked)
    }
    var mode: Mode
    var current: Date
}

/// The drag in progress, kept out of the page's own state so moving the
/// pointer redraws the preview alone, not every block and card on the page.
@Observable fileprivate final class CalendarDragState {
    var value: CalendarDrag?
}

/// Everything the hour grid draws, worked out once when the day's data
/// changes (and at most once a minute today) instead of on every redraw.
/// Each coordinate used to recompute the visible range from every lane and
/// each block scanned every observation, which made dragging and hovering lag.
fileprivate struct CalendarLayout {
    struct Block: Identifiable {
        let id: String
        let tracked: DayStory.Tracked
        /// Clipped to the grid.
        let a: Date
        let b: Date
        /// Blocks that overlap in the log sit side by side, as in Calendar.
        var column = 0
        var columns = 1
        var overlaps: [DayStory.Tracked] = []
        let flags: [DayStory.Fix]
        let notes: String
        let budget: Int
    }

    struct Gap: Identifiable {
        let id: Int
        let start: Date
        let end: Date
        let flagged: Bool
        let seenAs: String?
    }

    /// One shape per colour for the screen strip: plain shapes only move when
    /// the page scrolls, where a Canvas was redrawn span by span.
    struct ScreenShape: Identifiable {
        let id: String
        let category: String
        let uncertain: Bool
        let path: Path
    }

    /// Calendar events; events at the same time share one box (a midterm in
    /// the lecture's slot), others that overlap sit side by side.
    struct Event: Identifiable {
        let id: Int
        let titles: [String]
        let start: Date
        let end: Date
        var column = 0
        var columns = 1
    }

    static let hourHeight: CGFloat = 64

    var start: Date
    var end: Date
    var night: DayStory.Tracked?
    var fixes: [DayStory.Fix]
    var blocks: [Block] = []
    var gaps: [Gap] = []
    var screen: [ScreenShape] = []
    var events: [Event] = []
    /// What the coach saw, all blocks' lines in time order.
    var moments: [DayStory.Moment] = []

    var height: CGFloat { y(end) }
    var hours: [Date] { stride(from: 0, to: end.timeIntervalSince(start), by: 3600).map { start.addingTimeInterval($0) } }
    func y(_ d: Date) -> CGFloat { CGFloat(d.timeIntervalSince(start) / 3600) * Self.hourHeight }

    func frame(_ b: Block, width: CGFloat) -> CGRect {
        let inner = width - 4
        let w = inner / CGFloat(b.columns)
        let top = y(b.a)
        return CGRect(x: w * CGFloat(b.column), y: top + 1,
                      width: b.columns > 1 ? w - 3 : w, height: max(y(b.b) - top - 2, 2))
    }

    func frame(_ e: Event, width: CGFloat) -> CGRect {
        let w = width / CGFloat(e.columns)
        let top = y(max(e.start, start))
        let bottom = y(min(e.end, end))
        return CGRect(x: w * CGFloat(e.column), y: top + 1,
                      width: e.columns > 1 ? w - 3 : w, height: max(bottom - top - 2, 2))
    }

    static func arrange(_ blocks: inout [Block]) {
        let columns = DayStory.columns(blocks.map { ($0.a, $0.b) })
        for (i, c) in columns.enumerated() {
            blocks[i].column = c.column
            blocks[i].columns = c.columns
            blocks[i].overlaps = c.overlaps.map { blocks[$0].tracked }
        }
    }
}

fileprivate final class CalendarLayoutCache {
    struct Key: Equatable {
        let revision: Int
        let day: Date
        let showNight: Bool
        let dismissed: Int
        let minute: Int
    }

    private var key: Key?
    private var value: CalendarLayout?

    func layout(_ key: Key, make: () -> CalendarLayout) -> CalendarLayout {
        if key == self.key, let value { return value }
        let made = make()
        self.key = key
        value = made
        return made
    }
}

/// The Day page as a calendar: your log on an hour grid with what the screen
/// saw beside it and your classes next to that. Drag over any stretch to log
/// it as something, drag a block's edge to move it, click a block to change
/// it. Review steps through the stretches where the log and the screen or the
/// calendar disagree; a light day says why next to its numbers.
struct DayCalendarPage: View {
    @ObservedObject private var presence = PresenceMonitor.shared
    @ObservedObject private var profileStore = WorkspaceProfileStore.shared
    @ObservedObject private var evolution = TaxonomyEvolutionStore.shared
    @ObservedObject private var coachWorker = CoachDayWorker.shared
    @ObservedObject private var rulesStore = TrackingRulesStore.shared
    @ObservedObject var model: DayStoryModel
    @ObservedObject var settings: AppSettings
    let day: Date
    let focusMinutes: Double
    let goalHours: Double
    let categories: [String]
    let why: DayWhy.Report?
    let strip: [DayStripDay]
    let fixByTyping: AnyView?
    let scrollTo: (String) -> Void
    let selectDay: (Date) -> Void
    let edit: ([DayEdit], String) -> Void
    let openCoach: () -> Void
    var openReview: (() -> Void)? = nil
    var openCategoriesRules: ((CategoryRulesSheet.Tab) -> Void)? = nil
    var prep: PrepStore? = nil
    var openPrep: (() -> Void)? = nil

    enum Selection: Equatable {
        case block(DayStory.Tracked)
        case range(Date, Date)
        case fix(DayStory.Fix)
    }

    @State private var dismissed: Set<String> = Set(UserDefaults.standard.stringArray(forKey: DayStoryPage.dismissedKey) ?? [])
    @State private var selection: Selection?
    @State private var review: [DayStory.Fix] = []
    @State private var reviewIndex = 0
    @State private var dragState = CalendarDragState()
    /// Clears a drag the system cancelled (no onEnded), so its preview can't stay up.
    @GestureState private var pressing = false
    @State private var cache = CalendarLayoutCache()
    @State private var showNight = false
    @State private var highlight: DayWhy.Reason?
    @State private var editStart = Date()
    @State private var editEnd = Date()

    private static let hourHeight = CalendarLayout.hourHeight
    private static let gutter: CGFloat = 52
    private static let screenWidth: CGFloat = 12
    private static let eventWidth: CGFloat = 150

    private var calendar: Calendar { .current }
    private var dayStart: Date { calendar.startOfDay(for: day) }
    private var dayEnd: Date { calendar.date(byAdding: .day, value: 1, to: dayStart)! }
    private var isToday: Bool { calendar.isDateInToday(day) }
    private var limit: Date { min(dayEnd, Date()) }
    private var fixes: [DayStory.Fix] { layout.fixes }

    private var layout: CalendarLayout {
        cache.layout(.init(revision: model.revision, day: day, showNight: showNight, dismissed: dismissed.count,
                           minute: isToday ? Int(Date().timeIntervalSince1970 / 60) : 0), make: makeLayout)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if isToday, let banner = evolution.pendingBanner {
                evolutionBanner(banner)
            }
            overviewBand
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 24) {
                    mainColumn.frame(minWidth: 500, maxWidth: .infinity, alignment: .leading)
                    side.frame(width: 308)
                }
                VStack(alignment: .leading, spacing: 20) {
                    mainColumn
                    side
                }
            }
        }
        .onChange(of: day) { _, _ in
            selection = nil
            review = []
            highlight = nil
            showNight = false
        }
        .onChange(of: selection) { _, s in
            if case .block(let t) = s {
                editStart = t.start
                editEnd = t.end
            }
        }
    }

    // MARK: Adaptive taxonomy refinement banner

    private func evolutionBanner(_ banner: TaxonomyEvolutionStore.PendingBanner) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "sparkles")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(banner.headline)
                    .font(.system(size: 14, weight: .semibold))
                ForEach(banner.changes.prefix(3), id: \.self) { line in
                    Text("• \(line)")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                Button("Undo") { evolution.undoPendingBanner() }
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                    .buttonStyle(.plainHit)
                Button("Keep") { evolution.dismissBanner() }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(Capsule().fill(Color.accentColor))
                    .buttonStyle(.plainHit)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.accentColor.opacity(0.09)))
    }

    // MARK: Top overview band

    private var overviewBand: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 24) {
                facts
                Spacer(minLength: 8)
                Divider().frame(height: 62).opacity(0.6)
                dayStrip
            }
            VStack(alignment: .leading, spacing: 16) {
                facts
                Divider().opacity(0.5)
                dayStrip
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private var facts: some View {
        let goal = goalHours * 60
        let met = goal > 0 && focusMinutes >= goal
        let h = model.honesty
        return HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Focus").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
                Text(durationText(minutes: focusMinutes))
                    .font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(met ? Color.good : .primary)
                if goal > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule().fill(met ? Color.good : Color.accentColor)
                                .frame(width: focusMinutes > 0 ? max(4, geo.size.width * CGFloat(min(1, focusMinutes / goal))) : 0)
                        }
                    }
                    .frame(width: 140, height: 5)
                    .help(DeepFocusGuidance.shortNote)
                }
                Text(goalLine)
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 150, maxWidth: 205, alignment: .leading)

            if h.longestStretchMinutes >= 1 {
                let caption = h.breaksCount == 0
                    ? "Unbroken without drifting to news/feeds"
                    : "Unbroken · broke \(h.breaksCount)× today"
                fact("Deepest stretch", durationText(minutes: h.longestStretchMinutes), caption, color: .primary)
            } else if isToday {
                fact("Deepest stretch", "–", "Longest run without drifting", color: .secondaryText)
            }

            if h.scrollingMinutes >= 1 {
                let named = h.culprits.filter { !$0.name.hasSuffix(" browsing") }.prefix(2)
                let topText = named.map { "\($0.name) \(durationText(minutes: $0.minutes))" }.joined(separator: " · ")
                fact("Scrolling & news", durationText(minutes: h.scrollingMinutes),
                     topText.isEmpty ? "News, Facebook & feeds seen today" : topText,
                     color: h.scrollingMinutes >= 30 ? .attention : .primary)
            } else if isToday {
                fact("Scrolling & news", "0m", "No news or social feeds yet", color: .secondaryText)
            }

            if profileStore.isEnabled(.courses), let c = model.story?.courses.first {
                fact("Top course", c.code, studiedLine(c), color: .primary)
            }

            if model.story != nil {
                let hasAnyActivity = focusMinutes >= 1 || !model.lanes.tracked.isEmpty || !model.lanes.screen.isEmpty
                if !fixes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Log check").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
                        Button(action: startReview) {
                            HStack(spacing: 8) {
                                Text(fixes.count == 1 ? "1 to check" : "\(fixes.count) to check")
                                    .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                                    .foregroundStyle(Color.attention)
                                Text("Review").font(.system(size: 12, weight: .semibold))
                                    .padding(.horizontal, 10).frame(height: 26)
                                    .foregroundStyle(Color.attention)
                                    .background(Capsule().fill(Color.attention.opacity(0.15)))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plainHit)
                        .help("Step through them: Return takes the suggestion, Delete keeps your log, → skips")
                        Text("Log differs from calendar or screen")
                            .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: 210, alignment: .leading)
                } else if hasAnyActivity {
                    fact("Log check", "Clean", "Matches your calendar and screen", color: .good)
                } else if isToday {
                    fact("Tracking", settings.screenWatch ? "Automatic" : "Manual",
                         settings.screenWatch ? "Starts on its own as soon as you work" : "Click Start or Pomodoro in the menu bar",
                         color: settings.screenWatch ? .good : .secondaryText)
                }
            }
        }
    }

    private var goalLine: String {
        let goal = goalHours * 60
        var base: String
        if goal <= 0 {
            base = "Tracked on your timer"
        } else if focusMinutes >= goal {
            if Int(goalHours.rounded()) == DeepFocusGuidance.cognitiveCeilingHours {
                base = "4h goal met · ~4h cognitive limit"
            } else {
                base = "\(goalHours.formatted())h daily goal met"
            }
        } else {
            base = "\(durationText(minutes: goal - focusMinutes)) left of \(goalHours.formatted())h goal"
        }
        if focusMinutes >= 5, model.honesty.verifiedFocusMinutes >= 1 {
            let pct = min(100, Int(((model.honesty.verifiedFocusMinutes / max(1, focusMinutes)) * 100).rounded()))
            base += " · \(pct)% verified"
        }
        return base
    }

    private func studiedLine(_ c: DayStory.Course) -> String {
        var line = c.topics.first ?? "Seen on your screen"
        if let p = c.practiceShare, c.observations >= 5 { line += " · \(Int((p * 100).rounded()))% solving" }
        return line
    }

    private func fact(_ label: String, _ value: String, _ caption: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
            Text(value).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(color)
            Text(caption).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 185, alignment: .leading)
    }

    /// The last two weeks of focus, one bar a day: the way back to "last Wednesday".
    private var dayStrip: some View {
        let goal = goalHours * 60
        let ceiling = Double(DeepFocusGuidance.cognitiveCeilingHours * 60)
        let isStandardLimit = Int(goalHours.rounded()) == DeepFocusGuidance.cognitiveCeilingHours
        let top = max(goal, ceiling, strip.map(\.minutes).max() ?? 0, 60)
        let barHeight: CGFloat = 40
        return VStack(alignment: .leading, spacing: 6) {
            Text("Focus, last 14 days").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
                .help("The line on each bar is your \(goalHours.formatted())h goal\(isStandardLimit ? " (cognitive science puts the daily limit of deep learning focus around 4h)" : "; faint tick marks 4h") — green bars met it")
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(strip) { d in
                    let selected = calendar.isDate(d.date, inSameDayAs: day)
                    Button { selectDay(d.date) } label: {
                        VStack(spacing: 3) {
                            ZStack(alignment: .bottom) {
                                Capsule().fill(Color.primary.opacity(0.06)).frame(width: 10, height: 40)
                                Capsule().fill(goal > 0 && d.minutes >= goal ? Color.good : (d.minutes > 0 ? Color.primary.opacity(selected ? 0.75 : 0.4) : Color.primary.opacity(0.14)))
                                    .frame(width: 10, height: d.minutes > 0 ? max(4, barHeight * CGFloat(min(d.minutes / top, 1))) : 2)
                            }
                            .overlay(alignment: .bottom) {
                                ZStack(alignment: .bottom) {
                                    if !isStandardLimit && top >= ceiling {
                                        Rectangle().fill(Color.secondaryText.opacity(0.26)).frame(width: 14, height: 1)
                                            .offset(y: -barHeight * CGFloat(ceiling / top))
                                    }
                                    if goal > 0 {
                                        Rectangle().fill(Color.secondaryText.opacity(0.6)).frame(width: 16, height: 1)
                                            .offset(y: -barHeight * CGFloat(goal / top))
                                    }
                                }
                            }
                            Text(d.date.formatted(.dateTime.weekday(.narrow)))
                                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                            Text(d.date.formatted(.dateTime.day()))
                                .font(.system(size: 11)).monospacedDigit().foregroundStyle(Color.secondaryText)
                        }
                        .frame(width: 20).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(selected ? Color.primary.opacity(0.09) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plainHit)
                    .help("\(d.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())): \(durationText(minutes: d.minutes)) of focus")
                    .accessibilityLabel("\(d.date.formatted(.dateTime.weekday(.wide).month(.wide).day())), \(durationText(minutes: d.minutes)) of focus")
                }
            }
        }
    }

    // MARK: Why

    private func whyCard(_ why: DayWhy.Report) -> some View {
        let title = why.focusMinutes < 1 ? "Why no focus" : "Why only \(durationText(minutes: why.focusMinutes)) of focus"
        let subtitle = why.usualMinutes.map {
            "Against your median of \(durationText(minutes: $0)) over the \(why.comparedDays) tracked days before it"
        } ?? "Too few tracked days before it to compare, so this is where the time went"
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if why.reasons.isEmpty {
                Text("Nothing in your log stands out against your usual days.")
                    .font(.system(size: 13)).foregroundStyle(Color.secondaryText)
            }
            ForEach(why.reasons) { r in
                if r.ranges.isEmpty {
                    reasonRow(r)
                } else {
                    Button { show(r) } label: { reasonRow(r) }
                        .buttonStyle(.plainHit)
                        .help("Mark it on the calendar")
                        .accessibilityHint("Marks it on the calendar")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func reasonRow(_ r: DayWhy.Reason) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon(r)).font(.system(size: 12))
                .foregroundStyle(r.category.map(categoryColor) ?? Color.secondaryText)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title).font(.system(size: 13, weight: .semibold))
                if let d = r.detail {
                    Text(d).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !r.ranges.isEmpty {
                    Label(highlight?.id == r.id ? "Marked on the calendar" : "Show on the calendar",
                          systemImage: highlight?.id == r.id ? "checkmark" : "arrow.left")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.primary.opacity(0.75))
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func icon(_ r: DayWhy.Reason) -> String {
        switch r.kind {
        case .lateStart: return "sunrise"
        case .sleep: return "bed.double.fill"
        case .category: return r.category.map(categoryIcon) ?? "circle"
        case .untracked: return "questionmark.circle"
        case .fragmented: return "square.split.1x2"
        case .drift: return "eye"
        }
    }

    private func show(_ r: DayWhy.Reason) {
        guard let first = r.ranges.map(\.start).min() else { return }
        highlight = highlight?.id == r.id ? nil : r
        guard highlight != nil else { return }
        if first < visibleRange.start { showNight = true }
        DispatchQueue.main.async { scrollTo(rowID(for: first)) }
    }

    // MARK: Main column

    private var mainColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let fixByTyping {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Fix by typing", subtitle: "“9:12 to 9:40 was leisure”, or drag over any stretch of the calendar below")
                    fixByTyping
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Your day", subtitle: "Wide blocks are your timeline; the thin bar on the right is what Focus saw on screen. Click any block or drag a gap to edit.")
                if isToday && model.lanes.tracked.isEmpty && model.lanes.screen.isEmpty {
                    HStack(spacing: 12) {
                        Image(systemName: "menubar.rectangle")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ready — Focus is running quietly from your menu bar")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text("Just open your work, email, or browser and your day fills in automatically. When you step away and return, Focus asks one sentence to log off-Mac time; Sleep logs overnight.")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.accentColor.opacity(0.08)))
                }
                if let night { nightRow(night) }
                columnHeaders
                calendarGrid
            }
            .id("day-calendar")
        }
    }

    private var night: DayStory.Tracked? { layout.night }

    private func nightRow(_ s: DayStory.Tracked) -> some View {
        let end = min(s.end, limit)
        return Button { showNight.toggle() } label: {
            HStack(spacing: 10) {
                Circle().fill(categoryColor("Sleep")).frame(width: 8, height: 8)
                Text("Sleep").font(.system(size: 13, weight: .semibold))
                Text("\(clock(max(s.start, dayStart))) – \(clock(end)) · \(durationText(minutes: end.timeIntervalSince(max(s.start, dayStart)) / 60))")
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.secondaryText)
                Spacer()
                Text(showNight ? "Hide the night" : "Show the night")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.accentColor)
                Image(systemName: showNight ? "chevron.up" : "chevron.down")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.secondaryText)
            }
            .padding(.horizontal, 12).frame(minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plainHit)
    }

    private var columnHeaders: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: Self.gutter, height: 1)
            Text("Your log").frame(maxWidth: .infinity, alignment: .leading)
            Text("Screen").fixedSize().frame(width: Self.screenWidth + 40, alignment: .trailing)
            if !model.lanes.events.isEmpty {
                Text("Calendar").frame(width: Self.eventWidth, alignment: .leading).padding(.leading, 12)
            }
        }
        .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.secondaryText)
    }

    // MARK: Calendar geometry

    /// Built once per change of the day's data; never reads `layout`.
    private func makeLayout() -> CalendarLayout {
        func floorHour(_ d: Date) -> Date { calendar.dateInterval(of: .hour, for: d)?.start ?? d }
        func ceilHour(_ d: Date) -> Date { let f = floorHour(d); return f == d ? d : f.addingTimeInterval(3600) }
        let lanes = model.lanes
        let limit = self.limit
        let fixes = (model.story?.fixes ?? []).filter { !dismissed.contains($0.id) }
        let night = lanes.tracked.filter { $0.label == "Sleep" && $0.start <= dayStart.addingTimeInterval(60) }
            .max(by: { $0.end < $1.end })
            .flatMap { $0.end.timeIntervalSince(dayStart) >= 3 * 3600 ? $0 : nil }

        let clippedStarts = (lanes.tracked.map(\.start) + lanes.screen.map(\.start) + lanes.events.map(\.start))
            .map { max($0, dayStart) }.filter { $0 < dayEnd }
        let clippedEnds = (lanes.tracked.map(\.end) + lanes.screen.map(\.end) + lanes.events.map(\.end))
            .map { min($0, dayEnd) }.filter { $0 > dayStart }
        var start: Date
        if let night, !showNight {
            start = floorHour(min(night.end, limit))
        } else if showNight {
            start = dayStart
        } else {
            let fallbackStart = isToday
                ? max(dayStart, floorHour(Date().addingTimeInterval(-2 * 3600)))
                : dayStart.addingTimeInterval(8 * 3600)
            start = clippedStarts.min().map(floorHour) ?? fallbackStart
        }
        var end = isToday ? ceilHour(Date().addingTimeInterval(20 * 60)) : ceilHour(clippedEnds.max() ?? start)
        end = min(max(end, start.addingTimeInterval(3 * 3600)), dayEnd)
        start = min(start, end.addingTimeInterval(-3600))

        var layout = CalendarLayout(start: start, end: end, night: night, fixes: fixes)
        if let story = model.story {
            layout.moments = story.blocks.flatMap { $0.moments + $0.interruptions }.sorted { $0.start < $1.start }
        }

        let folded = showNight ? nil : night
        var ids: [String: Int] = [:]
        layout.blocks = lanes.tracked.filter { $0.end > start && $0.start < end && $0 != folded }
            .sorted { $0.start == $1.start ? $0.end > $1.end : $0.start < $1.start }
            .map { t in
                let a = max(t.start, start), b = min(t.end, end)
                let h = max(layout.y(b) - layout.y(a) - 2, 2)
                let budget = h >= 40 ? max(1, Int((h - 28) / 16)) : 0
                let notes = budget > 0
                    ? seen(t.start, t.end, title: t.label, in: layout.moments).prefix(6)
                        .map { DayStory.twelveHour($0.text) }.joined(separator: "\n")
                    : ""
                var id = "\(Int(t.start.timeIntervalSince1970))-\(t.label)-\(t.running)"
                ids[id, default: 0] += 1
                if let n = ids[id], n > 1 { id += "-\(n)" }
                return CalendarLayout.Block(
                    id: id, tracked: t, a: a, b: b,
                    flags: fixes.filter { !isUntracked($0) && $0.end > t.start && $0.start < t.end },
                    notes: notes, budget: budget)
            }
        CalendarLayout.arrange(&layout.blocks)

        let sorted = lanes.tracked.sorted { $0.start < $1.start }
        var merged: [(Date, Date)] = []
        for x in sorted {
            if let l = merged.last, x.start <= l.1 { merged[merged.count - 1].1 = max(l.1, x.end) } else { merged.append((x.start, x.end)) }
        }
        var gaps: [(Date, Date)] = []
        // The screen saw you before anything was logged: that start of the day is unlogged too.
        if let seen = lanes.screen.filter({ $0.category != nil && $0.end > dayStart }).map({ max($0.start, dayStart) }).min(),
           (merged.first?.0 ?? limit).timeIntervalSince(seen) >= 600 {
            gaps.append((seen, merged.first?.0 ?? limit))
        }
        for (a, b) in zip(merged, merged.dropFirst()) where b.0.timeIntervalSince(a.1) >= 300 { gaps.append((a.1, b.0)) }
        if isToday, let last = merged.last, !sorted.contains(where: \.running), limit.timeIntervalSince(last.1) >= 300 {
            gaps.append((last.1, limit))
        }
        layout.gaps = gaps.compactMap { g -> (Date, Date)? in
            let a = max(g.0, dayStart), b = min(g.1, dayEnd)
            return b > a ? (a, b) : nil
        }.enumerated().map { i, g in
            CalendarLayout.Gap(
                id: i, start: g.0, end: g.1,
                flagged: fixes.contains { isUntracked($0) && $0.start <= g.0.addingTimeInterval(60) && $0.end >= g.1.addingTimeInterval(-60) },
                seenAs: DayStory.dominantScreen(lanes.screen, from: g.0, to: g.1))
        }

        var paths: [String: (category: String, uncertain: Bool, path: Path)] = [:]
        for sp in lanes.screen {
            guard let c = sp.category else { continue }
            let a = max(sp.start, start), b = min(sp.end, end)
            guard b > a else { continue }
            let key = "\(c)|\(sp.uncertain)"
            var entry = paths[key] ?? (c, sp.uncertain, Path())
            entry.path.addRect(CGRect(x: 0, y: layout.y(a), width: Self.screenWidth, height: max(1, layout.y(b) - layout.y(a))))
            paths[key] = entry
        }
        layout.screen = paths.sorted { $0.key < $1.key }.map {
            CalendarLayout.ScreenShape(id: $0.key, category: $0.value.category, uncertain: $0.value.uncertain, path: $0.value.path)
        }

        var events: [CalendarLayout.Event] = []
        for e in lanes.events.filter({ $0.end > start && $0.start < end }).sorted(by: { $0.start < $1.start }) {
            if let i = events.firstIndex(where: { abs($0.start.timeIntervalSince(e.start)) < 60 && abs($0.end.timeIntervalSince(e.end)) < 60 }) {
                if !events[i].titles.contains(e.title) {
                    let titles = events[i].titles + [e.title]
                    // The exam is the news; the lecture it replaces goes second.
                    events[i] = CalendarLayout.Event(id: events[i].id, titles: titles.sorted { DayCalendarPage.isExam($0) && !DayCalendarPage.isExam($1) },
                                                     start: events[i].start, end: events[i].end)
                }
            } else {
                events.append(CalendarLayout.Event(id: events.count, titles: [e.title], start: e.start, end: e.end))
            }
        }
        for (i, c) in DayStory.columns(events.map { ($0.start, $0.end) }).enumerated() {
            events[i].column = c.column
            events[i].columns = c.columns
        }
        layout.events = events
        return layout
    }

    fileprivate static func isExam(_ title: String) -> Bool {
        let t = title.lowercased()
        return ["exam", "midterm", "final", "quiz", "test"].contains { t.contains($0) }
    }

    private var visibleRange: (start: Date, end: Date) { let l = layout; return (l.start, l.end) }

    private var hours: [Date] { layout.hours }

    private func rowID(for d: Date) -> String {
        let h = calendar.dateInterval(of: .hour, for: max(d, layout.start))?.start ?? d
        return "cal-\(Int(h.timeIntervalSince1970))"
    }

    private func y(_ d: Date) -> CGFloat { layout.y(d) }

    private func date(at y: CGFloat) -> Date {
        let l = layout
        let d = l.start.addingTimeInterval(Double(y / Self.hourHeight) * 3600)
        return min(max(d, l.start), min(l.end, limit))
    }

    /// Five-minute steps, pulled onto a nearby block edge or now.
    private func snap(_ d: Date) -> Date {
        let edges = model.lanes.tracked.flatMap { [$0.start, $0.end] } + (isToday ? [Date()] : [])
        if let e = edges.min(by: { abs($0.timeIntervalSince(d)) < abs($1.timeIntervalSince(d)) }),
           abs(e.timeIntervalSince(d)) <= 150 {
            return min(e, limit)
        }
        return min(Date(timeIntervalSince1970: (d.timeIntervalSince1970 / 300).rounded() * 300), limit)
    }

    /// Untracked stretches of 5 minutes or more between your first and last block (and up to now today).
    private var gaps: [CalendarLayout.Gap] { layout.gaps }

    private func isSelected(_ t: DayStory.Tracked) -> Bool {
        guard case .block(let s) = selection else { return false }
        return s.start == t.start && s.label == t.label && s.running == t.running
    }

    // MARK: Calendar

    private var calendarGrid: some View {
        let height = layout.height
        let events = model.lanes.events
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(hours, id: \.self) { h in
                    VStack(spacing: 0) {
                        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
                        Spacer(minLength: 0)
                    }
                    .frame(height: Self.hourHeight)
                    .id("cal-\(Int(h.timeIntervalSince1970))")
                }
            }
            .padding(.leading, Self.gutter)
            HStack(alignment: .top, spacing: 0) {
                hourLabels.frame(width: Self.gutter)
                GeometryReader { geo in
                    logColumn(width: geo.size.width)
                }
                .frame(height: height)
                screenStrip.frame(width: Self.screenWidth, height: height).padding(.leading, 8)
                if !events.isEmpty {
                    eventColumn.frame(width: Self.eventWidth, height: height).padding(.leading, 12)
                }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your day as a calendar")
    }

    private var hourLabels: some View {
        VStack(spacing: 0) {
            ForEach(hours, id: \.self) { h in
                Text(hourText(h))
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(Color.secondaryText)
                    .opacity(isToday && abs(y(h) - y(Date())) < 14 ? 0 : 1)
                    .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 8)
                    .offset(y: -7)
                    .frame(height: Self.hourHeight, alignment: .top)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isToday, Date() < visibleRange.end {
                Text("now").font(.system(size: 11, weight: .semibold)).padding(.trailing, 8)
                    .offset(y: y(Date()) - 7)
            }
        }
    }

    private func hourText(_ h: Date) -> String {
        let hour = calendar.component(.hour, from: h)
        if hour == 0 { return "12 AM" }
        if hour == 12 { return "Noon" }
        return hour < 12 ? "\(hour) AM" : "\(hour - 12) PM"
    }

    private func logColumn(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.primary.opacity(0.001)
            if let h = highlight {
                ForEach(Array(h.ranges.enumerated()), id: \.offset) { _, range in
                    let a = max(range.start, visibleRange.start), b = min(range.end, visibleRange.end)
                    if b > a {
                        Rectangle().fill(Color.accentColor.opacity(0.14))
                            .frame(width: width, height: y(b) - y(a)).offset(y: y(a))
                    }
                }
            }
            ForEach(gaps) { g in gapView(g, width: width) }
            ForEach(layout.blocks) { b in blockView(b, width: width) }
            ForEach(fixes.filter { !isUntracked($0) }) { f in fixMarker(f, width: width) }
            CalendarDragPreview(state: dragState, layout: layout, width: width)
            if isToday, Date() > visibleRange.start, Date() < visibleRange.end {
                Rectangle().fill(Color.primary.opacity(0.6)).frame(width: width + Self.screenWidth + 8, height: 1.5)
                    .offset(y: y(Date()))
                    .allowsHitTesting(false)
            }
        }
        .frame(width: width, alignment: .topLeading)
        .contentShape(Rectangle())
        .gesture(logGesture(width: width))
        .onChange(of: pressing) { _, down in if !down { dragState.value = nil } }
        .onContinuousHover { phase in
            if case .active(let p) = phase, dragState.value == nil, edgeHit(p, width: width) != nil {
                NSCursor.resizeUpDown.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .popover(isPresented: Binding(get: { selection != nil }, set: { if !$0 { closePopover() } }),
                 attachmentAnchor: .rect(.rect(anchorRect(width: width))), arrowEdge: .trailing) {
            popover.frame(width: 320).padding(16)
        }
    }

    private func anchorRect(width: CGFloat) -> CGRect {
        let r = visibleRange
        let range: (Date, Date)
        switch selection {
        case .block(let t):
            if let b = layout.blocks.first(where: { isSelected($0.tracked) }) { return layout.frame(b, width: width) }
            range = (t.start, t.end)
        case .range(let a, let b): range = (a, b)
        case .fix(let f): range = (f.start, f.end)
        case nil: range = (r.start, r.start)
        }
        let a = max(range.0, r.start), b = max(min(range.1, r.end), a)
        return CGRect(x: 0, y: y(a), width: width, height: max(y(b) - y(a), 4))
    }

    private func blockView(_ item: CalendarLayout.Block, width: CGFloat) -> some View {
        let t = item.tracked
        let f = layout.frame(item, width: width)
        let h = f.height
        let color = categoryColor(t.label)
        let selected = isSelected(t)
        let budget = item.budget
        let notes = item.notes
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.opacity(0.18))
            Rectangle().fill(color).frame(width: 3)
            if h >= 12 && h < 22 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(t.label).font(.system(size: 11, weight: .semibold))
                    Text(durationText(minutes: t.end.timeIntervalSince(t.start) / 60))
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(Color.secondaryText)
                    Spacer(minLength: 8)
                    flagBadge(item)
                }
                .lineLimit(1)
                .padding(.leading, 10).padding(.trailing, 8)
                .frame(maxHeight: .infinity, alignment: .leading)
            } else if h >= 22 {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(t.label).font(.system(size: 13, weight: .semibold))
                        Text("\(clock(t.start)) – \(t.running ? "now" : clock(t.end)) · \(durationText(minutes: t.end.timeIntervalSince(t.start) / 60))")
                            .font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.secondaryText)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        flagBadge(item)
                    }
                    if !notes.isEmpty {
                        Text(notes).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.8))
                            .lineLimit(budget)
                    }
                }
                .padding(.leading, 10).padding(.trailing, 8).padding(.top, 4)
                .frame(maxHeight: h, alignment: .topLeading)
                .clipped()
            }
        }
        .frame(width: f.width, height: h)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(color, lineWidth: selected ? 2 : 0)
        }
        .offset(x: f.minX, y: f.minY)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }

    private func gapView(_ g: CalendarLayout.Gap, width: CGFloat) -> some View {
        let r = visibleRange
        let a = max(g.start, r.start), b = min(g.end, r.end)
        let h = max(y(b) - y(a) - 2, 2)
        let flagged = g.flagged
        let seenAs = g.seenAs
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(flagged ? Color.attention : Color.primary.opacity(0.25),
                              style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            if h >= 16 {
                HStack(spacing: 6) {
                    Text("Nothing logged").font(.system(size: 12, weight: .semibold))
                    Text("\(clock(g.start)) – \(clock(g.end))\(seenAs.map { " · the screen showed \($0)" } ?? "") · click to fill")
                        .font(.system(size: 12)).foregroundStyle(Color.secondaryText).lineLimit(1)
                }
                .padding(.horizontal, 10).frame(maxHeight: min(h, 24))
            }
        }
        .frame(width: width - 4, height: h)
        .offset(y: y(a) + 1)
        .allowsHitTesting(false)
        .opacity(a < b ? 1 : 0)
    }

    /// What a block's flags say, on its title line where nothing else is.
    @ViewBuilder
    private func flagBadge(_ item: CalendarLayout.Block) -> some View {
        if let f = item.flags.first {
            Label(item.flags.count > 1 ? "\(item.flags.count) to check" : checkText(f), systemImage: "exclamationmark.circle.fill")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.attention)
                .lineLimit(1)
        } else if !item.overlaps.isEmpty {
            Label(overlapText(item.overlaps), systemImage: "exclamationmark.circle.fill")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.attention)
                .lineLimit(1)
                .help("These blocks overlap in your log, so that time counts twice. Click one to change or remove it.")
        }
    }

    private func overlapText(_ others: [DayStory.Tracked]) -> String {
        others.count == 1 ? "Overlaps \(others[0].label)" : "Overlaps \(others.count) blocks"
    }

    private func checkText(_ f: DayStory.Fix) -> String {
        switch f.kind {
        case .calendar(let event): return "Check: \(event) on your calendar"
        case .screenDiffers(let seen): return "Check: the screen showed \(seen) \(clock(f.start))–\(clock(f.end))"
        case .untracked: return "Check: nothing logged"
        }
    }

    /// A stretch to check: tinted across the log with a bar at its edge.
    private func fixMarker(_ f: DayStory.Fix, width: CGFloat) -> some View {
        let r = visibleRange
        let a = max(f.start, r.start), b = min(f.end, r.end)
        let h = max(y(b) - y(a), 6)
        return ZStack(alignment: .topTrailing) {
            Rectangle().fill(Color.attention.opacity(0.12))
            Rectangle().fill(Color.attention).frame(width: 3)
        }
        .frame(width: width - 4, height: h)
        .offset(y: y(a))
        .opacity(b > a ? 1 : 0)
        .allowsHitTesting(false)
    }

    private var screenStrip: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.primary.opacity(0.05))
            ForEach(layout.screen) { shape in
                shape.path.fill(categoryColor(shape.category).opacity(shape.uncertain ? 0.4 : 1))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .help("What your Mac's screen showed, labeled by category")
    }

    private var eventColumn: some View {
        let l = layout
        return ZStack(alignment: .topLeading) {
            ForEach(l.events) { e in
                let f = l.frame(e, width: Self.eventWidth)
                VStack(alignment: .leading, spacing: 1) {
                    let lines = max(1, Int((f.height - 26) / 15))
                    ForEach(Array(e.titles.enumerated()), id: \.offset) { i, title in
                        Text(title).font(.system(size: 12, weight: i == 0 ? .medium : .regular))
                            .foregroundStyle(i == 0 ? Color.primary : Color.secondaryText)
                            .lineLimit(i == 0 ? max(1, lines - (e.titles.count - 1)) : 1)
                    }
                    if f.height >= 40 {
                        Text("\(clock(e.start)) – \(clock(e.end))").font(.system(size: 11)).monospacedDigit()
                            .foregroundStyle(Color.secondaryText)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .frame(width: f.width, height: f.height, alignment: .topLeading)
                .clipped()
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.18)))
                .offset(x: f.minX, y: f.minY)
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Gestures

    private func logGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($pressing) { _, down, _ in down = true }
            .onChanged { v in
                if dragState.value == nil { dragState.value = startDrag(at: v.startLocation, width: width) }
                let current = snap(date(at: v.location.y))
                if dragState.value?.current != current { dragState.value?.current = current }
            }
            .onEnded { v in
                var d = dragState.value ?? startDrag(at: v.startLocation, width: width)
                dragState.value = nil
                d.current = snap(date(at: v.location.y))
                // A click, or a press that moved less than one 5-minute step, picks
                // what's under it whole (11/14: a click gave "5:55–5:55 · 0m").
                if case .range(let anchor) = d.mode, abs(d.current.timeIntervalSince(anchor)) < 60 {
                    return tap(at: v.startLocation, width: width)
                }
                guard abs(v.translation.height) >= 4 else { return tap(at: v.startLocation, width: width) }
                finish(d)
            }
    }

    private func startDrag(at p: CGPoint, width: CGFloat) -> CalendarDrag {
        let start = date(at: p.y)
        if let hit = edgeHit(p, width: width) {
            return CalendarDrag(mode: hit.top ? .top(hit.block) : .bottom(hit.block), current: start)
        }
        return CalendarDrag(mode: .range(anchor: snap(start)), current: snap(start))
    }

    /// The untracked stretch around `d`: from the end of the block before it
    /// (or midnight) to the start of the next (or now).
    private func emptyStretch(around d: Date) -> (Date, Date)? {
        let tracked = model.lanes.tracked
        guard d >= dayStart, d < limit, !tracked.contains(where: { $0.start <= d && d < $0.end }) else { return nil }
        let a = max(tracked.map(\.end).filter { $0 <= d }.max() ?? dayStart, dayStart)
        let b = min(tracked.map(\.start).filter { $0 > d }.min() ?? limit, limit)
        return b.timeIntervalSince(a) >= 60 ? (a, b) : nil
    }

    /// A saved block's top or bottom edge within 5 points; on a shared edge,
    /// above it moves the earlier block's end, below it the later block's start.
    private func edgeHit(_ p: CGPoint, width: CGFloat) -> (block: DayStory.Tracked, top: Bool)? {
        let l = layout
        var hits: [(block: DayStory.Tracked, top: Bool, edge: CGFloat)] = []
        for b in l.blocks where !b.tracked.running {
            let t = b.tracked
            let f = l.frame(b, width: width)
            guard b.columns == 1 || (f.minX...f.maxX).contains(p.x) else { continue }
            let top = l.y(b.a), bottom = l.y(b.b)
            guard bottom - top >= 10 else { continue }
            if t.start >= l.start, abs(p.y - top) <= 6 { hits.append((t, true, top)) }
            if t.end <= min(l.end, limit), abs(p.y - bottom) <= 6 { hits.append((t, false, bottom)) }
        }
        let inside = hits.filter { $0.top ? p.y >= $0.edge : p.y <= $0.edge }
        return (inside.isEmpty ? hits : inside).min { abs(p.y - $0.edge) < abs(p.y - $1.edge) }.map { ($0.block, $0.top) }
    }

    private func tap(at p: CGPoint, width: CGFloat) {
        let d = date(at: p.y)
        let l = layout
        let under = l.blocks.filter { $0.a <= d && d < $0.b }
        let hit = under.last { b in let f = l.frame(b, width: width); return f.minX <= p.x && p.x <= f.maxX } ?? under.last
        if let t = hit?.tracked {
            selection = isSelected(t) ? nil : .block(t)
        } else if let g = gaps.first(where: { $0.start <= d && d < $0.end }) {
            selection = .range(g.start, g.end)
        } else if let s = emptyStretch(around: d) {
            selection = .range(s.0, s.1)
        } else {
            selection = nil
        }
        review = []
    }

    private func finish(_ d: CalendarDrag) {
        switch d.mode {
        case .range(let anchor):
            let a = min(anchor, d.current), b = max(anchor, d.current)
            guard b.timeIntervalSince(a) >= 60 else { return }
            review = []
            selection = .range(a, b)
        case .top(let t):
            let s1 = min(d.current, t.end.addingTimeInterval(-300))
            if s1 < t.start {
                edit([.log(start: s1, end: t.start, label: t.label)], "\(t.label) now starts at \(clock(s1)).")
            } else if s1 > t.start {
                edit([.clear(start: t.start, end: s1)], "\(t.label) now starts at \(clock(s1)).")
            }
        case .bottom(let t):
            let e1 = min(max(d.current, t.start.addingTimeInterval(300)), limit)
            if e1 > t.end {
                edit([.log(start: t.end, end: e1, label: t.label)], "\(t.label) now ends at \(clock(e1)).")
            } else if e1 < t.end {
                edit([.clear(start: e1, end: t.end)], "\(t.label) now ends at \(clock(e1)).")
            }
        }
    }

    // MARK: Popovers

    @ViewBuilder
    private var popover: some View {
        switch selection {
        case .block(let t): blockPanel(t)
        case .range(let a, let b): rangePanel(a, b)
        case .fix(let f): fixPanel(f)
        case nil: EmptyView()
        }
    }

    private func blockPanel(_ t: DayStory.Tracked) -> some View {
        let color = categoryColor(t.label)
        let blockFixes = fixes.filter { !isUntracked($0) && $0.end > t.start && $0.start < t.end }
        let moments = seen(t.start, t.end, title: t.label)
        let overlaps = layout.blocks.first { isSelected($0.tracked) }?.overlaps ?? []
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Circle().fill(color).frame(width: 8, height: 8)
                    Text(t.label).font(.system(size: 15, weight: .semibold))
                    Spacer()
                    if t.running { Text("Running").font(.system(size: 11, weight: .semibold)).foregroundStyle(color) }
                }
                Text("\(clock(t.start)) – \(t.running ? "now" : clock(t.end)) · \(durationText(minutes: t.end.timeIntervalSince(t.start) / 60))")
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.secondaryText)
            }
            ForEach(presence.activityNotes.filter { $0.end > t.start && $0.start < t.end }) { note in
                VStack(alignment: .leading, spacing: 4) {
                    Text("Away · \(clock(note.start))–\(clock(note.end))")
                        .font(.caption).foregroundStyle(Color.secondaryText)
                    Text(verbatim: note.text).font(.callout).textSelection(.enabled)
                }
            }
            if !overlaps.isEmpty {
                Label("This overlaps " + overlaps.map { "\($0.label) \(clock($0.start))–\($0.running ? "now" : clock($0.end))" }
                        .joined(separator: " and ") + " in your log, so that time counts twice. Change the times or remove one.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(Color.primary)
                    .labelStyle(AttentionLabelStyle())
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.attention.opacity(0.1)))
            }
            ForEach(blockFixes) { f in
                VStack(alignment: .leading, spacing: 8) {
                    Label(message(f), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12)).foregroundStyle(Color.primary)
                        .labelStyle(AttentionLabelStyle())
                    HStack(spacing: 8) {
                        if let s = f.suggestion {
                            pill("Make it \(s)", prominent: true) { apply(f, s) }
                        }
                        pill("Keep \(t.label)", prominent: false) { keep(f) }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.attention.opacity(0.1)))
            }
            seenList(moments)
            VStack(alignment: .leading, spacing: 6) {
                Text(t.running ? "Switch what's running to" : "Change to").font(.system(size: 12, weight: .semibold))
                categoryChips(except: t.label) { label in
                    edit([.log(start: t.start, end: t.running ? Date() : t.end, label: label)],
                         "Logged \(clock(t.start))–\(t.running ? "now" : clock(t.end)) as \(label).")
                    selection = nil
                }
            }
            if !t.running {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Times").font(.system(size: 12, weight: .semibold))
                    HStack(spacing: 8) {
                        DatePicker("From", selection: $editStart, displayedComponents: .hourAndMinute).labelsHidden()
                        Text("to").font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                        DatePicker("To", selection: $editEnd, displayedComponents: .hourAndMinute).labelsHidden()
                        Spacer()
                        pill("Save", prominent: false) { saveTimes(t) }
                            .disabled(editStart == t.start && editEnd == t.end)
                    }
                }
                Button(role: .destructive) {
                    edit([.clear(start: t.start, end: t.end)], "Removed \(clock(t.start))–\(clock(t.end)) from your log.")
                    selection = nil
                } label: {
                    Text("Remove from log").font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plainHit).foregroundStyle(.red)
            }
        }
    }

    private func saveTimes(_ t: DayStory.Tracked) {
        let s1 = min(editStart, limit), e1 = min(editEnd, limit)
        guard e1.timeIntervalSince(s1) >= 60 else { return }
        var edits: [DayEdit] = []
        if s1 < t.start { edits.append(.log(start: s1, end: t.start, label: t.label)) }
        if s1 > t.start { edits.append(.clear(start: t.start, end: min(s1, t.end))) }
        if e1 > t.end { edits.append(.log(start: t.end, end: e1, label: t.label)) }
        if e1 < t.end { edits.append(.clear(start: max(e1, t.start), end: t.end)) }
        guard !edits.isEmpty else { return }
        edit(edits, "\(t.label) is now \(clock(s1))–\(clock(e1)).")
        selection = nil
    }

    private func rangePanel(_ a: Date, _ b: Date) -> some View {
        let logged = Array(Set(model.lanes.tracked.filter { $0.end > a && $0.start < b }.map(\.label))).sorted()
        let screen = DayStory.dominantScreen(model.lanes.screen, from: a, to: b)
        let suggestion = screen.flatMap { s in categories.contains(s) && !(logged == [s]) ? s : nil }
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(clock(a)) – \(clock(b))").font(.system(size: 15, weight: .semibold)).monospacedDigit()
                Text(durationText(minutes: b.timeIntervalSince(a) / 60)).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
            }
            VStack(alignment: .leading, spacing: 3) {
                row("Your log", logged.isEmpty ? "nothing" : logged.joined(separator: ", "))
                row("Screen", screen ?? "nothing clear")
            }
            seenList(seen(a, b, title: nil))
            VStack(alignment: .leading, spacing: 6) {
                Text("Log it as").font(.system(size: 12, weight: .semibold))
                if let suggestion {
                    pill("\(suggestion), as the screen showed", prominent: true) { logRange(a, b, suggestion) }
                        .keyboardShortcut(.defaultAction)
                }
                categoryChips(except: suggestion) { logRange(a, b, $0) }
            }
            HStack {
                if !logged.isEmpty {
                    Button("Clear this stretch") {
                        edit([.clear(start: a, end: b)], "Cleared \(clock(a))–\(clock(b)).")
                        selection = nil
                    }
                    .buttonStyle(.plainHit).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
                }
                Spacer()
                Button("Cancel") { selection = nil }.keyboardShortcut(.cancelAction)
                    .buttonStyle(.plainHit).font(.system(size: 12, weight: .medium))
            }
        }
    }

    private func logRange(_ a: Date, _ b: Date, _ label: String) {
        edit([.log(start: a, end: b, label: label)], "Logged \(clock(a))–\(clock(b)) as \(label).")
        selection = nil
    }

    private func fixPanel(_ f: DayStory.Fix) -> some View {
        let moments = seen(f.start, f.end, title: nil)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(reviewIndex + 1) of \(review.count)").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.secondaryText)
                Spacer()
                Button("Done") { closePopover() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(.plainHit).font(.system(size: 12, weight: .medium))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(clock(f.start)) – \(f.running ? "now" : clock(f.end))").font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                Text(durationText(minutes: f.minutes)).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
            }
            VStack(alignment: .leading, spacing: 3) {
                row("Your log", f.tracked ?? "nothing")
                switch f.kind {
                case .calendar(let event): row("Calendar", event)
                case .screenDiffers(let seen): row("Screen", seen)
                case .untracked(let seen): row("Screen", seen ?? DayStory.dominantScreen(model.lanes.screen, from: f.start, to: f.end) ?? "nothing clear")
                }
            }
            seenList(moments)
            HStack(spacing: 8) {
                if let s = f.suggestion {
                    pill("Make it \(s)", prominent: true) { apply(f, s); advance() }
                        .keyboardShortcut(.defaultAction)
                }
                Menu {
                    ForEach(categories, id: \.self) { c in Button(c) { apply(f, c); advance() } }
                } label: {
                    Text(f.suggestion == nil ? "Log as…" : "Other…").font(.system(size: 12, weight: .medium))
                }
                .menuStyle(.borderlessButton).fixedSize()
                pill(f.tracked.map { "Keep \($0)" } ?? "Leave it", prominent: false) { keep(f); advance() }
                    .keyboardShortcut(.delete, modifiers: [])
                Spacer(minLength: 0)
                Button { advance() } label: { Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).iconTarget() }
                    .buttonStyle(.plainHit).padding(-4).keyboardShortcut(.rightArrow, modifiers: [])
                    .help("Next").accessibilityLabel("Next")
            }
            Text(shortcutLine(f)).font(.system(size: 11)).foregroundStyle(Color.secondaryText)
        }
    }

    private func shortcutLine(_ f: DayStory.Fix) -> String {
        var parts: [String] = []
        if let s = f.suggestion { parts.append("↩ make it \(s)") }
        parts.append("⌫ \(f.tracked.map { "keep \($0)" } ?? "leave it")")
        parts.append("→ next")
        return parts.joined(separator: " · ")
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).font(.system(size: 12)).foregroundStyle(Color.secondaryText).frame(width: 64, alignment: .leading)
            Text(value).font(.system(size: 13, weight: .medium))
        }
    }

    @ViewBuilder
    private func seenList(_ moments: [DayStory.Moment]) -> some View {
        if !moments.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("What Focus saw").font(.system(size: 12, weight: .semibold))
                ForEach(Array(moments.prefix(4).enumerated()), id: \.offset) { _, m in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(clock(m.start)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Color.secondaryText)
                            .frame(width: 58, alignment: .leading)
                        Text(DayStory.twelveHour(m.text)).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if moments.count > 4 {
                    Text("and \(moments.count - 4) more").font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                }
            }
        }
    }

    private func categoryChips(except: String?, pick: @escaping (String) -> Void) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(categories.filter { $0 != except }, id: \.self) { c in
                Button { pick(c) } label: {
                    HStack(spacing: 5) {
                        Circle().fill(categoryColor(c)).frame(width: 7, height: 7)
                        Text(c).font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plainHit)
            }
        }
    }

    private func pill(_ title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(prominent ? Color(nsColor: .windowBackgroundColor) : .primary)
                .padding(.horizontal, 12).frame(height: 28)
                .background(Capsule().fill(prominent ? Color.primary : Color.primary.opacity(0.08)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plainHit)
    }

    // MARK: Review

    private func startReview() {
        review = fixes.sorted { $0.start < $1.start }
        reviewIndex = 0
        guard let first = review.first else { return }
        focusOn(first)
    }

    private func focusOn(_ f: DayStory.Fix) {
        if f.start < visibleRange.start { showNight = true }
        selection = .fix(f)
        DispatchQueue.main.async { scrollTo(rowID(for: f.start)) }
    }

    private func advance() {
        reviewIndex += 1
        if reviewIndex < review.count {
            focusOn(review[reviewIndex])
        } else {
            review = []
            selection = nil
        }
    }

    private func closePopover() {
        selection = nil
        review = []
    }

    private func apply(_ f: DayStory.Fix, _ label: String) {
        edit([.log(start: f.start, end: f.running ? Date() : f.end, label: label)],
             "Logged \(clock(f.start))–\(f.running ? "now" : clock(f.end)) as \(label).")
        if case .block = selection { selection = nil }
    }

    private func keep(_ f: DayStory.Fix) {
        dismissed.insert(f.id)
        UserDefaults.standard.set(Array(dismissed.suffix(400)), forKey: DayStoryPage.dismissedKey)
    }

    private func isUntracked(_ f: DayStory.Fix) -> Bool {
        if case .untracked = f.kind { return true }
        return false
    }

    private func message(_ f: DayStory.Fix) -> String {
        let range = "\(clock(f.start))–\(f.running ? "now" : clock(f.end))"
        switch f.kind {
        case .calendar(let event): return "\(event) was on your calendar \(range)."
        case .untracked(let seen): return seen.map { "Nothing logged \(range); the screen showed \($0)." } ?? "Nothing logged \(range)."
        case .screenDiffers(let seen): return "The screen showed \(seen) \(range)."
        }
    }

    // MARK: Side column

    private var side: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let why, why.light { whyCard(why) }
            if let story = model.story, let headline = story.headline {
                card {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Focus's summary").font(.system(size: 14, weight: .semibold))
                            Text(story.headlineAsOf.map { "Written at \(clock($0)) from your timer and screen" }
                                 ?? "From your timer and screen")
                                .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                        }
                        Spacer(minLength: 4)
                        if Coach.client != nil {
                            let busy = coachWorker.status[CoachDay.dayKey(day)] == .working
                            Button(busy ? "Updating…" : "Refresh") {
                                coachWorker.ensure(day, force: true, rewrite: true)
                            }
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .buttonStyle(.plainHit)
                            .disabled(busy)
                        }
                    }
                    Text(DayStory.twelveHour(headline)).font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            } else if Coach.client != nil, focusMinutes >= 5 || !model.lanes.screen.isEmpty {
                let busy = coachWorker.status[CoachDay.dayKey(day)] == .working
                card {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Daily synthesis").font(.system(size: 14, weight: .semibold))
                            Text(busy ? "Reading your blocks and screen activity…" : "Generate an honest summary of today from your screen & timer.")
                                .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Button(busy ? "Writing…" : "Summarize") {
                            coachWorker.ensure(day, force: true, rewrite: true)
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11).frame(height: 28)
                        .background(Capsule().fill(Color.accentColor))
                        .buttonStyle(.plainHit)
                        .disabled(busy)
                    }
                }
            }
            timeBars
            workDigestSideCard
            screenTruthSideCard
            if isToday {
                if !profileStore.isLegacyPersonalInstall {
                    adaptiveCategoriesSideCard
                } else {
                    legacyTeachSideCard
                }
            }
            if profileStore.isEnabled(.interviewPrep), let prep { prepSideCard(prep) }
            if let story = model.story {
                if profileStore.isEnabled(.courses) {
                    ForEach(Array(story.courses.prefix(2).enumerated()), id: \.element.id) { i, c in
                        courseCard(c, first: i == 0, questions: i == 0 && isToday ? story.questions : 0)
                    }
                }
                if !story.noticed.isEmpty {
                    card {
                        Text("Focus noticed").font(.system(size: 14, weight: .semibold))
                        ForEach(story.noticed.prefix(3), id: \.self) { n in
                            Text(n).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if profileStore.isLegacyPersonalInstall || Coach.client != nil {
                Button(action: openCoach) {
                    Label(isToday ? "Ask Focus about today" : "Ask Focus about this day", systemImage: "bubble.left.and.text.bubble.right")
                        .font(.system(size: 13, weight: .medium)).padding(.horizontal, 14).frame(height: 36)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plainHit)
                .help("Talk this day through with Focus")
            }
        }
    }

    @ViewBuilder
    private var workDigestSideCard: some View {
        let focusSet = Set(profileStore.profile.focusTagNames)
        let spans = ScreenWatcher.shared.spans(from: dayStart, to: limit)
            .filter { !$0.bundleID.hasPrefix("ios:") && !ScreenWatcher.isOwnBundle($0.bundleID) && $0.summary != "Private" }
            .map {
                WorkDigest.SpanInput(
                    start: max($0.start, dayStart),
                    end: min($0.end, limit),
                    app: $0.app,
                    bundle: $0.bundleID,
                    title: $0.title,
                    url: nil,
                    summary: $0.summary,
                    category: $0.category
                )
            }
        let items = WorkDigest.build(from: spans, focusCategories: focusSet, minMinutes: 2, limit: 6)
        if !items.isEmpty && !profileStore.isLegacyPersonalInstall {
            card {
                VStack(alignment: .leading, spacing: 2) {
                    Text("What you worked on").font(.system(size: 14, weight: .semibold))
                    Text("Pieced together automatically from your screen")
                        .font(.system(size: 11.5)).foregroundStyle(Color.secondaryText)
                }
                ForEach(items) { item in
                    HStack(alignment: .center, spacing: 8) {
                        Circle().fill(categoryColor(item.category)).frame(width: 6, height: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                            Text(item.subtitle)
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.secondaryText)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(durationText(minutes: item.minutes))
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(Color.secondaryText)
                        Menu {
                            if let rule = TrackingRuleSet.suggestRule(
                                app: item.app, bundle: item.bundle, title: item.sampleTitle,
                                url: item.sampleURL, action: .focus(category: item.category)
                            ) {
                                Button("Always count as Focus") {
                                    rulesStore.addUserRule(rule)
                                    AutopilotToast.shared.showNotice(
                                        title: "Saved Focus rule",
                                        detail: "\(rule.pattern) always counts as Focus.",
                                        accent: Color.good
                                    )
                                }
                            }
                            if let distRule = TrackingRuleSet.suggestRule(
                                app: item.app, bundle: item.bundle, title: item.sampleTitle,
                                url: item.sampleURL, action: .distraction(label: item.app)
                            ) {
                                Button("Mark as Distraction") {
                                    rulesStore.addUserRule(distRule)
                                    AutopilotToast.shared.showNotice(
                                        title: "Saved Distraction rule",
                                        detail: "\(distRule.pattern) now triggers drift alerts.",
                                        accent: Color.attention
                                    )
                                }
                            }
                            if let openCategoriesRules {
                                Divider()
                                Button("Manage categories & rules…") { openCategoriesRules(.categories) }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.secondaryText)
                                .frame(width: 20, height: 20)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }
                }
            }
        }
    }

    private var legacyTeachSideCard: some View {
        card {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tracking rules").font(.system(size: 14, weight: .semibold))
                    Text("Plain-English rules for your apps & sites (\(rulesStore.teachings.count) saved)")
                        .font(.system(size: 11.5)).foregroundStyle(Color.secondaryText)
                }
                Spacer(minLength: 4)
                if let openCategoriesRules {
                    Button("Manage…") { openCategoriesRules(.rules) }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .buttonStyle(.plainHit)
                }
            }
            TeachFocusBar(settings: settings, compact: true)
        }
    }

    private var adaptiveCategoriesSideCard: some View {
        let focusTags = profileStore.profile.focusTagNames
        let simple = profileStore.profile.isSimpleFocusMode
        let ruleCount = rulesStore.userRules.count + rulesStore.remoteRules.count
        let teachCount = rulesStore.teachings.count
        return card {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(simple ? "Focus & rules" : "Your categories & rules").font(.system(size: 14, weight: .semibold))
                    Text(simple
                         ? "Wrong label? Type a rule below · \(teachCount + ruleCount) taught"
                         : "Wrong category? Type a plain-English rule below, or edit your classes & categories.")
                        .font(.system(size: 11.5)).foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if let openCategoriesRules {
                    Button("Edit…") { openCategoriesRules(.categories) }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .buttonStyle(.plainHit)
                }
            }
            FlowLayout(spacing: 6) {
                ForEach(focusTags, id: \.self) { tag in
                    HStack(spacing: 5) {
                        Circle().fill(categoryColor(tag)).frame(width: 6, height: 6)
                        Text(tag).font(.system(size: 11.5, weight: .medium))
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(categoryColor(tag).opacity(0.11)))
                }
            }
            TeachFocusBar(settings: settings, compact: true)
            if !evolution.lastStatus.isEmpty && !simple {
                Text(evolution.lastStatus)
                    .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if let openReview {
                    Button {
                        openReview()
                    } label: {
                        Label("End-of-day review", systemImage: "moon.stars")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.primary)
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plainHit)
                }
                if let openCategoriesRules {
                    Button {
                        openCategoriesRules(.diagnostics)
                    } label: {
                        Label("Report issue", systemImage: "ladybug")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.secondaryText)
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(Capsule().fill(Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plainHit)
                }
            }
        }
    }

    @ViewBuilder
    private var screenTruthSideCard: some View {
        let h = model.honesty
        if h.verifiedFocusMinutes >= 1 || h.scrollingMinutes >= 1 || h.longestStretchMinutes >= 1 {
            card {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Screen honesty check").font(.system(size: 14, weight: .semibold))
                    Text("Real focus vs. news, Facebook & scrolling seen on screen")
                        .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                }
                if h.verifiedFocusMinutes >= 1 {
                    HStack {
                        Text("Verified focus").font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                        Spacer()
                        Text(durationText(minutes: h.verifiedFocusMinutes))
                            .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    }
                }
                if h.longestStretchMinutes >= 1 {
                    HStack {
                        Text("Longest unbroken stretch").font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                        Spacer()
                        Text(durationText(minutes: h.longestStretchMinutes))
                            .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    }
                }
                if h.scrollingMinutes >= 1 {
                    Divider().opacity(0.35)
                    HStack {
                        Text("Scrolling & distractions").font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                        Spacer()
                        Text(durationText(minutes: h.scrollingMinutes))
                            .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(h.scrollingMinutes >= 30 ? Color.attention : Color.primary)
                    }
                    ForEach(h.culprits) { c in
                        HStack {
                            Text(c.name).font(.system(size: 11.5)).foregroundStyle(Color.secondaryText)
                            Spacer()
                            Text(durationText(minutes: c.minutes))
                                .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Color.secondaryText)
                        }
                    }
                }
            }
        }
    }

    /// Legacy installs group by the seven groups (CATEGORIES.md); adaptive workspaces show each
    /// focus category directly so custom categories never collapse into another bucket's name.
    private var timeBars: some View {
        var rows: [(name: String, minutes: Double, color: Color, inside: String?)] = []
        if profileStore.isLegacyPersonalInstall {
            var totals: [CategoryGroup: [String: Double]] = [:]
            for t in model.lanes.tracked {
                let m = min(t.end, limit).timeIntervalSince(max(t.start, dayStart)) / 60
                if m > 0 { totals[CategoryGroup.of(t.label, isBreak: t.label == "Break"), default: [:]][t.label, default: 0] += m }
            }
            rows = CategoryGroup.allCases.compactMap { g in
                guard let parts = totals[g] else { return nil }
                let sorted = parts.sorted { $0.value > $1.value }
                let displayName = g.displayName
                let inside: String? = sorted.count == 1 ? (sorted[0].key == displayName ? nil : sorted[0].key)
                    : sorted.map { "\($0.key) \($0.value < 1 ? "<1m" : durationText(minutes: $0.value))" }.joined(separator: " · ")
                return (displayName, sorted.reduce(0) { $0 + $1.value }, g.color, inside)
            }
        } else {
            let lifeSet = Set(profileStore.profile.lifeTagNames + ["Break"])
            var focusTotals: [String: Double] = [:]
            var lifeTotals: [String: Double] = [:]
            for t in model.lanes.tracked {
                let m = min(t.end, limit).timeIntervalSince(max(t.start, dayStart)) / 60
                guard m > 0 else { continue }
                if lifeSet.contains(t.label) {
                    lifeTotals[t.label, default: 0] += m
                } else {
                    focusTotals[t.label, default: 0] += m
                }
            }
            for (cat, mins) in focusTotals.sorted(by: { $0.value > $1.value }) {
                rows.append((cat, mins, categoryColor(cat), nil))
            }
            for (cat, mins) in lifeTotals.sorted(by: { $0.value > $1.value }) {
                let color = cat == "Break" ? CategoryGroup.freeTime.color : categoryColor(cat)
                rows.append((cat, mins, color, nil))
            }
        }
        let unlogged = gaps.reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) / 60 }
        if unlogged >= 1 { rows.append(("Not logged", unlogged, Color.primary.opacity(0.2), nil)) }
        let top = rows.map(\.minutes).max() ?? 1
        return card {
            VStack(alignment: .leading, spacing: 2) {
                Text("Where your time went").font(.system(size: 14, weight: .semibold))
                Text(profileStore.isLegacyPersonalInstall ? "From your timer, by group" : "From your timer, by category").font(.system(size: 12)).foregroundStyle(Color.secondaryText)
            }
            if rows.isEmpty {
                Text(isToday ? "Nothing tracked yet today." : "Nothing tracked on this day.")
                    .font(.system(size: 13)).foregroundStyle(Color.secondaryText)
            }
            ForEach(rows, id: \.name) { row in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(row.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(row.minutes < 1 ? "<1m" : durationText(minutes: row.minutes)).font(.system(size: 12)).monospacedDigit()
                            .foregroundStyle(Color.secondaryText)
                    }
                    GeometryReader { geo in
                        Capsule().fill(row.color)
                            .frame(width: max(4, geo.size.width * CGFloat(row.minutes / top)), height: 6)
                    }
                    .frame(height: 6)
                    if let inside = row.inside {
                        Text(inside).font(.system(size: 11)).monospacedDigit().foregroundStyle(Color.secondaryText)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder
    private func prepSideCard(_ prep: PrepStore) -> some View {
        let dayReps = prep.reps.filter { calendar.isDate($0.date, inSameDayAs: day) }
        let byTrack = prep.trackMinutes(on: day)
        let minutes = byTrack.values.reduce(0, +)
        let floor = Double(prep.state.config.dailyMinMinutes)
        let target = Double(prep.state.config.dailyTargetMinutes)
        if isToday || !dayReps.isEmpty || minutes >= 1 {
            let trackMins: [(ProblemDomain, Double)] = ProblemDomain.allCases.compactMap { track in
                let m = byTrack[track, default: 0]
                return m >= 0.5 ? (track, m) : nil
            }
            let dueCount = isToday ? prep.focusedDueQueue.count : 0
            let inboxCount = isToday ? prep.state.pendingSync.count : 0
            let activeTarget = isToday ? prep.activeTargetList : nil
            card {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Interview prep").font(.system(size: 14, weight: .semibold))
                        Text(isToday
                             ? "\(PrepClock.minutesLabel(minutes)) of \(Int(floor))–\(Int(target))m daily goal"
                             : "\(dayReps.count) \(dayReps.count == 1 ? "rep" : "reps") · \(PrepClock.minutesLabel(minutes))")
                            .font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.secondaryText)
                    }
                    Spacer(minLength: 4)
                    if let openPrep {
                        Button("Open Hub", action: openPrep)
                            .buttonStyle(.plainHit)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                if isToday, target > 0 {
                    GeometryReader { geo in
                        let fillW = geo.size.width * CGFloat(min(1, minutes / target))
                        let floorX = geo.size.width * CGFloat(min(1, floor / target))
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule().fill(minutes >= floor ? Color.good : Color.accentColor)
                                .frame(width: minutes > 0 ? max(4, fillW) : 0)
                            if floor < target {
                                Rectangle().fill(Color.primary.opacity(0.35)).frame(width: 1.5, height: 10)
                                    .offset(x: floorX)
                            }
                        }
                    }
                    .frame(height: 6)
                }
                if let activeTarget {
                    let p = prep.targetProgress(for: activeTarget)
                    let shortName = activeTarget.company.split(separator: " ").first.map(String.init) ?? activeTarget.company
                    let dayBit = p.daysUntilInterview.map { $0 == 0 ? "today" : "\($0)d" } ?? ""
                    HStack(spacing: 6) {
                        Image(systemName: "scope")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(activeTarget.track.color)
                        Text("\(shortName)\(dayBit.isEmpty ? "" : " · \(dayBit)") · \(p.tier1BasesCold)/\(p.tier1Total) cold · \(p.tier1FollowUpsCoded)/\(p.tier1FollowUpsTotal) FU")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(Color.secondaryText)
                            .lineLimit(1)
                    }
                }
                if !trackMins.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(trackMins, id: \.0) { track, mins in
                            HStack(spacing: 5) {
                                Circle().fill(track.color).frame(width: 6, height: 6)
                                Text(track.rawValue).font(.system(size: 12, weight: .medium))
                                Text(PrepClock.minutesLabel(mins)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Color.secondaryText)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                        }
                    }
                }
                if isToday && (inboxCount > 0 || (activeTarget == nil && dueCount > 0)) {
                    HStack(spacing: 10) {
                        if activeTarget == nil && dueCount > 0 {
                            Label("\(dueCount) due redo\(dueCount == 1 ? "" : "s")", systemImage: "arrow.counterclockwise")
                                .foregroundStyle(Color.attention)
                        }
                        if inboxCount > 0 {
                            Label("\(inboxCount) to rate", systemImage: "tray.full")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .font(.system(size: 11, weight: .medium))
                }
            }
        }
    }

    private func courseCard(_ c: DayStory.Course, first: Bool, questions: Int) -> some View {
        card {
            if first {
                VStack(alignment: .leading, spacing: 2) {
                    Text("What you learned").font(.system(size: 14, weight: .semibold))
                    Text("Topics Focus saw you study, by course").font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                }
            }
            Text(c.code).font(.system(size: 13, weight: .semibold)).foregroundStyle(categoryColor(c.category))
            if !c.topics.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(c.topics.prefix(10), id: \.self) { t in
                        Text(t).font(.system(size: 12)).lineLimit(1)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                }
            }
            if !c.shaky.isEmpty {
                Text("Where you struggled").font(.system(size: 12, weight: .semibold)).padding(.top, 2)
                ForEach(c.shaky.prefix(3), id: \.self) { s in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(Color.secondaryText)
                        Text(s).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 12))
                }
            }
            if c.observations >= 5 { HowStudiedBar(course: c) }
            if questions > 0 {
                Text(questions == 1 ? "1 question waits for tomorrow morning." : "\(questions) questions wait for tomorrow morning.")
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    // MARK: Helpers

    /// What the coach saw centred inside [a, b), each line once, so a line
    /// that straddles two blocks shows under one of them.
    private func seen(_ a: Date, _ b: Date, title: String?, in moments: [DayStory.Moment]? = nil) -> [DayStory.Moment] {
        var out: [DayStory.Moment] = []
        var texts = Set<String>()
        for m in moments ?? layout.moments {
            let mid = m.start.addingTimeInterval(m.end.timeIntervalSince(m.start) / 2)
            guard mid >= a, mid < b else { continue }
            let text = m.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, !texts.contains(text) else { continue }
            if let title, DayStory.restates(text, title: title) { continue }
            texts.insert(text)
            out.append(m)
        }
        return out
    }

    private func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
}

/// An amber warning icon beside its text.
private struct AttentionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.foregroundStyle(Color.attention)
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The stretch or edge being dragged. It reads the drag state itself, so the
/// pointer moving redraws this and nothing else.
fileprivate struct CalendarDragPreview: View {
    let state: CalendarDragState
    let layout: CalendarLayout
    let width: CGFloat

    var body: some View {
        if let d = state.value { preview(d) }
    }

    @ViewBuilder
    private func preview(_ d: CalendarDrag) -> some View {
        switch d.mode {
        case .range(let anchor) where abs(d.current.timeIntervalSince(anchor)) >= 60:
            let a = min(anchor, d.current), b = max(anchor, d.current)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor.opacity(0.22))
                RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5)
                Text("\(clock(a)) – \(clock(b)) · \(durationText(minutes: b.timeIntervalSince(a) / 60))")
                    .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color(nsColor: .windowBackgroundColor)))
                    .padding(6)
            }
            .frame(width: width - 4, height: max(layout.y(b) - layout.y(a), 2))
            .offset(y: layout.y(a))
            .allowsHitTesting(false)
        case .top(let t), .bottom(let t):
            let isTop = d.mode == .top(t)
            let a = isTop ? min(d.current, t.end.addingTimeInterval(-300)) : t.start
            let b = isTop ? t.end : max(d.current, t.start.addingTimeInterval(300))
            let column = layout.blocks.first { $0.tracked == t }.map { layout.frame($0, width: width) }
            ZStack(alignment: isTop ? .topLeading : .bottomLeading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(categoryColor(t.label), style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                Text(clock(isTop ? a : b)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color(nsColor: .windowBackgroundColor)))
                    .padding(6)
            }
            .frame(width: column?.width ?? width - 4,
                   height: max(layout.y(min(b, layout.end)) - layout.y(max(a, layout.start)), 2))
            .offset(x: column?.minX ?? 0, y: layout.y(max(a, layout.start)))
            .allowsHitTesting(false)
        case .range:
            // Pressed but not dragged yet: a click picks what's under it on release.
            EmptyView()
        }
    }

    private func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
}
