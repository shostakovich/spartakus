import Foundation
import StrainCore

/// German sentences built from the numbers, in one place.
enum Narrative {
    private struct Phrase {
        let headline: String
        let nominative: String
        let accusative: String
    }

    private static func phrase(_ component: RecoveryComponent, good: Bool) -> Phrase {
        switch (component, good) {
        case (.hrv, true): Phrase(headline: "Gute HRV", nominative: "die gute HRV", accusative: "die gute HRV")
        case (.hrv, false): Phrase(headline: "Niedrige HRV", nominative: "die niedrige HRV", accusative: "die niedrige HRV")
        case (.restingHeartRate, true): Phrase(headline: "Ruhiger Puls", nominative: "der ruhige Puls", accusative: "den ruhigen Puls")
        case (.restingHeartRate, false): Phrase(headline: "Erhöhter Ruhepuls", nominative: "der erhöhte Ruhepuls", accusative: "den erhöhten Ruhepuls")
        case (.sleep, true): Phrase(headline: "Genug Schlaf", nominative: "der lange Schlaf", accusative: "den langen Schlaf")
        case (.sleep, false): Phrase(headline: "Zu wenig Schlaf", nominative: "der kurze Schlaf", accusative: "den kurzen Schlaf")
        case (.temperature, _): Phrase(headline: "Erhöhte Temperatur", nominative: "die erhöhte Temperatur", accusative: "die erhöhte Temperatur")
        }
    }

    private static func strongest(_ breakdown: RecoveryBreakdown) -> (good: [RecoveryBreakdown.Part], bad: [RecoveryBreakdown.Part]) {
        let good = breakdown.parts.filter { $0.points >= 3 }.sorted { $0.points > $1.points }
        let bad = breakdown.parts.filter { $0.points <= -3 }.sorted { $0.points < $1.points }
        return (good, bad)
    }

    private static func lowerFirst(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }

    /// "Gute HRV, aber zu wenig Schlaf."
    static func headline(_ recovery: RecoveryResult) -> String {
        switch recovery {
        case .noData: return "Noch keine Nacht für heute."
        case .calibrating: return "Deine Grundlinie entsteht noch."
        case let .score(score):
            let (good, bad) = strongest(score.breakdown)
            if let first = good.first, let worst = bad.first {
                return "\(phrase(first.component, good: true).headline), aber \(lowerFirst(phrase(worst.component, good: false).headline))."
            }
            if !good.isEmpty {
                return good.prefix(2).map { phrase($0.component, good: true).headline }.enumerated()
                    .map { $0.offset == 0 ? $0.element : lowerFirst($0.element) }.joined(separator: " und ") + "."
            }
            if !bad.isEmpty {
                return bad.prefix(2).map { phrase($0.component, good: false).headline }.enumerated()
                    .map { $0.offset == 0 ? $0.element : lowerFirst($0.element) }.joined(separator: " und ") + "."
            }
            return "Alles im Bereich deiner Basis."
        }
    }

    /// "Von Normal 50 auf 58: die gute HRV gleicht den kurzen Schlaf aus."
    static func breakdownSentence(_ breakdown: RecoveryBreakdown) -> String {
        let (good, bad) = strongest(breakdown)
        let prefix = "Von Normal \(RecoveryBreakdown.normal) auf \(breakdown.total): "
        let up = breakdown.total >= RecoveryBreakdown.normal
        switch (good.first, bad.first) {
        case let (best?, worst?):
            let best = phrase(best.component, good: true), worst = phrase(worst.component, good: false)
            return prefix + (up ? "\(best.nominative) gleicht \(worst.accusative) aus." : "\(worst.nominative) wiegt schwerer als \(best.nominative).")
        case let (best?, nil): return prefix + "\(phrase(best.component, good: true).nominative) hebt sie."
        case let (nil, worst?): return prefix + "\(phrase(worst.component, good: false).nominative) drückt sie."
        default: return prefix + "alles im Normalbereich."
        }
    }

    static func componentName(_ component: RecoveryComponent) -> String {
        switch component {
        case .hrv: "HRV"
        case .restingHeartRate: "Ruhepuls"
        case .sleep: "Schlaf"
        case .temperature: "Temperatur"
        }
    }

    // MARK: Sleep

    static func sleepVersusNeed(slept: Double, need: Double) -> String {
        let delta = slept - need
        if abs(delta) < 5.0 / 60 { return "Du hast genau so viel geschlafen wie nötig." }
        return delta < 0 ? "Du hast \(Format.hm(-delta)) h weniger geschlafen als nötig." : "Du hast \(Format.hm(delta)) h mehr geschlafen als nötig."
    }

    /// "1:03 h unter Bedarf · Schuld 1:43 h"
    static func sleepLine(_ sleep: SleepSummary) -> String? {
        guard let slept = sleep.sleptHours else { return nil }
        let delta = slept - sleep.need.totalHours
        let first = abs(delta) < 5.0 / 60 ? "Bedarf erreicht" : delta < 0 ? "\(Format.hm(-delta)) h unter Bedarf" : "\(Format.hm(delta)) h über Bedarf"
        return sleep.debtHours >= 5.0 / 60 ? "\(first) · Schuld \(Format.hm(sleep.debtHours)) h" : "\(first) · keine Schuld"
    }

    static func debtPlan(_ sleep: SleepSummary) -> String {
        if sleep.debtHours < 5.0 / 60 { return "Keine Schlafschuld." }
        guard let nights = sleep.nightsToHalveDebt else { return "Mit vollem Bedarf baust du sie Nacht für Nacht ab." }
        return nights == 1 ? "Nach Plan in einer Nacht halbiert." : "Nach Plan in \(nights) Nächten halbiert."
    }

