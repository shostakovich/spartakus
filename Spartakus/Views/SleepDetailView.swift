import Charts
import SwiftUI
import SpartakusCore

/// Need, debt, regularity and lowest heart rate of the night that ended on the selected day.
struct SleepDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var explanationOpen = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let dashboard = model.dashboard, let sleep = dashboard.sleep {
                    header(dashboard, sleep)
                    tiles(sleep)
                    if let plan = sleep.bedtime { BedtimeCard(plan: plan, isToday: dashboard.day == model.today, detailed: true) }
                    if let slept = sleep.totalSleptHours { needCard(sleep.need, slept: slept) }
                    debtCard(sleep)
                    if let regularity = sleep.regularity { regularityCard(regularity) }
                    if let nadir = sleep.nadir { nadirCard(nadir, sleep: sleep, dashboard: dashboard) }
                    if let score = dashboard.recovery.score { recoveryLink(score, dashboard: dashboard, sleep: sleep) }
                } else if model.dashboard != nil {
                    ContentUnavailableView("Keine Nacht", systemImage: "moon.zzz", description: Text("Für diesen Tag gibt es noch keinen Schlaf."))
                } else {
                    ProgressView().padding(.top, 60)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(alignment: .top) {
            RadialGradient(colors: [Color(light: 0xE6DEFF, dark: 0x1E1638), .clear], center: .top, startRadius: 0, endRadius: 460)
                .frame(height: 420).ignoresSafeArea().allowsHitTesting(false)
        }
        .onPage()
        .navigationTitle("Schlaf")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("So wird gerechnet", systemImage: "info") { explanationOpen = true }
            }
        }
        .sheet(isPresented: $explanationOpen) { SleepExplanationView() }
    }

    // MARK: Header

    private func header(_ dashboard: Dashboard, _ sleep: SleepSummary) -> some View {
        VStack(spacing: 6) {
            Text("Nacht auf \(Format.mediumDate(dashboard.day))").font(.subheadline).foregroundStyle(.secondary)
            MetricRing(progress: (sleep.performance ?? 0) / 100, color: .sleep, track: Color.sleep.opacity(0.16),
                       size: 196, lineWidth: 18) {
                VStack(spacing: 2) {
                    Text(sleep.totalSleptHours.map { Format.hm($0) } ?? "–")
                        .font(.system(size: 50, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("von \(Format.hm(sleep.need.totalHours)) h Bedarf").font(.subheadline).foregroundStyle(.secondary)
                    if sleep.napHours > 0 {
                        Text("inkl. \(Format.hoursOrMinutes(sleep.napHours)) Nickerchen").font(.caption).foregroundStyle(.secondary)
                    }
                    if let performance = sleep.performance {
                        Text("\(Int(performance.rounded())) %")
                            .font(.system(.footnote, design: .rounded).weight(.bold))
                            .foregroundStyle(Color(light: 0xFFFFFF, dark: 0x1A1230))
                            .padding(.horizontal, 10).padding(.vertical, 3)
                            .background(Color.sleepText, in: Capsule())
                            .padding(.top, 6)
                    }
                }
                // Inside a ring of fixed size the text cannot grow with the text size.
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            }
            .padding(.top, 6)
        }
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
    }

    private func tiles(_ sleep: SleepSummary) -> some View {
        HStack(spacing: 8) {
            tile("Im Bett", sleep.timeInBedHours.map { Format.hm($0) } ?? "–")
            tile("Effizienz", sleep.efficiency.map { "\(Int(($0 * 100).rounded())) %" } ?? "–")
            tile("Schuld", Format.hm(sleep.debtHours), color: sleep.debtHours >= 5.0 / 60 ? .harmText : .primary)
            tile("Tiefpunkt", sleep.nadir.map { Format.clock($0.time) } ?? "–")
        }
    }

    private func tile(_ label: String, _ value: String, color: Color = .primary) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(.body, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.cardFill, in: RoundedRectangle(cornerRadius: Corner.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: Need

    /// Why last night needed what it did. The ring above already sets the sleep against the need, and the bedtime
    /// card draws tonight's need as a band, so this card is the breakdown only.
    private func needCard(_ need: SleepNeed, slept: Double) -> some View {
        Panel {
            HStack(alignment: .firstTextBaseline) {
                Text("Bedarf letzte Nacht").font(.headline)
                Spacer()
                Text("\(Format.hm(need.totalHours)) h").font(.subheadline.weight(.semibold)).fontDesign(.rounded).foregroundStyle(.secondary)
            }
            Text(Narrative.sleepVersusNeed(slept: slept, need: need.totalHours)).font(.subheadline).foregroundStyle(.secondary)
            VStack(spacing: 8) {
                needRow(.sleep, "Basis", "aus Einstellungen", Format.hm(need.baseHours))
                needRow(.exertion, "Beanspruchung", need.previousDayExertion.map { "\(Format.exertion($0)) am \(Format.weekday(need.night.adding(days: -1)))" } ?? "keine bekannt",
                        Format.signedHM(need.exertionHours))
                needRow(.harm, "Schuld", need.paybackHours < need.debtBeforeHours * 0.2 - 1e-6
                            ? "höchstens \(Format.hm(need.paybackHours)) je Nacht"
                            : "⅕ von \(Format.hm(need.debtBeforeHours)) Schuld",
                        Format.signedHM(need.paybackHours))
            }
        }
    }

    private func needRow(_ color: Color, _ title: String, _ detail: String, _ value: String) -> some View {
        let valueText = Text(value).fontWeight(.semibold).fontDesign(.rounded).monospacedDigit()
        return Group {
            if typeSize.isAccessibilitySize {
                // The reason goes under the row instead of shrinking beside it.
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
                        Text(title)
                        Spacer()
                        valueText
                    }
                    Text(detail).foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
                    Text(title)
                    Spacer()
                    Text(detail).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    valueText.frame(width: 52, alignment: .trailing)
                }
            }
        }
        .font(.subheadline)
    }

    // MARK: Debt

    private func debtCard(_ sleep: SleepSummary) -> some View {
        Panel(spacing: 10) {
            PanelHeader(title: "Schlafschuld", detail: "14 Nächte")
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Format.hm(sleep.debtHours)) h")
                    .heroNumber(34)
                    .foregroundStyle(sleep.debtHours >= 5.0 / 60 ? Color.harmText : Color.primary)
                Text(Narrative.debtPlan(sleep)).font(.subheadline).foregroundStyle(.secondary)
            }
            DebtChart(debt: sleep.debt, height: 170)
            FlowLayout(spacing: 14, lineSpacing: 4) {
                LegendDot(color: .harm, text: "zu kurz", square: true)
                LegendDot(color: .sleep, text: "länger als nötig", square: true)
                HStack(spacing: 6) { Capsule().fill(Color.primary).frame(width: 14, height: 2); Text("Schuld gesamt") }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Regularity

    private func regularityCard(_ regularity: SleepRegularity) -> some View {
        Panel {
            PanelHeader(title: "Regelmäßigkeit", detail: "14 Nächte")
            Text(Narrative.regularity(regularity)).font(.subheadline).foregroundStyle(.secondary)
            let tiles = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            tiles {
                timeTile("Eingeschlafen", regularity.start, delta: regularity.startDeltaMinutes)
                timeTile("Aufgewacht", regularity.end, delta: regularity.endDeltaMinutes, laterIsWorse: false)
            }
            RegularityChart(regularity: regularity)
            FlowLayout(spacing: 14, lineSpacing: 4) {
                HStack(spacing: 6) {
                    Rectangle().stroke(style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])).frame(width: 14, height: 0.5)
                    Text("übliche Zeiten")
                }
                LegendDot(color: .sleepText, text: "letzte Nacht", square: true)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func timeTile(_ label: String, _ date: Date, delta: Double, laterIsWorse: Bool = true) -> some View {
        let text = Narrative.delta(delta)
        let notable = text != "wie üblich"
        return VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(Format.clock(date)).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit()
            Text(text).font(.footnote.weight(.semibold))
                .foregroundStyle(notable && (delta > 0) == laterIsWorse ? Color.harmText : (notable ? Color.helpText : .secondary))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: Lowest heart rate

    private func nadirCard(_ nadir: NightNadir, sleep: SleepSummary, dashboard: Dashboard) -> some View {
        Panel {
            PanelHeader(title: "Tiefpunkt-Timing", detail: "Puls in der Nacht")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(Int(nadir.bpm.rounded())) bpm").heroNumber(34)
                Text("\(nadir.isLate ? "erst " : "")um \(Format.clock(nadir.time))").font(.subheadline).foregroundStyle(.secondary)
                Text(nadir.isLate ? "spät" : "früh")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(nadir.isLate ? Color.harmText : Color.helpText)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background((nadir.isLate ? Color.harm : Color.help).opacity(0.16), in: Capsule())
            }
            Text(Narrative.nadir(nadir)).font(.subheadline).foregroundStyle(.secondary)
            if let night = dashboard.night?.recovery {
                NightHeartRateChart(points: sleep.heartRate, nadir: nadir, start: night.sleepStart, end: night.sleepEnd)
            }
            tagHint(day: dashboard.day.adding(days: -1))
        }
    }

    @ViewBuilder
    private func tagHint(day: LocalDate) -> some View {
        if let insights = model.journalInsights {
            let tags = insights.tags(on: day, journal: model.journal)
            if !tags.isEmpty {
                let later = tags.compactMap { insights.impact($0, .nadirTime) }
                    .filter { $0.status == .clear && ($0.difference ?? 0) > 0 }
                    .max { ($0.difference ?? 0) < ($1.difference ?? 0) }
                NavigationLink(value: TagRoute(tag: later?.tag ?? tags[0])) {
                    HStack(spacing: 10) {
                        Image(systemName: "book.pages").foregroundStyle(.secondary)
                        Group {
                            Text("Gestern: ") + Text(Narrative.names(tags, journal: model.journal)).bold().foregroundStyle(Color.primary)
                                + Text(later.map { ". Nach \(Narrative.tagName($0.tag, journal: model.journal)) liegt dein Tiefpunkt im Schnitt \(Format.hm(($0.difference ?? 0) / 60)) h später." } ?? ".")
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(12)
                    .background(Color.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func recoveryLink(_ score: RecoveryScore, dashboard: Dashboard, sleep: SleepSummary) -> some View {
        let sleepParts = score.contributors.filter { $0.contributor.group == .sleep }
        let points = Int(sleepParts.map(\.deduction).reduce(0, +).rounded())
        let share = sleepParts.map(\.weight).reduce(0, +)
        let title = points >= 1 ? "Schlaf kostet \(points) Tagesform\u{2011}Punkte" : "Schlaf kostet die Tagesform nichts"
        return NavigationLink(value: RecoveryRoute(day: dashboard.day)) {
            HStack(spacing: 12) {
                // The dot says what sleep does to the score: it pulls it down, or it does not.
                Circle().fill(points >= 1 ? Color.harm : Color.recovery(.green)).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.headline)
                    Text("\(sleep.totalSleptHours.map { Format.hm($0) } ?? "–") statt \(Format.hm(sleep.need.totalHours)) h Bedarf · zählt \(Int((share * 100).rounded())) %")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(Color.cardFill, in: RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: Charts

/// The nights that get a label: all, or every third at accessibility sizes counted back from the last, so the
/// last night always has one. Every night keeps its axis value, so a centred label sits under its own bar.
func labelledNights(_ nights: [Date], accessibility: Bool) -> Set<Date> {
    let step = accessibility ? 3 : 1
    return Set(nights.enumerated().filter { (nights.count - 1 - $0.offset) % step == 0 }.map(\.element))
}

/// Deficit per night as bars (down = too short) and the running debt as a line.
struct DebtChart: View {
    let debt: [SleepDebtNight]
    var height: CGFloat = 150
    var showsAxes = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let maxMinutes = max(120, (debt.map { $0.debtHours * 60 } + debt.compactMap { $0.deficitHours.map { $0 * 60 } }).max() ?? 0)
        let minMinutes = min(0, debt.compactMap { $0.deficitHours.map { $0 * 60 } }.min() ?? 0)
        Chart {
            RuleMark(y: .value("Null", 0)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1))
            ForEach(debt, id: \.night) { night in
                if let deficit = night.deficitHours {
                    BarMark(x: .value("Nacht", night.night.date, unit: .day), y: .value("Minuten", -deficit * 60), width: .fixed(12))
                        .foregroundStyle(deficit >= 0 ? Color.harm.opacity(night.night == debt.last?.night ? 1 : 0.55) : Color.sleep.opacity(0.75))
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }
            }
            ForEach(debt, id: \.night) { night in
                LineMark(x: .value("Nacht", night.night.date, unit: .day), y: .value("Schuld", -night.debtHours * 60))
                    .foregroundStyle(Color.primary)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
            if let last = debt.last {
                PointMark(x: .value("Nacht", last.night.date, unit: .day), y: .value("Schuld", -last.debtHours * 60))
                    .foregroundStyle(Color.primary)
                    .symbolSize(50)
                    .annotation(position: .leading, spacing: 6) {
                        Text(Format.hm(last.debtHours)).font(.caption.bold())
                    }
            }
        }
        // Plotted negated: more debt is further down.
        .chartYScale(domain: -maxMinutes ... -minMinutes)
        .chartYAxis {
            if showsAxes {
                AxisMarks(position: .leading, values: hourMarks(down: maxMinutes)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    AxisValueLabel { Text(value.as(Int.self).map { $0 == 0 ? "0" : "\(-$0 / 60) h" } ?? "") }
                }
            }
        }
        .chartXAxis {
            if showsAxes {
                let nights = debt.map(\.night.date)
                let labelled = labelledNights(nights, accessibility: typeSize.isAccessibilitySize)
                AxisMarks(values: nights) { value in
                    AxisValueLabel(centered: true) {
                        if let date = value.as(Date.self), labelled.contains(date) {
                            let day = LocalDate(date, in: .current)
                            Text(Format.weekday(day, abbreviated: true)).fontWeight(day == debt.last?.night ? .bold : .regular)
                        }
                    }
                }
            } else {
                AxisMarks { _ in }
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Schlafschuld der letzten \(debt.count) Nächte, zuletzt \(Format.hm(debt.last?.debtHours ?? 0)) Stunden")
    }

    /// Whole hours down to the deepest bar or point, every second hour once it gets long; plotted negated.
    private func hourMarks(down minutes: Double) -> [Int] {
        let hours = Int((minutes / 60).rounded(.down))
        let step = hours > 4 ? 2 : 1
        return stride(from: 0, through: hours, by: step).map { -$0 * 60 }
    }
}


/// Sleep windows of the last 14 nights against the usual times.
struct RegularityChart: View {
    let regularity: SleepRegularity
    var height: CGFloat = 176
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let lower = ((regularity.history.map(\.start).min() ?? 600) / 60).rounded(.down) * 60
        let upper = ((regularity.history.map(\.end).max() ?? 1200) / 60).rounded(.up) * 60
        Chart {
            ForEach(regularity.history, id: \.night) { times in
                BarMark(x: .value("Nacht", times.night.date, unit: .day), yStart: .value("Eingeschlafen", -times.start),
                        yEnd: .value("Aufgewacht", -times.end), width: .fixed(12))
                    .foregroundStyle(times.night == regularity.night ? Color.sleepText : Color.sleep.opacity(0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            RuleMark(y: .value("Üblich eingeschlafen", -regularity.medianStartMinutes))
                .foregroundStyle(Color.primary.opacity(0.55)).lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
            RuleMark(y: .value("Üblich aufgewacht", -regularity.medianEndMinutes))
                .foregroundStyle(Color.primary.opacity(0.55)).lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
        }
        // Plotted negated: the evening is at the top.
        .chartYScale(domain: -upper ... -lower)
        .chartYAxis {
            AxisMarks(position: .leading, values: Array(stride(from: lower, through: upper, by: 120)).map { -$0 }) { value in
                AxisGridLine()
                AxisValueLabel { Text(value.as(Double.self).map { String(Format.clock(minutes: -$0).prefix(2)) } ?? "") }
            }
        }
        .chartXAxis {
            let nights = regularity.history.map(\.night.date)
            let labelled = labelledNights(nights, accessibility: typeSize.isAccessibilitySize)
            AxisMarks(values: nights) { value in
                AxisValueLabel(centered: true) {
                    if let date = value.as(Date.self), labelled.contains(date) {
                        let day = LocalDate(date, in: .current)
                        Text(Format.weekday(day, abbreviated: true)).fontWeight(day == regularity.night ? .bold : .regular)
                    }
                }
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Einschlaf- und Aufwachzeiten der letzten \(regularity.history.count) Nächte")
    }
}

/// Heart rate through the night with the first half shaded and the lowest point marked.
struct NightHeartRateChart: View {
    let points: [HeartRatePoint]
    let nadir: NightNadir
    let start: Date
    let end: Date

    var body: some View {
        let low = ((points.map(\.bpm).min() ?? 44) - 2).rounded(.down)
        let high = ((points.map(\.bpm).max() ?? 66) + 2).rounded(.up)
        let middle = start.addingTimeInterval(end.timeIntervalSince(start) / 2)
        // The marker says what the chip beside it says: late is worse, early is how it should be.
        let marker = nadir.isLate ? Color.harmText : Color.helpText
        Chart {
            RectangleMark(xStart: .value("Beginn", start), xEnd: .value("Mitte", middle), yStart: .value("unten", low), yEnd: .value("oben", high))
                .foregroundStyle(Color.fill.opacity(0.7))
                .annotation(position: .overlay, alignment: .topLeading) {
                    Text("1. Nachthälfte").font(.caption2).foregroundStyle(.secondary).padding(6)
                }
            ForEach(points, id: \.time) { point in
                AreaMark(x: .value("Zeit", point.time), yStart: .value("unten", low), yEnd: .value("Puls", point.bpm))
                    .foregroundStyle(LinearGradient(colors: [Color.sleep.opacity(0.38), Color.sleep.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
            }
            ForEach(points, id: \.time) { point in
                LineMark(x: .value("Zeit", point.time), y: .value("Puls", point.bpm))
                    .foregroundStyle(Color.reading.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            RuleMark(x: .value("Tiefpunkt", nadir.time))
                .foregroundStyle(marker).lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
            PointMark(x: .value("Tiefpunkt", nadir.time), y: .value("Puls", nadir.bpm))
                .symbol { Circle().strokeBorder(marker, lineWidth: 2.5).background(Circle().fill(Color.cardFill)).frame(width: 10, height: 10) }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: low...high)
        .chartYAxis {
            AxisMarks(position: .leading, values: [low, high]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                AxisValueLabel { Text(value.as(Double.self).map { "\(Int($0))" } ?? "") }
            }
        }
        .chartXAxis {
            AxisMarks(values: [start, nadir.time, end]) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(Format.clock(date)).foregroundStyle(date == nadir.time ? marker : .secondary)
                            .fontWeight(date == nadir.time ? .semibold : .regular)
                    }
                }
            }
        }
        .frame(height: 132)
        .accessibilityElement()
        .accessibilityLabel("Puls im Verlauf der Nacht, Tiefpunkt \(Int(nadir.bpm.rounded())) bpm um \(Format.clock(nadir.time))")
    }
}

/// Mac Heute: the night in one card, with a link to the full page.
struct SleepSummaryCard: View {
    let dashboard: Dashboard
    let sleep: SleepSummary

    var body: some View {
        Panel {
            HStack(alignment: .firstTextBaseline) {
                Text("Schlaf letzte Nacht").font(.headline)
                Spacer()
                NavigationLink("Details ›", value: SleepRoute(day: dashboard.day)).font(.subheadline)
            }
            HStack(spacing: 8) {
                value("Geschlafen", sleep.totalSleptHours.map { Format.hm($0) } ?? "–")
                value("Bedarf", Format.hm(sleep.need.totalHours))
                value("Schuld", Format.hm(sleep.debtHours), color: sleep.debtHours >= 5.0 / 60 ? .harmText : .primary)
                value("Tiefpunkt", sleep.nadir.map { Format.clock($0.time) } ?? "–")
            }
            DebtChart(debt: sleep.debt, height: 70, showsAxes: false)
            HStack {
                Text("Schlafschuld, 14 Nächte · Linie: gesamt")
                Spacer()
                Text("heute \(Format.hm(sleep.debtHours))")
            }
            .font(.caption).foregroundStyle(.secondary)
            if let regularity = sleep.regularity {
                HStack(spacing: 10) {
                    time("Eingeschlafen", regularity.start, delta: regularity.startDeltaMinutes)
                    time("Aufgewacht", regularity.end, delta: regularity.endDeltaMinutes, laterIsWorse: false)
                }
            }
        }
    }

    private func value(_ label: String, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(.title3, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The same words and colours as the regularity card on the phone: later to bed is worse, waking later is not.
    private func time(_ label: String, _ date: Date, delta: Double, laterIsWorse: Bool = true) -> some View {
        let text = Narrative.delta(delta)
        let notable = text != "wie üblich"
        return VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Format.clock(date)).font(.subheadline.weight(.semibold)).monospacedDigit()
                Text(text).font(.footnote.weight(.semibold))
                    .foregroundStyle(notable && (delta > 0) == laterIsWorse ? Color.harmText : (notable ? Color.helpText : .secondary))
            }
            .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct SleepExplanationView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Bedarf") {
                    Text("Basis aus den Einstellungen, plus 0,18 min je Beanspruchungspunkt des Vortags, plus ein Fünftel der Schlafschuld vor der Nacht, höchstens 45 min.")
                }
                Section("Schlafschuld") {
                    Text("Laufende Summe über 14 Nächte aus Bedarf (ohne Rückzahlung) minus Schlaf, nie unter null. Länger schlafen baut sie ab.")
                }
                Section("Bettzeit") {
                    Text("Gelernte Weckzeit (Median der letzten 14 Nächte, getrennt nach Werktag und Wochenende) minus Bedarf minus die übliche Zeit wach im Bett. Höchstens 30 min früher oder später als deine übliche Bettzeit: regelmäßige Zeiten sind wichtiger als eine lange Nacht.")
                }
                Section("Tiefpunkt") {
                    Text("Niedrigster Puls im gleitenden 10-Minuten-Mittel während des Schlafs. Liegt er in der zweiten Nachthälfte, gilt er als spät.")
                }
                Section("Tagesform") {
                    Text("Der Schlaf-Anteil der Tagesform vergleicht mit dem Bedarf genau dieser Nacht, deshalb können sich frühere Werte nachträglich ändern.")
                }
            }
            .groupedOnPage()
            .navigationTitle("So wird gerechnet")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 420)
        #endif
    }
}
