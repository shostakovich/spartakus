import Foundation
import SpartakusCore

/// German sentences built from the numbers, in one place.
enum Narrative {
    private static func phrase(_ contributor: RecoveryContributor, good: Bool) -> String {
        switch (contributor, good) {
        case (.hrvBalance, true): "Ausgeglichene HRV"
        case (.hrvBalance, false): "HRV seit Tagen unter deinem Bereich"
        case (.restingHeartRate, true): "Ruhiger Puls"
        case (.restingHeartRate, false): "Erhöhter Ruhepuls"
        case (.hrvLastNight, true): "Gute HRV"
        case (.hrvLastNight, false): "Niedrige HRV"
        case (.temperature, true): "Normale Temperatur"
        case (.temperature, false): "Abweichende Temperatur"
        case (.respiratoryRate, true): "Ruhiger Atem"
        case (.respiratoryRate, false): "Erhöhte Atemfrequenz"
        case (.oxygenSaturation, true): "Guter Blutsauerstoff"
        case (.oxygenSaturation, false): "Niedriger Blutsauerstoff"
        case (.sleep, true): "Genug Schlaf"
        case (.sleep, false): "Zu wenig Schlaf"
        case (.sleepBalance, true): "Keine Schlafschuld"
        case (.sleepBalance, false): "Schlafschuld"
        case (.sleepRegularity, true): "Regelmäßige Schlafzeiten"
        case (.sleepRegularity, false): "Unregelmäßige Schlafzeiten"
        case (.previousDayActivity, true): "Ruhiger Vortag"
        case (.previousDayActivity, false): "Harter Vortag"
        case (.activityBalance, true): "Ausgewogene Belastung"
        case (.activityBalance, false): "Belastung stark gestiegen"
        }
    }

    /// The phrase for a problem after "…, aber": lower case, unless it starts with a noun.
    private static func midSentence(_ contributor: RecoveryContributor) -> String {
        let text = phrase(contributor, good: false)
        switch contributor {
        case .hrvBalance, .sleepBalance, .activityBalance: return text
        default: return text.prefix(1).lowercased() + text.dropFirst()
        }
    }

    /// "Ausgeglichene HRV, aber erhöhter Ruhepuls." A limit gets its own sentence.
    static func headline(_ recovery: RecoveryResult) -> String {
        switch recovery {
        case .noData: return "Noch keine Nacht für heute."
        case .calibrating: return "Deine Grundlinie entsteht noch."
        case let .score(score):
            switch score.limit {
            case .vitals?: return "Mehrere Vitalwerte auffällig – heute Tempo raus."
            case let .acute(contributor, _)?: return "\(phrase(contributor, good: false)) – heute Tempo raus."
            case nil: break
            }
            // Best: a strong contributor that carries weight; worst: the largest deduction worth mentioning.
            let best = score.contributors.filter { $0.score >= 85 && $0.weight >= 0.1 }.max { $0.weight < $1.weight }
            let worst = score.byDeduction.first { $0.deduction >= 3 && $0.score < 85 }
            switch (best, worst) {
            case let (best?, worst?):
                return "\(phrase(best.contributor, good: true)), aber \(midSentence(worst.contributor))."
            case let (best?, nil): return "\(phrase(best.contributor, good: true)), alles nah an deiner Grundlinie."
            case let (nil, worst?): return "\(phrase(worst.contributor, good: false))."
            default: return "Alles nah an deiner Grundlinie."
            }
        }
    }

    /// The Igel's line on Heute: a trainer with humour who likes a good night as much as a hard session.
    static func igelLine(_ moment: IgelMoment) -> String {
        switch moment {
        case .warmUp: "Ich wärme mich kurz auf."
        case .welcome: "Noch keine Nacht da. Erst schlafen, dann reden wir."
        case .noNightYet: "Deine Nacht ist noch unterwegs. Ich warte so lange."
        case .calibrating: "Ich lerne dich noch kennen. Zahlen gibt es bald."
        case .bedtime(isPast: false): "Stirnband ab. Gleich ist Winterschlaf."
        case .bedtime(isPast: true): "Jetzt aber ab in den Bau."
        case .enough: "Genug für heute. Stirnband ab, Füße hoch."
        case .leaves: "Heute wie im November: Laub drüber und Ruhe."
        case .goalReached: "Ziel erreicht. Den Rest des Tages rollen wir uns ein."
        case .restDay: "Die Woche war hart genug. Heute locker."
        case .halfPower: "Halbe Kraft heute. Ein Spaziergang zählt auch."
        case let .greatNight(hours): "\(Format.hm(hours)) h geschlafen. Fast schon Winterschlaf. Heute darfst du ran."
        case .ready: "Gut erholt. Raus aus dem Bau, heute geht was."
        }
    }

    // MARK: Problems