    /// "34 min später" / "wie üblich" / "20 min früher".
    static func delta(_ minutes: Double) -> String {
        let rounded = Int(minutes.rounded())
        if abs(rounded) < 15 { return "wie üblich" }
        let amount = abs(rounded) >= 60 ? "\(Format.hm(Double(abs(rounded)) / 60)) h" : "\(abs(rounded)) min"
        return rounded > 0 ? "\(amount) später" : "\(amount) früher"
    }

    static func regularity(_ regularity: SleepRegularity) -> String {
        let text = delta(regularity.startDeltaMinutes)
        return text == "wie üblich" ? "Gestern zur üblichen Zeit eingeschlafen." : "Gestern \(text) eingeschlafen als üblich."
    }

    static func nadir(_ nadir: NightNadir) -> String {
        let after = Format.hm(nadir.minutesAfterSleepStart / 60)
        return nadir.isLate
            ? "Dein Puls kam erst nach \(after) h Schlaf zur Ruhe – gut wäre die erste Nachthälfte."
            : "Dein Puls kam nach \(after) h Schlaf zur Ruhe, in der ersten Nachthälfte. So soll es sein."
    }

    // MARK: Journal

    static func autoTagName(_ tag: AutoTag) -> String {
        switch tag {
        case .highStrain: "Hoher Strain"
        case .lateWorkout: "Spätes Training"
        case .restDay: "Ruhetag"
        case .strength: "Krafttraining"
        case .longWorkout: "Langes Training"
        case .lateBedtime: "Spät ins Bett"
        case .yoga: "Yoga"
        case .meditation: "Meditation"
        }
    }

    static func evidence(_ evidence: AutoTagEvidence) -> String {
        switch evidence {
        case let .strain(strain): "Strain \(Format.strain(strain)) · ab 14"
        case let .lateWorkout(category, end, hours):
            "\(category.label) bis \(Format.clock(end)) · \(hours >= 1 ? "\(Int(hours.rounded())) h" : "\(Int((hours * 60).rounded())) min") vor dem Schlaf"
        case let .restDay(strain): "Strain \(Format.strain(strain)) · kein Training"
        case let .strength(minutes): "\(Int(minutes.rounded())) min"
        case let .longWorkout(category, minutes): "\(category.label) · \(Format.hoursOrMinutes(minutes / 60))"
        case let .lateBedtime(start, later): "Eingeschlafen \(Format.clock(start)) · \(Int(later.rounded())) min später als üblich"
        case let .yoga(minutes): "\(Int(minutes.rounded())) min Mobilität & Yoga"
        case let .meditation(minutes): "\(Int(minutes.rounded())) min Achtsamkeit · Apple Health"
        }
    }

    static func tagName(_ key: TagKey, journal: Journal) -> String {
        switch key {
        case let .manual(id): journal.tag(id: id)?.name ?? "Tag"
        case let .auto(tag): autoTagName(tag)
        }
    }

    static func names(_ keys: [TagKey], journal: Journal) -> String {
        ListFormatter.localizedString(byJoining: keys.map { tagName($0, journal: journal) })
    }
}

extension ImpactMetric {
    var label: String {
        switch self {
        case .recovery: "Recovery"
        case .hrv: "HRV"
        case .restingHeartRate: "Ruhepuls"
        case .sleepDuration: "Schlaf"
        case .nadirTime: "Tiefpunkt"
        }
    }

    var higherIsBetter: Bool {
        switch self {
        case .recovery, .hrv, .sleepDuration: true
        case .restingHeartRate, .nadirTime: false
        }
    }

    /// Unit-aware signed difference: "−9", "−6 ms", "+4 bpm", "−22 min", "+1:35 h".
    func signed(_ value: Double, unit: Bool = false) -> String {
        switch self {
        case .recovery: Format.signedInt(value)
        case .hrv: Format.signedInt(value) + (unit ? " ms" : "")
        case .restingHeartRate: Format.signedInt(value) + (unit ? " bpm" : "")
        case .sleepDuration: Format.signedInt(value) + (unit ? " min" : "")
        case .nadirTime: abs(value) >= 60 ? Format.signedHM(value / 60) + (unit ? " h" : "") : Format.signedInt(value) + (unit ? " min" : "")
        }
    }

    /// A mean value: "52 %", "38 ms", "54 bpm", "6:48 h", "04:10".
    func value(_ value: Double) -> String {
        switch self {
        case .recovery: "\(Int(value.rounded())) %"
        case .hrv: "\(Int(value.rounded())) ms"
        case .restingHeartRate: "\(Int(value.rounded())) bpm"
        case .sleepDuration: "\(Format.hm(value / 60)) h"
        case .nadirTime: Format.clock(minutes: value)
        }
    }

    /// Sentence above the rows: "Recovery am Morgen danach, verglichen mit Tagen ohne:".
    var comparisonTitle: String {
        switch self {
        case .recovery: "Recovery am Morgen danach, verglichen mit Tagen ohne:"
        case .hrv: "HRV in der Nacht danach, verglichen mit Tagen ohne:"
        case .restingHeartRate: "Ruhepuls in der Nacht danach, verglichen mit Tagen ohne:"
        case .sleepDuration: "Schlafdauer in der Nacht danach, in Minuten:"
        case .nadirTime: "Tiefpunkt in der Nacht danach, in Minuten:"
        }
    }
}
