import SwiftUI
import StrainCore

struct SleepRoute: Hashable {
    let day: LocalDate
}

struct TagRoute: Hashable {
    let tag: TagKey
}

// MARK: Rings

struct TodayRings: View {
    let dashboard: Dashboard
    var reserved = false
    var size: CGFloat = 104

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            NavigationLink(value: RecoveryRoute(day: dashboard.day)) { recovery }
                .buttonStyle(.plain)
            strain
            NavigationLink(value: SleepRoute(day: dashboard.day)) { sleep }
                .buttonStyle(.plain)
        }
    }

    private func titled(_ title: String, @ViewBuilder ring: () -> some View) -> some View {
        VStack(spacing: 8) {
            ring()
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            if title == "Recovery", dashboard.phase?.isBetaBlocker == true { PhaseLabel(text: "Betablocker").padding(.top, -4) }
        }
        .frame(maxWidth: .infinity)
    }

    private func number(_ value: String, unit: String? = nil, caption: String? = nil) -> some View {
        VStack(spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(value).font(.system(size: size * 0.26, weight: .bold, design: .rounded)).monospacedDigit()
                if let unit { Text(unit).font(.system(size: size * 0.145, weight: .bold, design: .rounded)) }
            }
            if let caption { Text(caption).font(.caption2.weight(.semibold)).foregroundStyle(.secondary) }
        }
        .minimumScaleFactor(0.6)
        .lineLimit(1)
        .padding(.horizontal, 12)
    }

    private var recovery: some View {
        titled("Recovery") {
            switch dashboard.recovery {
            case let .score(score):
                let color = Color.recovery(score.zone).opacity(reserved ? 0.45 : 1)
                MetricRing(progress: score.value / 100, colors: [color.opacity(0.75), color], track: color.opacity(0.24), size: size) {
                    number("\(Int(score.value.rounded()))", unit: "%", caption: reserved ? "Vorbehalt" : nil)
                }
            case let .calibrating(nights, required):
                MetricRing(progress: Double(nights) / Double(required), colors: [.gray, .gray], track: .gray.opacity(0.2), size: size) {
                    number("\(nights)/\(required)", caption: "Kalibrierung")
                }
            case .noData:
                MetricRing(progress: 0, colors: [.gray, .gray], track: .gray.opacity(0.2), size: size) { number("–", caption: "Keine Nacht") }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var strain: some View {
        let range = dashboard.target.range
        return titled("Strain") {
            MetricRing(progress: dashboard.strain.strain / StrainScale.maximum, colors: [.strainLight, .strain], track: Color.strain.opacity(0.18),
                       size: size, target: (range.lowerBound / StrainScale.maximum)...(range.upperBound / StrainScale.maximum)) {
                number(Format.strain(dashboard.strain.strain), caption: "Ziel \(Int(range.lowerBound))–\(Int(range.upperBound))")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var sleep: some View {
        titled("Schlaf") {
            MetricRing(progress: (dashboard.sleepPerformance ?? 0) / 100, colors: [.sleepLight, .sleepDeep], track: Color.sleep.opacity(0.18), size: size) {
                number(dashboard.sleepPerformance.map { "\(Int($0.rounded()))" } ?? "–", unit: dashboard.sleepPerformance == nil ? nil : "%",
                       caption: dashboard.night.map { "\(Format.hm($0.recovery.sleepDuration / 3600)) h" })
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// "1:03 h unter Bedarf · Schuld 1:43 h", links to Schlaf.
struct SleepLine: View {
    let dashboard: Dashboard

    var body: some View {
        if let sleep = dashboard.sleep, let line = Narrative.sleepLine(sleep) {
            NavigationLink(value: SleepRoute(day: dashboard.day)) {
                HStack(spacing: 10) {
                    Image(systemName: "moon.fill").foregroundStyle(Color.sleepText)
                    Text(line).font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: Journal prompt

struct JournalPromptRow: View {
    @Environment(AppModel.self) private var model
    var compact = false
    let open: () -> Void

    var body: some View {
        let day = model.journalDay
        let entry = model.journal.entry(on: day)
        let autos = model.journalInsights?.activeAutoTags(on: day, journal: model.journal) ?? []
        let confirmed = entry?.confirmed == true
        Button(action: open) {
            HStack(spacing: 12) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: confirmed ? "checkmark" : "book.pages")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(Color.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    if !confirmed && !autos.isEmpty {
                        Text("\(autos.count)")
                            .font(.caption2.bold())
                            .foregroundStyle(Color.cardFill)
                            .frame(minWidth: 18, minHeight: 18)
                            .padding(.horizontal, autos.count > 9 ? 4 : 0)
                            .background(Color.primary, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.cardFill, lineWidth: 2))
                            .offset(x: 4, y: -4)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(confirmed: confirmed, autos: autos)).font(.headline).foregroundStyle(.primary)
                    HStack(spacing: 5) {
                        if !confirmed && !autos.isEmpty { Image(systemName: "waveform.path.ecg").font(.caption) }
                        Text(subtitle(confirmed: confirmed, entry: entry, autos: autos)).lineLimit(1)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if compact && !confirmed {
                    Text("Bestätigen").font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).frame(minHeight: 30)
                        .background(Color.fill, in: Capsule())
                } else {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 12)
            .padding(.leading, 12)
            .padding(.trailing, 14)
            .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
    }

    private func title(confirmed: Bool, autos: [AutoTagMatch]) -> String {
        if confirmed { return "Journal gesichert" }
        switch autos.count {
        case 0: return "Was war gestern?"
        case 1: return "1 Tag erkannt – bestätigen?"
        default: return "\(autos.count) Tags erkannt – bestätigen?"
        }
    }

    private func subtitle(confirmed: Bool, entry: JournalEntry?, autos: [AutoTagMatch]) -> String {
        if confirmed {
            let keys = (entry?.tags.sorted() ?? []).map(TagKey.manual) + autos.map { .auto($0.tag) }
            return keys.isEmpty ? "Keine Tags" : Narrative.names(keys, journal: model.journal)
        }
        if autos.isEmpty { return "Tags für gestern erfassen" }
        let names = autos.map { Narrative.autoTagName($0.tag) }
        if compact { return names.joined(separator: " · ") }
        return names.count > 2 ? "\(names.prefix(2).joined(separator: ", ")) +\(names.count - 2)" : names.joined(separator: ", ")
    }
}

// MARK: Bedtime

struct BedtimeCard: View {
    let plan: BedtimePlan
    var isToday = true
    /// On Schlaf the need goes to the header and the wake time gets "gelernt".
    var detailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(isToday ? "Heute Abend ins Bett" : "Am Abend ins Bett").font(.headline)
                Spacer()
                if detailed {
                    Text("Bedarf \(Format.hm(plan.need.totalHours)) h").font(.subheadline).foregroundStyle(Color.sleepSoft)
                } else {
                    Image(systemName: "moon.stars").foregroundStyle(Color.sleepText)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Format.clock(plan.bedtime))
                    .font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit()
                    .minimumScaleFactor(0.6)
                Text(detailed ? "Wecker ~\(Format.clock(plan.wake)) · gelernt" : "für \(Format.hm(plan.plannedSleepHours)) h · Wecker ~\(Format.clock(plan.wake))")
                    .font(.subheadline).foregroundStyle(Color.sleepSoft)
            }
            NeedBar(need: plan.need, height: 10)
            NeedLegend(need: plan.need)
            if plan.isLimited {
                Text("Der volle Bedarf hieße \(Format.clock(plan.idealBedtime)). Lieber nah an deiner üblichen Zeit bleiben und die Schuld über mehrere Nächte abbauen.")
                    .font(.footnote).foregroundStyle(Color.sleepSoft)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NightBackground())
        .accessibilityElement(children: .combine)
    }
}

/// Base, strain and debt payback side by side.
struct NeedBar: View {
    let need: SleepNeed
    var height: CGFloat = 10
    var gradient = false

    var body: some View {
        GeometryReader { proxy in
            let total = max(0.01, need.totalHours)
            let gaps = CGFloat(2 * 2)
            let width = max(0, proxy.size.width - gaps)
            HStack(spacing: 2) {
                Rectangle().fill(gradient ? AnyShapeStyle(LinearGradient(colors: [.sleepDeep, .sleep], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(Color.sleep))
                    .frame(width: width * need.baseHours / total)
                Rectangle().fill(Color.strain).frame(width: max(need.strainHours > 0 ? 6 : 0, width * need.strainHours / total))
                Rectangle().fill(Color.harm).frame(width: max(need.paybackHours > 0 ? 6 : 0, width * need.paybackHours / total))
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: height > 16 ? 8 : height / 2))
        .accessibilityHidden(true)
    }
}

struct NeedLegend: View {
    let need: SleepNeed

    var body: some View {
        HStack(spacing: 14) {
            LegendDot(color: .sleep, text: "Basis \(Format.hm(need.baseHours))")
            LegendDot(color: .strain, text: "Strain \(Format.signedHM(need.strainHours))")
            LegendDot(color: .harm, text: "Schuld \(Format.signedHM(need.paybackHours))")
        }
        .font(.footnote)
        .foregroundStyle(Color.sleepSoft)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

// MARK: Target strain

struct StrainTargetCard: View {
    let dashboard: Dashboard
    var compact = false

    var body: some View {
        let range = dashboard.target.range
        let strain = dashboard.strain.strain
        Panel {
            HStack(alignment: .firstTextBaseline) {
                Text("Ziel-Strain").font(.headline)
                Spacer()
                Text(compact ? "\(rangeText(range)) · Vorschlag \(dashboard.target.suggestion.text)" : rangeText(range))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            status(strain: strain, range: range)
            bar(strain: strain, range: range)
            if !compact {
                HStack(spacing: 8) {
                    Image(systemName: "figure.run").foregroundStyle(Color.strainText)
                    Text(suggestion)
                }
                .font(.subheadline)
                .padding(.top, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Divider() }
            }
            if dashboard.phase?.isBetaBlocker == true {
                Text("Fühlt sich die Einheit härter an, als der Puls sagt: lieber nach Gefühl.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func rangeText(_ range: ClosedRange<Double>) -> String {
        "\(Format.strain(range.lowerBound))–\(Format.strain(range.upperBound))"
    }

    private var suggestion: String {
        switch dashboard.target.suggestion {
        case let .zoneSession(minutes, zone): "Vorschlag: ~\(minutes) min in Zone \(zone)"
        default: dashboard.target.suggestion.text
        }
    }

    @ViewBuilder
    private func status(strain: Double, range: ClosedRange<Double>) -> some View {
        Group {
            if strain < range.lowerBound {
                Text("Noch ") + Text(Format.strain(range.lowerBound - strain)).foregroundStyle(Color.strainText).fontDesign(.rounded) + Text(" bis zum Zielbereich")
            } else if strain <= range.upperBound {
                Text("Im Zielbereich")
            } else {
                Text("Über dem Zielbereich")
            }
        }
        .font(.title2.bold())
    }

    private func bar(strain: Double, range: ClosedRange<Double>) -> some View {
        let maximum = StrainScale.maximum
        return VStack(spacing: 4) {
            GeometryReader { proxy in
                let w = proxy.size.width
                let x = { (value: Double) in w * min(1, max(0, value / maximum)) }
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.fill).frame(height: 10)
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color.strain.opacity(0.12))
                        .overlay(Hatch(color: .strain.opacity(0.5), spacing: 6, lineWidth: 2).clipShape(RoundedRectangle(cornerRadius: 7)))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.strain, lineWidth: 1))
                        .frame(width: x(range.upperBound) - x(range.lowerBound), height: 24)
                        .offset(x: x(range.lowerBound))
                    Capsule().fill(LinearGradient(colors: [.strainLight, .strain], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(10, x(strain)), height: 10)
                    RoundedRectangle(cornerRadius: 2).fill(Color.primary).frame(width: 4, height: 20)
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color.cardFill, lineWidth: 1))
                        .offset(x: x(strain) - 2)
                }
                .frame(height: 34)
            }
            .frame(height: 34)
            GeometryReader { proxy in
                let w = proxy.size.width
                ZStack(alignment: .topLeading) {
                    label("0", at: 0, width: w, align: .leading)
                    label(Format.strain(strain), at: strain / maximum, width: w, color: .primary)
                    label(Int(range.lowerBound).formatted(), at: range.lowerBound / maximum, width: w, color: .strainText)
                    label(Int(range.upperBound).formatted(), at: range.upperBound / maximum, width: w, color: .strainText)
                    label("21", at: 1, width: w, align: .trailing)
                }
            }
            .frame(height: 14)
        }
        .accessibilityElement()
        .accessibilityLabel("Strain \(Format.strain(strain)), Zielbereich \(rangeText(range))")
    }

    private func label(_ text: String, at fraction: Double, width: CGFloat, color: Color = .secondary, align: HorizontalAlignment = .center) -> some View {
        Text(text)
            .font(.caption.weight(color == .secondary ? .regular : .semibold))
            .foregroundStyle(color)
            .fixedSize()
            .alignmentGuide(.leading) { dimension in
                switch align {
                case .leading: 0
                case .trailing: dimension.width - width
                default: dimension.width / 2 - width * fraction
                }
            }
    }
}

// MARK: Recovery breakdown

struct RecoveryBreakdownCard: View {
    let score: RecoveryScore
    let night: NightlyRecovery?
    var compact = false

    var body: some View {
        let breakdown = score.breakdown
        Panel {
            HStack(alignment: .firstTextBaseline) {
                Text("Woraus die Recovery besteht").font(.headline)
                Spacer()
                Group {
                    if compact {
                        Text("Normal 50 → ") + Text("\(breakdown.total)").foregroundStyle(Color.primary).bold()
                    } else {
                        Text("\(breakdown.total) %")
                    }
                }
                .font(.subheadline.weight(.semibold)).fontDesign(.rounded).foregroundStyle(.secondary)
            }
            if !compact { Text(Narrative.breakdownSentence(breakdown)).font(.subheadline).foregroundStyle(.secondary) }
            // The first column takes what its labels need; the bars get the rest.
            let scale = Double(max(20, breakdown.parts.map { abs($0.points) }.max() ?? 0))
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                ForEach(breakdown.parts, id: \.component) { part in
                    row(part, scale: scale)
                }
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    if compact { Color.clear.frame(width: 1, height: 1) }
                    HStack {
                        Text("← schlechter")
                        Spacer(minLength: 4)
                        Text("Normal").fontWeight(.semibold)
                        Spacer(minLength: 4)
                        Text("besser →")
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    Color.clear.frame(width: 1, height: 1)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func value(_ component: RecoveryComponent) -> String {
        switch component {
        case .hrv: night?.hrv.map { "\(Int($0.rounded())) ms" } ?? "–"
        case .restingHeartRate: night?.lowestHeartRate.map { "\(Int($0.rounded())) bpm" } ?? "–"
        case .sleep: night.map { "\(Format.hm($0.sleepDuration / 3600)) h" } ?? "–"
        case .temperature: score.temperatureDeviation.map { "\(Format.signed($0)) °C" } ?? "–"
        }
    }

    private func row(_ part: RecoveryBreakdown.Part, scale: Double) -> some View {
        let good = part.points >= 0
        let detail = compact || part.weight == nil ? value(part.component) : "\(value(part.component)) · Gewicht \(Int((part.weight! * 100).rounded())) %"
        return GridRow(alignment: .center) {
            VStack(alignment: .leading, spacing: 0) {
                Text(Narrative.componentName(part.component)).font(.subheadline.weight(.semibold))
                if !compact { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            .fixedSize()
            if compact { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
            GeometryReader { proxy in
                let half = proxy.size.width / 2
                let width = half * min(1, abs(Double(part.points)) / scale)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.fill)
                    Capsule().fill(good ? Color.help : Color.harm)
                        .frame(width: max(width, part.points == 0 ? 0 : 4))
                        .offset(x: good ? half : half - width)
                    Rectangle().fill(.tertiary).frame(width: 1.5, height: 18).offset(x: half - 0.75)
                }
                .frame(height: 10)
                .frame(maxHeight: .infinity)
            }
            .frame(minWidth: 60, maxWidth: .infinity)
            .frame(height: 18)
            Text(part.points == 0 ? "0" : (good ? "+\(part.points)" : "−\(-part.points)"))
                .font(.system(.body, design: .rounded).weight(.bold)).monospacedDigit()
                .foregroundStyle(good ? Color.helpText : Color.harmText)
                .fixedSize()
                .gridColumnAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Workouts

struct WorkoutRow: View {
    let summary: WorkoutSummary

    var body: some View {
        let workout = summary.cluster.primary
        let sources = summary.cluster.members.count
        HStack(spacing: 12) {
            Image(systemName: workout.category.symbol)
                .font(.title3)
                .foregroundStyle(Color.strainText)
                .frame(width: 40, height: 40)
                .background(Color.strain.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(workout.category.label).font(.headline)
                Text("\(Format.clock(summary.cluster.start)) · \(Format.duration(summary.cluster.duration))\(sources > 1 ? " · aus \(sources) Quellen" : "")")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(Format.strain(summary.strain.strain)).font(.title3.bold()).fontDesign(.rounded).monospacedDigit()
                Text("Strain").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
