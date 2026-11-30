import Charts
import SwiftUI
import SpartakusCore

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
            NavigationLink(value: ExertionRoute(day: dashboard.day)) { exertion }
                .buttonStyle(.plain)
            NavigationLink(value: SleepRoute(day: dashboard.day)) { sleep }
                .buttonStyle(.plain)
        }
    }

    private func titled(_ title: String, @ViewBuilder ring: () -> some View) -> some View {
        VStack(spacing: 8) {
            ring()
            // The rings keep their size, so "Beanspruchung" has a third of the width at every text size.
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.8).dynamicTypeSize(...DynamicTypeSize.xLarge)
            if title == "Tagesform", dashboard.phase?.isBetaBlocker == true {
                PhaseLabel(text: "Betablocker").lineLimit(1).fixedSize().dynamicTypeSize(...DynamicTypeSize.xxLarge).padding(.top, -4)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func number(_ value: String, unit: String? = nil, caption: String? = nil) -> some View {
        RingNumber(value: value, unit: unit, caption: caption, size: size)
    }

    private var recovery: some View {
        titled("Tagesform") { RecoveryRing(recovery: dashboard.recovery, reserved: reserved, size: size) }
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var exertion: some View {
        if let exertion = dashboard.exertion, let range = dashboard.target?.range {
            titled("Beanspruchung") {
                MetricRing(progress: exertion.exertion / ExertionScale.maximum, color: .exertion, track: Color.exertion.opacity(0.18),
                           size: size, target: (range.lowerBound / ExertionScale.maximum)...(range.upperBound / ExertionScale.maximum)) {
                    number(Format.exertion(exertion.exertion), caption: "Ziel \(Int(range.lowerBound))–\(Int(range.upperBound))")
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            titled("Beanspruchung") {
                MetricRing(progress: 0, color: .gray, track: .gray.opacity(0.2), size: size) { number("–", caption: "Kein Tagespuls") }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var sleep: some View {
        titled("Schlaf") {
            MetricRing(progress: (dashboard.sleepPerformance ?? 0) / 100, color: .sleep, track: Color.sleep.opacity(0.18), size: size) {
                number(dashboard.sleepPerformance.map { "\(Int($0.rounded()))" } ?? "–", unit: dashboard.sleepPerformance == nil ? nil : "%",
                       caption: dashboard.night.map { "\(Format.hm($0.recovery.sleepDuration / 3600)) h" })
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The number in the middle of a ring. It grows with the ring and not with the text size: the ring is a drawing
/// of fixed size, and its title underneath is the text that grows.
struct RingNumber: View {
    let value: String
    var unit: String?
    var caption: String?
    var size: CGFloat = 104

    var body: some View {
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
        .dynamicTypeSize(.large)
    }
}

/// The recovery ring of Heute and of the Tagesform page.
struct RecoveryRing: View {
    let recovery: RecoveryResult
    /// Dimmed while a resting heart rate jump is unexplained.
    var reserved = false
    var size: CGFloat = 104

    var body: some View {
        switch recovery {
        case let .score(score):
            let color = Color.recovery(score.zone).opacity(reserved ? 0.45 : 1)
            MetricRing(progress: score.value / 100, color: color, track: color.opacity(0.24), size: size) {
                RingNumber(value: "\(Int(score.value.rounded()))", unit: "%", caption: reserved ? "Vorbehalt" : nil, size: size)
            }
        case let .calibrating(nights, required):
            MetricRing(progress: Double(nights) / Double(required), color: .gray, track: .gray.opacity(0.2), size: size) {
                RingNumber(value: "\(nights)/\(required)", caption: "Kalibrierung", size: size)
            }
        case .noData:
            MetricRing(progress: 0, color: .gray, track: .gray.opacity(0.2), size: size) {
                RingNumber(value: "–", caption: "Keine Nacht", size: size)
            }
        }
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
                    Text(line).font(.subheadline).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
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
            .background(Color.cardFill, in: RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Corner.card))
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
    /// On Heute only the time and the alarm; on Schlaf also what the need is made of.
    var detailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(isToday ? "Heute Abend ins Bett" : "Am Abend ins Bett").font(.headline)
                Spacer()
                Image(systemName: "moon.stars").foregroundStyle(Color.sleepText)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Format.clock(plan.bedtime))
                    .heroNumber(28)
                Text("Wecker ~\(Format.clock(plan.wake))\(detailed ? " · gelernt" : "")")
                    .font(.subheadline).foregroundStyle(Color.sleepSoft)
            }
            if detailed {
                NeedBar(need: plan.need, height: 10)
                NeedLegend(need: plan.need)
                Text(needSentence).font(.footnote).foregroundStyle(Color.sleepSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NightBackground())
        .accessibilityElement(children: .combine)
    }

    /// One number for tonight's need, and what the suggested bedtime leaves of it.
    private var needSentence: String {
        // A no-break space keeps every number with its unit.
        var parts = ["Bedarf \(isToday ? "heute Nacht" : "in der Nacht") \(Format.hm(plan.need.remainingHours))\u{00A0}h."]
        if plan.need.napHours > 0 {
            parts.append("\(Format.hoursOrMinutes(plan.need.napHours)) Nickerchen sind schon abgezogen.")
        }
        if plan.isLimited {
            parts.append("Um \(Format.clock(plan.bedtime)) schläfst du \(Format.hm(plan.plannedSleepHours))\u{00A0}h davon; der volle Bedarf hieße \(Format.clock(plan.idealBedtime)). Lieber nah an deiner üblichen Zeit bleiben und die Schuld über mehrere Nächte abbauen.")
        }
        return parts.joined(separator: " ")
    }
}

/// Base, exertion and debt payback side by side.
struct NeedBar: View {
    let need: SleepNeed
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { proxy in
            let total = max(0.01, need.totalHours)
            let gaps = CGFloat(2 * 2)
            let width = max(0, proxy.size.width - gaps)
            HStack(spacing: 2) {
                Rectangle().fill(Color.sleep)
                    .frame(width: width * need.baseHours / total)
                Rectangle().fill(Color.exertion).frame(width: max(need.exertionHours > 0 ? 6 : 0, width * need.exertionHours / total))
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
        FlowLayout(spacing: 14, lineSpacing: 4) {
            LegendDot(color: .sleep, text: "Basis \(Format.hm(need.baseHours))")
            LegendDot(color: .exertion, text: "Beanspruchung \(Format.signedHM(need.exertionHours))")
            LegendDot(color: .harm, text: "Schuld \(Format.signedHM(need.paybackHours))")
        }
        .font(.footnote)
        .foregroundStyle(Color.sleepSoft)
        .lineLimit(1)
    }
}

// MARK: Target exertion

struct ExertionTargetCard: View {
    @Environment(AppModel.self) private var model
    let dashboard: Dashboard
    let target: ExertionTarget
    let exertion: Double
    /// The row of the scale grows with the text size.
    @ScaledMetric(relativeTo: .caption) private var scaleHeight: CGFloat = 14

    var body: some View {
        let range = target.range
        Panel {
            HStack(alignment: .firstTextBaseline) {
                Text("Ziel-Beanspruchung").font(.headline)
                Spacer()
                Text(rangeText(range))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(Format.exertion(exertion)).heroNumber(34)
                    status.fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.exertion(exertion)).heroNumber(34)
                    status
                }
            }
            bar(exertion: exertion, range: range)
            // Once the target is reached the status above already says so.
            if target.suggestion != .targetReached {
                HStack(spacing: 8) {
                    Image(systemName: "figure.run").foregroundStyle(Color.exertionText)
                    Text(suggestion)
                }
                .font(.subheadline)
                .padding(.top, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Divider() }
            }
            courseRow
            if dashboard.phase?.isBetaBlocker == true {
                Text("Fühlt sich die Einheit härter an, als der Puls sagt: lieber nach Gefühl.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// The course sets how far the target reaches beyond the usual day; the usual day is the fitness.
    private var courseRow: some View {
        let course = Binding(get: { model.settings.metrics.course }, set: { course in Task { await model.set(course: course) } })
        return HStack(alignment: .firstTextBaseline) {
            Menu {
                Picker("Kurs", selection: course) {
                    ForEach(Course.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("Kurs: \(course.wrappedValue.label)")
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
            }
            .fixedSize()
            Spacer()
            if let usual = target.usualExertion {
                Text("üblich \(Format.exertion(usual))").foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .font(.subheadline)
        .padding(.top, 10)
        .overlay(alignment: .top) { Divider() }
    }

    /// "65–85" as in the ring.
    private func rangeText(_ range: ClosedRange<Double>) -> String {
        "\(Format.exertion(range.lowerBound))–\(Format.exertion(range.upperBound))"
    }

    private var suggestion: String {
        switch target.suggestion {
        case let .zoneSession(minutes, zone): "Vorschlag: ~\(minutes) min in Zone \(zone)"
        default: target.suggestion.text
        }
    }

    @ViewBuilder
    private var status: some View {
        let missing = target.range.lowerBound - exertion
        Group {
            if missing > 0 {
                Text("Noch ") + Text(Format.exertion(missing.rounded(.up))).foregroundStyle(Color.exertionText).fontDesign(.rounded) + Text(" bis zum Zielbereich")
            } else if target.isExceeded(by: exertion) {
                Text("Über dem Zielbereich")
            } else {
                Text("Im Zielbereich")
            }
        }
        .font(.title3.weight(.semibold))
    }

    private func bar(exertion: Double, range: ClosedRange<Double>) -> some View {
        let maximum = ExertionScale.maximum
        return VStack(spacing: 4) {
            GeometryReader { proxy in
                let w = proxy.size.width
                let x = { (value: Double) in w * min(1, max(0, value / maximum)) }
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.fill).frame(height: 10)
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color.exertion.opacity(0.12))
                        .overlay(Hatch(color: .exertion.opacity(0.5), spacing: 6, lineWidth: 2).clipShape(RoundedRectangle(cornerRadius: 7)))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.exertion, lineWidth: 1))
                        .frame(width: x(range.upperBound) - x(range.lowerBound), height: 24)
                        .offset(x: x(range.lowerBound))
                    Capsule().fill(Color.exertion)
                        .overlay(BandStripes().padding(.horizontal, 5))
                        .frame(width: max(10, x(exertion)), height: 10)
                    RoundedRectangle(cornerRadius: 2).fill(Color.primary).frame(width: 4, height: 20)
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color.cardFill, lineWidth: 1))
                        .offset(x: x(exertion) - 2)
                }
                .frame(height: 34)
            }
            .frame(height: 34)
            GeometryReader { proxy in
                let w = proxy.size.width
                // The scale only: the value itself is the number above. An end of the scale gives way when a bound
                // of the target would sit on it.
                let lower = range.lowerBound / maximum, upper = range.upperBound / maximum
                let room = 2.2 * scaleHeight / max(w, 1)
                ZStack(alignment: .topLeading) {
                    if lower > room { label("0", at: 0, width: w, align: .leading) }
                    label(Int(range.lowerBound).formatted(), at: lower, width: w, color: .exertionText)
                    label(Int(range.upperBound).formatted(), at: upper, width: w, color: .exertionText)
                    if upper < 1 - room { label(Int(maximum).formatted(), at: 1, width: w, align: .trailing) }
                }
            }
            .frame(height: scaleHeight)
        }
        .accessibilityElement()
        .accessibilityLabel("Beanspruchung \(Format.exertion(exertion)), Zielbereich \(rangeText(range))")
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

// MARK: Recovery contributors

extension Color {
    static func level(_ level: ContributorLevel) -> Color {
        switch level {
        case .optimal: .green
        case .good: .teal
        case .fair: .yellow
        case .payAttention: .harm
        }
    }

    static let vitalsBand = Color.normalRange
    static let vitalsDot = Color.reading
}

/// One contributor: name, value, level and a 0–100 bar.
struct ContributorRow: View {
    let score: RecoveryContributorScore
    var detailed = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes value and level go under the name instead of hyphenating it.
        let line = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        VStack(alignment: .leading, spacing: 5) {
            line {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Narrative.contributorName(score.contributor)).font(.subheadline.weight(.semibold))
                    if detailed {
                        Text([Narrative.contributorReference(score), "zählt \(Int((score.weight * 100).rounded())) %"].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Narrative.contributorValue(score)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    Text(Narrative.levelName(score.level)).font(.subheadline.weight(.semibold))
                }
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.fill)
                    Capsule().fill(Color.level(score.level)).frame(width: max(4, proxy.size.width * score.score / 100))
                }
            }
            .frame(height: 5)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The contributors of the recovery: on Today the three that cost the most, on the detail page all, grouped.
struct RecoveryContributorsCard: View {
    let score: RecoveryScore
    let day: LocalDate
    var compact = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Panel {
            let header = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            header {
                Text(compact ? "Was heute zählt" : "Beiträge").font(.headline)
                if !typeSize.isAccessibilitySize { Spacer() }
                if compact {
                    NavigationLink(value: RecoveryRoute(day: day)) {
                        Text("Alle Beiträge").font(.subheadline)
                    }
                    .buttonStyle(.borderless)
                }
            }
            if let limit = score.limit { limitLine(limit) }
            if compact {
                let costs = score.byDeduction.filter { $0.deduction >= 1 }.prefix(3)
                if costs.isEmpty, score.limit == nil {
                    Text("Alles nah an deiner Grundlinie.").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(costs, id: \.contributor) { ContributorRow(score: $0) }
            } else {
                ForEach(RecoveryContributor.Group.allCases, id: \.self) { group in
                    let members = score.contributors.filter { $0.contributor.group == group }
                    if !members.isEmpty {
                        Text(Narrative.groupName(group)).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.top, 4)
                        ForEach(members, id: \.contributor) { ContributorRow(score: $0, detailed: true) }
                    }
                }
            }
        }
    }

    private func limitLine(_ limit: RecoveryLimit) -> some View {
        let text = switch limit {
        case let .acute(contributor, cap):
            "\(Narrative.contributorName(contributor)) deutlich auffällig: höchstens \(Int(cap.rounded())) statt \(Int(score.uncappedValue.rounded()))."
        case let .vitals(count, cap):
            "\(count) Vitalwerte außerhalb deines Bereichs: höchstens \(Int(cap.rounded())) statt \(Int(score.uncappedValue.rounded()))."
        }
        return Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote).foregroundStyle(Color.harmText)
    }
}

// MARK: Night vitals

extension NightVital {
    var symbol: String {
        switch self {
        case .heartRate: "heart.fill"
        case .respiratoryRate: "lungs.fill"
        case .temperature: "thermometer.medium"
        case .oxygenSaturation: "drop.fill"
        case .hrv: "waveform.path.ecg"
        }
    }
}

/// Apple's vitals band: the blue band is the personal normal range, one dot per vital at its deviation.
struct VitalsBand: View {
    let vitals: NightVitals
    var bandZ = ReadinessConfig().vitalBandZ

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let column = proxy.size.width / Double(NightVital.allCases.count)
                let half = proxy.size.height / 2
                let bandHeight = proxy.size.height * bandZ / 3
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.fill.opacity(0.6))
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.vitalsBand)
                        .frame(height: bandHeight)
                        .offset(y: half - bandHeight / 2)
                    ForEach(Array(NightVital.allCases.enumerated()), id: \.element) { index, vital in
                        if let reading = vitals.readings[vital], let z = reading.z {
                            Circle()
                                .strokeBorder(reading.isHarmful ? Color.harm : Color.vitalsDot, lineWidth: 3.5)
                                .background(Circle().fill(Color.cardFill))
                                .frame(width: 14, height: 14)
                                .position(x: column * (Double(index) + 0.5), y: half - z / 3 * (half - 7))
                        }
                    }
                }
            }
            .frame(height: 54)
            HStack(spacing: 0) {
                ForEach(NightVital.allCases, id: \.self) { vital in
                    let reading = vitals.readings[vital]
                    Image(systemName: vital.symbol)
                        .font(.caption)
                        .foregroundStyle(reading?.isHarmful == true ? Color.harm : Color.vitalsDot)
                        .opacity(reading?.z == nil ? 0.3 : 1)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityLabel(Narrative.vitalsSentence(vitals))
    }
}

struct NightVitalsCard: View {
    let vitals: NightVitals
    let night: NightlyRecovery?
    var compact = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes the band goes under the words, so the title keeps its width.
        let row = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
        Panel {
            row {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Nachtvitalzeichen").font(.headline)
                    Text(Narrative.vitalsStatus(vitals)).font(.title3.bold())
                        .foregroundStyle(vitals.status == .normal ? Color.primary : Color.harmText)
                    if let night {
                        Text("\(Format.clock(night.sleepStart))–\(Format.clock(night.sleepEnd))").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                VitalsBand(vitals: vitals).frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : (compact ? 170 : 220))
            }
            if !compact {
                Text(Narrative.vitalsSentence(vitals)).font(.subheadline).foregroundStyle(.secondary)
                ForEach(NightVital.allCases, id: \.self) { vital in
                    Divider()
                    HStack {
                        Label(Narrative.vitalName(vital), systemImage: vital.symbol)
                            .foregroundStyle(vitals.readings[vital]?.isHarmful == true ? Color.harmText : Color.vitalsDot)
                        Spacer()
                        Text(vitals.readings[vital].map(Narrative.vitalValue) ?? "–").monospacedDigit()
                    }
                    .font(.subheadline)
                }
            }
        }
    }
}

// MARK: Workouts

struct WorkoutRow: View {
    let summary: WorkoutSummary
    /// The sport's colour, as in the Training tab.
    let colour: Color

    var body: some View {
        let training = summary.training
        let sources = summary.cluster.members.count
        HStack(spacing: 12) {
            Image(systemName: training.category.symbol)
                .font(.title3)
                .foregroundStyle(colour)
                .frame(width: 40, height: 40)
                .background(colour.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(training.sport.value.label).font(.headline)
                Text("\(Format.clock(training.start)) · \(Format.duration(training.duration))\(sources > 1 ? " · aus \(sources) Quellen" : "")")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(Format.exertion(summary.exertion.exertion)).font(.title3.bold()).fontDesign(.rounded).monospacedDigit()
                Text("Beanspruchung").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .background(Color.cardFill, in: RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
    }
}

// MARK: Daylight

extension Color {
    static let daylight = Color(light: 0xE89A00, dark: 0xF5B83D)
    static let daylightTraining = Color(light: 0xF4C95D, dark: 0xC99A3E)
}

/// How the week's bars stack: the watch and all outdoor trainings, each as one layer.
private enum DaylightLayer: CaseIterable {
    case watch
    case training

    init(_ origin: DaylightOrigin) {
        switch origin {
        case .watch: self = .watch
        case .training: self = .training
        }
    }

    var label: String {
        switch self {
        case .watch: "Apple Watch"
        case .training: "Training im Freien"
        }
    }

    var color: Color {
        switch self {
        case .watch: .daylight
        case .training: .daylightTraining
        }
    }
}

extension DaylightOrigin {
    /// "Apple Watch", "Radfahren 14:10–15:42".
    var label: String {
        switch self {
        case .watch: "Apple Watch"
        case let .training(training): "\(training.sport.label) \(Format.time(training.start))–\(Format.time(training.end))"
        }
    }
}

/// The day's daylight against the daily daylight goal, the seven days through it stacked into watch and outdoor
/// trainings, and where the day's minutes came from.
struct DaylightCard: View {
    /// Oldest first; the last one is the day shown.
    let week: [DaylightDay]
    /// Minutes per day of the user's daily daylight goal.
    var goal: Double?

    var body: some View {
        if let day = week.last {
            Panel {
                HStack(alignment: .firstTextBaseline) {
                    Label("Tageslicht", systemImage: "sun.max.fill").font(.headline)
                        .labelStyle(DaylightLabelStyle())
                    Spacer()
                    if let goal { Text("Ziel \(minutes(goal))").font(.subheadline).foregroundStyle(.secondary) }
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(minutes(day.minutes))
                        .font(.title2.bold()).fontDesign(.rounded).monospacedDigit()
                    if let goal { goalStatus(day.minutes, goal: goal) }
                }
                chart
                breakdown(day)
                Text("Schnitt 7 Tage \(minutes(DaylightCalculator.average(week)))").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func goalStatus(_ value: Double, goal: Double) -> some View {
        if value >= goal {
            Label("erreicht", systemImage: "checkmark").font(.subheadline).foregroundStyle(.green)
        } else {
            Text("noch \(minutes(goal - value))").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var chart: some View {
        Chart {
            ForEach(week, id: \.day) { day in
                ForEach(DaylightLayer.allCases, id: \.self) { layer in
                    let value = minutes(of: layer, on: day)
                    if value > 0 {
                        BarMark(x: .value("Tag", Format.weekday(day.day, abbreviated: true)), y: .value("Minuten", value), width: .ratio(0.6))
                            .foregroundStyle(by: .value("Herkunft", layer.label))
                            .opacity(day.day == week.last?.day ? 1 : 0.6)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                }
            }
            if let goal {
                RuleMark(y: .value("Ziel", goal))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(.secondary)
            }
        }
        .chartForegroundStyleScale(domain: layers.map(\.label), range: layers.map(\.color))
        .chartLegend(layers.count > 1 ? .visible : .hidden)
        .chartLegend(position: .bottom, alignment: .leading)
        .chartXScale(domain: week.map { Format.weekday($0.day, abbreviated: true) })
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                AxisValueLabel { Text(value.as(Int.self).map { "\($0)" } ?? "") }
            }
        }
        .frame(height: layers.count > 1 ? 130 : 110)
        .accessibilityElement()
        .accessibilityLabel("Tageslicht der letzten sieben Tage")
        .accessibilityValue(week.map { "\(Format.weekday($0.day)) \(minutes($0.minutes))" }.joined(separator: ", "))
    }

    /// The layers that occur in the week, in a fixed order.
    private var layers: [DaylightLayer] {
        let used = Set(week.flatMap(\.parts).map { DaylightLayer($0.origin) })
        return DaylightLayer.allCases.filter(used.contains)
    }

    private func minutes(of layer: DaylightLayer, on day: DaylightDay) -> Double {
        day.parts.filter { DaylightLayer($0.origin) == layer }.map(\.minutes).reduce(0, +)
    }

    @ViewBuilder
    private func breakdown(_ day: DaylightDay) -> some View {
        if day.parts.isEmpty {
            Text("An diesem Tag kein Tageslicht erfasst.").font(.footnote).foregroundStyle(.secondary)
        } else {
            VStack(spacing: 0) {
                ForEach(day.parts, id: \.origin) { part in
                    Divider()
                    HStack {
                        Circle().fill(DaylightLayer(part.origin).color).frame(width: 8, height: 8)
                        Text(part.origin.label)
                        Spacer()
                        Text(minutes(part.minutes)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private func minutes(_ value: Double) -> String { "\(Int(value.rounded())) min" }
}

private struct DaylightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(Color.daylight)
            configuration.title
        }
    }
}