    /// What happened and what to do about it, in plain words. The raw text stays in the details.
    static func problem(_ kind: Problem.Kind) -> (title: String, advice: String) {
        switch kind {
        case .offline: ("Keine Verbindung zum Internet.", "Sobald du wieder online bist, hole ich alles nach.")
        case .iCloudAccount: ("Auf diesem Gerät ist kein iCloud-Account angemeldet.", "Melde dich in den Systemeinstellungen bei iCloud an.")
        case .iCloud: ("iCloud hat nicht geantwortet.", "Ich versuche es beim nächsten Sync wieder.")
        case .healthAccess: ("Spartakus darf Apple Health nicht lesen.", "Erlaube den Zugriff in den Einstellungen unter Health → Datenzugriff & Geräte.")
        case .health: ("Apple Health ist gerade nicht erreichbar.", "Entsperre das iPhone und versuche es noch einmal.")
        case .ouraSetup: ("Für Oura fehlt die Client-ID.", "Trage sie unter Einstellungen → Oura ein.")
        case .ouraReconnect: ("Die Verbindung zu Oura ist abgelaufen.", "Verbinde Oura in den Einstellungen neu.")
        case .ouraDenied: ("Oura hat den Zugriff nicht freigegeben.", "Verbinde noch einmal und erlaube den Zugriff.")
        case .oura: ("Die Anmeldung bei Oura hat nicht geklappt.", "Versuche es noch einmal.")
        case .newerVersion: ("Diese Daten stammen von einer neueren Version von Spartakus.", "Aktualisiere die App auf diesem Gerät.")
        case .unknown: ("Da ist etwas schiefgegangen.", "Versuche es noch einmal.")
        }
    }

    /// The name of a source of background failures (an importer's id, `push`, `icloud`, `local`).
    static func sourceName(_ id: String) -> String {
        if id.hasSuffix(".history") { return "\(sourceName(String(id.dropLast(8)))) · ältere Daten" }
        return switch id {
        case "healthkit": "Apple Health"
        case "oura": "Oura"
        case "garmin": "Garmin"
        case "icloud": "iCloud"
        case "push": "iCloud-Mitteilungen"
        case "local": "Berechnung"
        case "migration": "Alte Daten übernehmen"
        default: id
        }
    }

    static func contributorName(_ contributor: RecoveryContributor) -> String {
        switch contributor {
        case .hrvBalance: "HRV-Status"
        case .restingHeartRate: "Ruhepuls"
        case .hrvLastNight: "HRV letzte Nacht"
        case .temperature: "Körpertemperatur"
        case .respiratoryRate: "Atemfrequenz"
        case .oxygenSaturation: "Blutsauerstoff"
        case .sleep: "Schlaf letzte Nacht"
        case .sleepBalance: "Schlafbalance"
        case .sleepRegularity: "Schlafzeitenkonstanz"
        case .previousDayActivity: "Aktivität vom Vortag"
        case .activityBalance: "Aktivitätsbalance"
        }
    }

    static func groupName(_ group: RecoveryContributor.Group) -> String {
        switch group {
        case .body: "Körper"
        case .sleep: "Schlaf"
        case .activity: "Aktivität"
        }
    }

    static func levelName(_ level: ContributorLevel) -> String {
        switch level {
        case .optimal: "Optimal"
        case .good: "Gut"
        case .fair: "Mäßig"
        case .payAttention: "Achtung"
        }
    }

    /// The contributor's own value, short: "43 bpm", "7:58 h", "1:00 h Schuld", "±22 min", "Beanspruchung 68".
    static func contributorValue(_ score: RecoveryContributorScore) -> String {
        switch score.contributor {
        case .hrvBalance, .hrvLastNight: "\(Int(score.value.rounded())) ms"
        case .restingHeartRate: "\(Int(score.value.rounded())) bpm"
        case .temperature: "\(Format.minus(Format.signed(score.value, digits: 2))) °C"
        case .respiratoryRate: "\(Format.number(score.value, digits: 1)) /min"
        case .oxygenSaturation: "\(Format.number(score.value, digits: 1)) %"
        case .sleep: "\(Format.hm(score.value)) h"
        case .sleepBalance: score.value < 5.0 / 60 ? "keine Schuld" : "\(Format.hm(score.value)) h Schuld"
        case .sleepRegularity: "±\(Int(score.value.rounded())) min"
        case .previousDayActivity: "Beanspruchung \(Format.exertion(score.value))"
        case .activityBalance: "Verhältnis \(Format.number(score.value, digits: 2))"
        }
    }

