import SwiftUI
import SpartakusCore

/// Which tags go with a better or worse morning, under Trends.
struct JournalInsightsView: View {
    @Environment(AppModel.self) private var model
    @State private var metric: ImpactMetric = .recovery
    @State private var journalOpen = false
    /// Mac: the tag shown next to the list.
    @State private var selection: TagKey?
    @State private var width: CGFloat = 0
    /// Wide layout: room for "−25" in the value column, which the iPad sets in a larger body font than the Mac.
    @ScaledMetric(relativeTo: .body) private var valueWidth: CGFloat = Self.baseValueWidth

    #if os(macOS)
    private static let baseValueWidth: CGFloat = 30
    #else
    private static let baseValueWidth: CGFloat = 36
    #endif

    private static let metrics: [ImpactMetric] = [.recovery, .hrv, .restingHeartRate, .sleepDuration]

    var body: some View {
        Group {
            if let insights = model.journalInsights {
                if width >= 940 { wide(insights) } else { narrow(insights) }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onPage()
        .navigationTitle("Journal-Einblicke")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Journal erfassen", systemImage: "plus") { journalOpen = true }
            }
        }
        .sheet(isPresented: $journalOpen) { JournalSheet(day: model.today.adding(days: -1)) }
    }

    // MARK: Layouts

