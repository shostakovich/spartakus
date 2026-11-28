import SwiftUI
import StrainCore

struct TagDetailView: View {
    let tag: TagKey

    var body: some View {
        ScrollView {
            TagDetailContent(tag: tag)
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
        }
        .onPage()
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// One tag: its effect on recovery, HRV, resting HR, sleep and the lowest heart rate, and the last days with it.
struct TagDetailContent: View {
    @Environment(AppModel.self) private var model
    let tag: TagKey
    /// Mac: next to the list, without the big header.
    var compact = false

    var body: some View {
        if let insights = model.journalInsights, let recovery = insights.impact(tag, .recovery) ?? emptyImpact(insights) {
            VStack(alignment: .leading, spacing: 12) {
                header(recovery)
                distribution(recovery, insights: insights)
                tiles(insights)
                if case .manual = tag, (recovery.difference ?? 0) < 0 { experiment }
                recent(insights)
                Text(footnote).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
        }
    }

    private var name: String { Narrative.tagName(tag, journal: model.journal) }

    private func emptyImpact(_ insights: JournalInsights) -> TagImpact? {
        insights.samples[tag].map { _ in TagImpact(tag: tag, metric: .recovery, withCount: 0, withoutCount: 0, status: .tooFew) }
    }

    private var footnote: String {
        let first = tag.isAuto ? "Verglichen werden alle Tage mit Daten." : "Verglichen werden bestätigte Journal-Tage."
        return "\(first) Recovery ist bereits um deine Medikationsphase bereinigt. Ein Zusammenhang ist keine Ursache."
    }

    // MARK: Header

    private func header(_ impact: TagImpact) -> some View {
        let difference = impact.difference ?? 0
        let color: Color = impact.status == .clear ? .effect(difference) : .unsure
        return Group {
            if compact {
                HStack(spacing: 14) {
                    TagIcon(tag: tag, color: color, size: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(.title3.bold())
                        if let interval = impact.interval {
                            Text("wahrscheinlich \(Format.signedInt(interval.lowerBound)) bis \(Format.signedInt(interval.upperBound))").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Text(counts(impact)).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if impact.difference != nil {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(Format.signedInt(difference)).font(.system(size: 34, weight: .bold, design: .rounded))
                                .foregroundStyle(impact.status == .clear ? Color.effectText(difference) : .secondary)
                            Text("Punkte").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(16)
                .background(Color.cardFill, in: RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
            } else {
                VStack(spacing: 8) {
                    TagIcon(tag: tag, color: color, size: 64)
                    Text(name).font(.largeTitle.bold())
                    if impact.difference != nil {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(Format.signedInt(difference)).font(.system(size: 44, weight: .bold, design: .rounded))
                                .foregroundStyle(impact.status == .clear ? Color.effectText(difference) : .secondary)
                            Text("Recovery-Punkte").font(.title3.weight(.semibold))
                        }
                    }
                    Group {
                        if let interval = impact.interval {
                            Text("wahrscheinlich zwischen \(Format.signedInt(interval.lowerBound)) und \(Format.signedInt(interval.upperBound))\n\(counts(impact))")
                        } else {
                            Text("Noch zu wenige Tage\n\(counts(impact))")
                        }
                    }
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            }
        }
    }

    private func counts(_ impact: TagImpact) -> String {
        "\(impact.withCount) \(impact.withCount == 1 ? "Tag" : "Tage") mit · \(impact.withoutCount) ohne"
    }

    // MARK: Distribution

    private func values(_ insights: JournalInsights) -> (with: [Double], without: [Double]) {
        guard let sample = insights.samples[tag] else { return ([], []) }
        var with: [Double] = [], without: [Double] = []
        for day in sample.eligible {
            guard let value = insights.outcomes[day]?.values[.recovery] else { continue }
            if sample.tagged.contains(day) { with.append(value) } else { without.append(value) }
        }
        return (with, without)
    }

    private func distribution(_ impact: TagImpact, insights: JournalInsights) -> some View {
        let (with, without) = values(insights)
        return Panel {
            Text("Recovery am Morgen danach").font(.headline)
            if let meanWith = impact.meanWith, let meanWithout = impact.meanWithout {
                Text("Mit \(name) im Schnitt \(Int(meanWith.rounded())) % statt \(Int(meanWithout.rounded())) %.").font(.subheadline).foregroundStyle(.secondary)
            }
            swarmRow("Mit \(name)", values: with, mean: impact.meanWith, color: .harm)
            swarmRow("Ohne", values: without, mean: impact.meanWithout, color: .secondary)
            HStack {
                Text("0"); Spacer(); Text("33"); Spacer(); Text("67"); Spacer(); Text("100 %")
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func swarmRow(_ title: String, values: [Double], mean: Double?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                if let mean { Text("Ø \(Int(mean.rounded())) %").font(.subheadline.weight(.semibold)).fontDesign(.rounded) }
            }
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        Color.red.opacity(0.14).frame(width: width * 0.34)
                        Color.yellow.opacity(0.15).frame(width: width * 0.33)
                        Color.green.opacity(0.14)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    ForEach(Array(swarm(values).enumerated()), id: \.offset) { _, dot in
                        Circle().fill(color).frame(width: 5, height: 5)
                            .offset(x: width * dot.x / 100 - 2.5, y: 3 + CGFloat(dot.row) * 6.5)
                    }
                    if let mean {
                        Rectangle().fill(Color.primary).frame(width: 2, height: 32).offset(x: width * mean / 100 - 1)
                    }
                }
            }
            .frame(height: 32)
        }
        .accessibilityElement(children: .combine)
    }

    /// Dots in up to four rows so close values don't cover each other.
    private func swarm(_ values: [Double]) -> [(x: Double, row: Int)] {
        var rows: [[Double]] = [[], [], [], []]
        return values.sorted().map { value in
            let x = min(97, max(3, value))
            let row = rows.firstIndex { $0.allSatisfy { abs($0 - x) >= 1.8 } }
                ?? rows.indices.min { rows[$0].count < rows[$1].count }!
            rows[row].append(x)
            return (x, row)
        }
    }

    // MARK: Tiles

    private func tiles(_ insights: JournalInsights) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach([ImpactMetric.hrv, .restingHeartRate, .sleepDuration, .nadirTime], id: \.self) { metric in
                tile(metric, impact: insights.impact(tag, metric))
            }
        }
    }

    private func tile(_ metric: ImpactMetric, impact: TagImpact?) -> some View {
        let sure = impact?.status == .clear
        let difference = impact?.difference
        let value: String = {
            guard let difference else { return "–" }
            if metric == .hrv, let relative = impact?.relativeDifference { return Format.signedInt(relative * 100) + " %" }
            return metric.signed(difference, unit: true)
        }()
        let detail: String = {
            guard let with = impact?.meanWith, let without = impact?.meanWithout, impact?.status != .tooFew else { return "zu wenige Tage" }
            let unit = metric == .hrv ? " ms" : metric == .restingHeartRate ? " bpm" : metric == .sleepDuration ? " h" : ""
            let format = { (v: Double) in
                switch metric {
                case .sleepDuration: Format.hm(v / 60)
                case .nadirTime: Format.clock(minutes: v)
                default: "\(Int(v.rounded()))"
                }
            }
            return "\(format(with)) statt \(format(without))\(unit)"
        }()
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(metric.label).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                if impact != nil && impact?.status != .clear && difference != nil {
                    Text("unsicher").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .overlay(Capsule().strokeBorder(.secondary.opacity(0.5)))
                }
            }
            Text(value).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit()
                .foregroundStyle(sure && difference != nil ? Color.effectText(difference!, higherIsBetter: metric.higherIsBetter) : .secondary)
            Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.cardFill, in: RoundedRectangle(cornerRadius: Corner.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: Experiment and recent days

    private var experiment: some View {
        HStack(spacing: 12) {
            Image(systemName: "flask")
                .font(.title3)
                .foregroundStyle(Color.helpText)
                .frame(width: 44, height: 44)
                .background(Color.help.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(tag == .manual("alkohol") ? "Alkoholpause · 14 Tage" : "Pause von \(name) · 14 Tage").font(.headline)
                Text("Danach siehst du den Vergleich.").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Starten") { model.startExperiment(tag: tag) }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
        .padding(16)
        .background(Color.cardFill, in: RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
    }

    @ViewBuilder
    private func recent(_ insights: JournalInsights) -> some View {
        let days = Array(insights.taggedDays(tag).prefix(4))
        if !days.isEmpty {
            Panel(spacing: 0) {
                Text("Zuletzt").font(.headline).padding(.bottom, 6)
                ForEach(days, id: \.self) { day in
                    let others = insights.tags(on: day, journal: model.journal).filter { $0 != tag }
                    let recovery = insights.outcomes[day]?.values[.recovery]
                    VStack(spacing: 0) {
                        Divider()
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(Format.mediumDate(day)).font(.subheadline.weight(.semibold))
                                Text(others.isEmpty ? "ohne weitere Tags" : "mit \(others.map { Narrative.tagName($0, journal: model.journal) }.joined(separator: ", "))")
                                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if let recovery {
                                HStack(spacing: 6) {
                                    Circle().fill(Color.recovery(RecoveryZone(score: recovery))).frame(width: 8, height: 8)
                                    Text("\(Int(recovery.rounded())) %").font(.subheadline.weight(.semibold)).fontDesign(.rounded).monospacedDigit()
                                }
                            }
                        }
                        .padding(.vertical, 10)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