    /// What the value was compared with: "Grundlinie 41 bpm", "Bedarf 8:05 h", "üblich 9,8".
    static func contributorReference(_ score: RecoveryContributorScore) -> String? {
        guard let reference = score.reference else {
            return switch score.contributor {
            case .sleepBalance: "letzte 14 Nächte"
            case .sleepRegularity: "letzte 7 Nächte"
            case .activityBalance: "7 gegen 28 Tage"
            default: nil
            }
        }
        return switch score.contributor {
        case .hrvBalance: "7 Nächte · Grundlinie \(Int(reference.rounded())) ms"
        case .hrvLastNight: "Grundlinie \(Int(reference.rounded())) ms"
        case .restingHeartRate: "Grundlinie \(Int(reference.rounded())) bpm"
        case .temperature: "zur Grundlinie"
        case .respiratoryRate: "Grundlinie \(Format.number(reference, digits: 1)) /min"
        case .oxygenSaturation: "Grundlinie \(Format.number(reference, digits: 1)) %"
        case .sleep: "Bedarf \(Format.hm(reference)) h"
        case .previousDayActivity: "üblich \(Format.exertion(reference))"
        default: nil
        }
    }

    static func vitalName(_ vital: NightVital) -> String {
        switch vital {
        case .heartRate: "Herzfrequenz"
        case .respiratoryRate: "Atemfrequenz"
        case .temperature: "Temperatur"
        case .oxygenSaturation: "Blutsauerstoff"
        case .hrv: "HRV"
        }
    }

    static func vitalValue(_ reading: NightVitalReading) -> String {
        switch reading.vital {
        case .heartRate: "\(Int(reading.value.rounded())) bpm"
        case .respiratoryRate: "\(Format.number(reading.value, digits: 1)) /min"
        case .temperature: "\(Format.minus(Format.signed(reading.value, digits: 2))) °C"
        case .oxygenSaturation: "\(Int(reading.value.rounded())) %"
        case .hrv: "\(Int(reading.value.rounded())) ms"
        }
    }

    static func vitalsStatus(_ vitals: NightVitals) -> String {
        switch vitals.status {
        case .normal: "Normal"
        case .single: "1 Wert auffällig"
        case .unusual: "\(vitals.harmfulCount) Werte auffällig"
        }
    }

    static func vitalsSentence(_ vitals: NightVitals) -> String {
        switch vitals.status {
        case .normal:
            return "Alle Messwerte liegen in deinem normalen Bereich."
        case .single, .unusual:
            let names = NightVital.allCases.filter { vitals.readings[$0]?.isHarmful == true }.map(vitalName)
            return "\(ListFormatter.localizedString(byJoining: names)) außerhalb deines Bereichs."
        }
    }

    static func hrvStatusName(_ state: HRVStatus.State) -> String {
        switch state {
        case .balanced: "Ausgeglichen"
        case .unbalancedHigh: "Über dem Bereich"
        case .unbalancedLow: "Unter dem Bereich"
        case .low: "Niedrig"
        }
    }

    static func hrvStatusSentence(_ status: HRVStatus) -> String {
        let mean = Int(status.meanMs.rounded()), lower = Int(status.lowerMs.rounded()), upper = Int(status.upperMs.rounded())
        return switch status.state {
        case .balanced: "Dein 7-Nächte-Schnitt von \(mean) ms liegt in deinem Bereich (\(lower)–\(upper) ms)."
        case .unbalancedHigh: "Dein 7-Nächte-Schnitt von \(mean) ms liegt über deinem Bereich (\(lower)–\(upper) ms). Kann gute Anpassung sein oder eine Überlastung ankündigen."
        case .unbalancedLow: "Dein 7-Nächte-Schnitt von \(mean) ms liegt unter deinem Bereich (\(lower)–\(upper) ms). Seit ein paar Tagen ist etwas anders."
        case .low: "Dein 7-Nächte-Schnitt von \(mean) ms liegt deutlich unter deinem Bereich (\(lower)–\(upper) ms). Mehrere Nächte in Folge – Zeit für Erholung."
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
        guard let slept = sleep.totalSleptHours else { return nil }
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
        case .highExertion: "Hohe Beanspruchung"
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
        case let .exertion(exertion): "Beanspruchung \(Format.exertion(exertion)) · ab \(Format.exertion(AutoTagConfig().highExertion))"
        case let .lateWorkout(category, end, hours):
            "\(category.label) bis \(Format.clock(end)) · \(hours >= 1 ? "\(Int(hours.rounded())) h" : "\(Int((hours * 60).rounded())) min") vor dem Schlaf"
        case let .restDay(exertion): "Beanspruchung \(Format.exertion(exertion)) · kein Training"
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
        case .recovery: "Tagesform"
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

    /// Sentence above the rows: "Tagesform am Morgen danach, verglichen mit Tagen ohne:".
    var comparisonTitle: String {
        switch self {
        case .recovery: "Tagesform am Morgen danach, verglichen mit Tagen ohne:"
        case .hrv: "HRV in der Nacht danach, verglichen mit Tagen ohne:"
        case .restingHeartRate: "Ruhepuls in der Nacht danach, verglichen mit Tagen ohne:"
        case .sleepDuration: "Schlafdauer in der Nacht danach, in Minuten:"
        case .nadirTime: "Tiefpunkt in der Nacht danach, in Minuten:"
        }
    }
}