    private func narrow(_ insights: JournalInsights) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                subtitle(insights)
                if let hero = strongest(insights) { heroCard(hero) }
                metricPicker
                legend
                ForEach(sections(insights), id: \.title) { section in
                    Panel(spacing: 0, padding: 0) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(section.title).font(.headline)
                            Spacer()
                            if let hint = section.hint { Text(hint).font(.footnote).foregroundStyle(.secondary) }
                        }
                        .padding(.horizontal, 16).padding(.top, 14)
                        axis(width: 128).padding(.horizontal, 16).padding(.vertical, 6)
                        ForEach(section.rows, id: \.tag) { impact in
                            Divider()
                            NavigationLink(value: TagRoute(tag: impact.tag)) { row(impact, insights: insights) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                pendingCard(insights)
                Text("Ein Zusammenhang ist keine Ursache.").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
    }

    /// Mac: list left, the selected tag right.
    private func wide(_ insights: JournalInsights) -> some View {
        let tag = selection ?? strongest(insights)?.tag ?? sections(insights).first?.rows.first?.tag
        let columns = HStack(alignment: .top, spacing: 16) {
            column {
                VStack(alignment: .leading, spacing: 12) {
                    subtitle(insights)
                    Panel(spacing: 10) {
                        metricPicker
                        HStack(spacing: 10) {
                            // Stacked once the column gets tight, so the header never outgrows the rows.
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 12) { effectDots }
                                VStack(alignment: .leading, spacing: 2) { effectDots }
                            }
                            .lineLimit(1)
                            Spacer(minLength: 0)
                            Text("mit / ohne").frame(width: 58)
                            axisLabels(width: 172)
                            Color.clear.frame(width: valueWidth, height: 1)
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        ForEach(sections(insights), id: \.title) { section in
                            Text(section.title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6)
                            ForEach(section.rows, id: \.tag) { impact in
                                Button { selection = impact.tag } label: { compactRow(impact, selected: impact.tag == tag) }
                                    .buttonStyle(.plain)
                            }
                        }
                        let pending = pendingRows(insights)
                        if !pending.isEmpty {
                            Text("Zu wenige Tage · ab je \(insights.minimumDays)").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6)
                            ForEach(pending, id: \.tag) { impact in
                                HStack {
                                    Text(Narrative.tagName(impact.tag, journal: model.journal))
                                    Spacer()
                                    Text("\(min(impact.withCount, insights.minimumDays)) von \(insights.minimumDays)")
                                }
                                .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 8).frame(height: 28)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .frame(maxWidth: .infinity)
            column {
                if let tag { TagDetailContent(tag: tag, compact: true).padding(16) }
            }
            .frame(width: 440)
        }
        #if os(macOS)
        return ScrollView { columns.frame(maxWidth: 1240).frame(maxWidth: .infinity) }
        #else
        return columns
        #endif
    }

    /// iPad: each column scrolls on its own. The Mac scrolls the page as a whole, so no scroller stands between the columns.
    @ViewBuilder
    private func column(@ViewBuilder _ content: () -> some View) -> some View {
        #if os(macOS)
        content()
        #else
        ScrollView { content() }
        #endif
    }

    // MARK: Pieces

    private func subtitle(_ insights: JournalInsights) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(insights.journalDays) Journal-Tage")
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("Tags mit")
                DataBadge()
                Text("erkennt Spartakus selbst\(insights.firstAutoTagDay.map { ", seit \(String($0.year))" } ?? "").")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.subheadline).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var metricPicker: some View {
        Picker("Messgröße", selection: $metric) {
            ForEach(Self.metrics, id: \.self) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    /// Red is the worse value: for the resting heart rate that is the higher one.
    @ViewBuilder
    private var effectDots: some View {
        LegendDot(color: .harm, text: metric.higherIsBetter ? "niedriger" : "höher")
        LegendDot(color: .help, text: metric.higherIsBetter ? "höher" : "niedriger")
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(metric.comparisonTitle)
            HStack(spacing: 14) {
                effectDots
                HStack(spacing: 5) { Circle().strokeBorder(Color.secondary, lineWidth: 2).frame(width: 10, height: 10); Text("unsicher") }
                HStack(spacing: 5) { Capsule().fill(.secondary.opacity(0.6)).frame(width: 16, height: 3); Text("Bereich") }
            }
            .lineLimit(1)
        }
        .font(.footnote).foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }

    private func strongest(_ insights: JournalInsights) -> TagImpact? {
        insights.impacts[.recovery]?.filter { $0.status == .clear }.max { abs($0.difference ?? 0) < abs($1.difference ?? 0) }
    }

    private func heroCard(_ impact: TagImpact) -> some View {
        let difference = impact.difference ?? 0
        let color = Color.effect(difference)
        return NavigationLink(value: TagRoute(tag: impact.tag)) {
            HStack(spacing: 14) {
                TagIcon(tag: impact.tag, color: color)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Größter Zusammenhang").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    (Text("\(Narrative.tagName(impact.tag, journal: model.journal)): ")
                        + Text(Format.signedInt(difference)).foregroundStyle(Color.effectText(difference)).fontDesign(.rounded)
                        + Text(" Tagesform\u{2011}Punkte")).font(.headline)
                    Text("an \(impact.withCount) Tagen, verglichen mit \(impact.withoutCount) ohne").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: Corner.card, style: .continuous)
                    .fill(LinearGradient(colors: [color.opacity(0.16), Color.cardFill], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: Corner.card, style: .continuous).strokeBorder(color.opacity(0.28)))
            )
        }
        .buttonStyle(.plain)
    }

    private struct Section { let title: String; let hint: String?; let rows: [TagImpact] }

    private func sections(_ insights: JournalInsights) -> [Section] {
        let rows = insights.impacts[metric] ?? []
        return [
            Section(title: "Eindeutig", hint: nil, rows: rows.filter { $0.status == .clear }),
            Section(title: "Noch unsicher", hint: "könnte auch 0 sein", rows: rows.filter { $0.status == .uncertain }),
        ].filter { !$0.rows.isEmpty }
    }

    private func pendingRows(_ insights: JournalInsights) -> [TagImpact] {
        (insights.impacts[metric] ?? []).filter { $0.status == .tooFew }
            .sorted { $0.missingDays(minimum: insights.minimumDays) < $1.missingDays(minimum: insights.minimumDays) }
    }

    /// Half width of the axis: at least ±15, so ±10 ticks sit where they do in the mockup.
    private var axisSpan: Double {
        let rows = model.journalInsights?.impacts[metric]?.filter { $0.status != .tooFew } ?? []
        let extent = rows.compactMap { $0.interval.map { max(abs($0.lowerBound), abs($0.upperBound)) } }.max() ?? 15
        return max(15, (extent / 5).rounded(.up) * 5)
    }

    private var tick: Double { (axisSpan * 2 / 3 / 5).rounded() * 5 }

    /// Narrow layout: the labels over the whiskers, room for value and chevron behind them.
    private func axis(width: CGFloat) -> some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            axisLabels(width: width)
            Color.clear.frame(width: 36 + 10 + 10, height: 1)
        }
    }

    private func axisLabels(width: CGFloat) -> some View {
        ZStack {
            Text(Format.signedInt(-tick)).offset(x: -width * tick / axisSpan / 2)
            Text("0")
            Text(Format.signedInt(tick)).offset(x: width * tick / axisSpan / 2)
        }
        .font(.caption2).foregroundStyle(.secondary)
        .frame(width: width)
    }

    private func row(_ impact: TagImpact, insights: JournalInsights) -> some View {
        HStack(spacing: 10) {
            // The name wins: the badge sits beside it while there is room, otherwise in front of the counts.
            let name = Text(Narrative.tagName(impact.tag, journal: model.journal)).font(.subheadline.weight(.semibold))
            let counts = Text("\(impact.withCount) mit · \(impact.withoutCount) ohne")
            ViewThatFits(in: .horizontal) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        name.fixedSize()
                        if impact.tag.isAuto { DataBadge() }
                    }
                    counts.font(.caption).foregroundStyle(.secondary).fixedSize()
                }
                VStack(alignment: .leading, spacing: 1) {
                    name.lineLimit(1)
                    HStack(spacing: 5) {
                        if impact.tag.isAuto { DataBadge() }
                        counts.font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ImpactWhisker(impact: impact, span: axisSpan, higherIsBetter: metric.higherIsBetter).frame(width: 128, height: 62)
            value(impact).frame(width: 36, alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary).frame(width: 10)
        }
        .padding(.horizontal, 16)
        .frame(height: 62)
        .contentShape(Rectangle())
    }

    private func compactRow(_ impact: TagImpact, selected: Bool) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Text(Narrative.tagName(impact.tag, journal: model.journal)).font(.subheadline.weight(.semibold)).lineLimit(1)
                if impact.tag.isAuto { DataBadge() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(impact.withCount) / \(impact.withoutCount)").font(.caption).foregroundStyle(.secondary).frame(width: 58)
            ImpactWhisker(impact: impact, span: axisSpan, higherIsBetter: metric.higherIsBetter, dot: 12).frame(width: 172, height: 32)
            value(impact).frame(width: valueWidth, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(selected ? Color.fill : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    private func value(_ impact: TagImpact) -> some View {
        let difference = impact.difference ?? 0
        let sure = impact.status == .clear
        return Text(Format.signedInt(difference))
            .font(.system(.body, design: .rounded).weight(sure ? .bold : .medium)).monospacedDigit()
            .foregroundStyle(sure ? Color.effectText(difference, higherIsBetter: metric.higherIsBetter) : .secondary)
    }

    @ViewBuilder
    private func pendingCard(_ insights: JournalInsights) -> some View {
        let pending = pendingRows(insights)
        if !pending.isEmpty {
            Panel(spacing: 10) {
                PanelHeader(title: "Zu wenige Tage", detail: "ab je \(insights.minimumDays) mit und ohne")
                ForEach(pending, id: \.tag) { impact in
                    HStack(spacing: 12) {
                        Text(Narrative.tagName(impact.tag, journal: model.journal)).font(.subheadline)
                        Spacer()
                        HStack(spacing: 4) {
                            ForEach(0..<insights.minimumDays, id: \.self) { index in
                                Circle().fill(index < impact.withCount ? Color.primary.opacity(0.85) : Color.fill).frame(width: 8, height: 8)
                            }
                        }
                        Text("noch \(impact.missingDays(minimum: insights.minimumDays))").font(.footnote).foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .trailing)
                    }
                    .frame(minHeight: 28)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Mean (dot) and interval (bar) on an axis centred at 0.
struct ImpactWhisker: View {
    let impact: TagImpact
    let span: Double
    var higherIsBetter = true
    var dot: CGFloat = 14

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let position = { (value: Double) in width * CGFloat((min(span, max(-span, value)) + span) / (2 * span)) }
            let sure = impact.status == .clear
            let difference = impact.difference ?? 0
            let color = sure ? Color.effect(difference, higherIsBetter: higherIsBetter) : Color.unsure
            ZStack(alignment: .leading) {
                Rectangle().fill(.secondary.opacity(0.45)).frame(width: 1).offset(x: width / 2)
                if let interval = impact.interval {
                    let lower = position(interval.lowerBound), upper = position(interval.upperBound)
                    Capsule().fill(color.opacity(0.5)).frame(width: max(upper - lower, width * 0.11), height: 4)
                        .offset(x: max(upper - lower, width * 0.11) == upper - lower ? lower : (lower + upper) / 2 - width * 0.055)
                }
                Circle().fill(sure ? color : Color.cardFill)
                    .overlay(Circle().strokeBorder(color, lineWidth: 2.5))
                    .frame(width: dot, height: dot)
                    .offset(x: position(difference) - dot / 2)
            }
            .frame(maxHeight: .infinity)
        }
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        guard let difference = impact.difference, let interval = impact.interval else { return "zu wenige Tage" }
        return "\(Format.signedInt(difference)), wahrscheinlich zwischen \(Format.signedInt(interval.lowerBound)) und \(Format.signedInt(interval.upperBound))"
    }
}

struct TagIcon: View {
    let tag: TagKey
    var color: Color = .harm
    var size: CGFloat = 48

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.48, weight: .medium))
            .foregroundStyle(color == .harm ? Color.harmText : (color == .help ? Color.helpText : color))
            .frame(width: size, height: size)
            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: size / 3, style: .continuous))
    }

    private var symbol: String {
        switch tag {
        case let .manual(id):
            switch id {
            case "alkohol": "wineglass"
            case "spaetes-essen": "fork.knife"
            case "bildschirm-im-bett": "iphone"
            case "stress": "bolt.heart"
            case "magnesium": "pills"
            case "koffein-spaet": "cup.and.saucer"
            case "spaet-gearbeitet": "laptopcomputer"
            case "sauna": "flame"
            case "reise": "airplane"
            case "krank": "facemask"
            case "lesen-im-bett": "book"
            case "viel-zucker": "birthday.cake"
            case "massage": "hand.raised"
            case "schlafmaske": "moon.zzz"
            default: "tag"
            }
        case let .auto(tag):
            switch tag {
            case .highExertion: "flame.fill"
            case .lateWorkout: "figure.run"
            case .restDay: "sofa"
            case .strength: "dumbbell"
            case .longWorkout: "timer"
            case .lateBedtime: "bed.double"
            case .yoga: "figure.yoga"
            case .meditation: "brain.head.profile"
            }
        }
    }
}
