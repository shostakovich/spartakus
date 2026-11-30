import SwiftUI
import SpartakusCore

extension Color {
    static let exertion = Color(red: 0.184, green: 0.482, blue: 0.965)
    static let sleep = Color(light: 0x7B5CF0, dark: 0x9D7BFF)

    static func recovery(_ zone: RecoveryZone?) -> Color {
        switch zone {
        case .green: .green
        case .yellow: .yellow
        case .red: .red
        case nil: .gray
        }
    }

    static func acwr(_ band: ACWRBand?) -> Color {
        switch band {
        case .sweetSpot: .green
        case .low: .unsure
        case .caution: .yellow
        case .high: .red
        case nil: .gray
        }
    }
}

/// The grid for `MetricTile`s: as many columns as fit, one column at accessibility text sizes so a value never
/// breaks between number and unit.
struct TileGrid<Content: View>: View {
    /// Two columns on a phone, four in the width of a detail page on the Mac or the iPad.
    var minimum: CGFloat = 130
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 280 : minimum), spacing: 12, alignment: .top)], spacing: 12) {
            content
        }
    }
}

/// A small tile with one value. `dot` is the colour the value has in a chart or ring next to it.
struct MetricTile: View {
    let title: String
    let value: String
    var detail: String?
    var dot: Color?
    var isMuted = false

    var body: some View {
        Panel(spacing: 4, cornerRadius: Corner.tile) {
            HStack(spacing: 6) {
                if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            Text(value).font(.title3.bold()).fontDesign(.rounded).monospacedDigit().foregroundStyle(isMuted ? .secondary : .primary)
            if let detail { Text(detail).font(.caption2).foregroundStyle(.secondary) }
        }
    }
}

struct SourceBadge: View {
    let source: DataSource

    var body: some View {
        Text(source.label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.07), in: Capsule())
    }
}

extension DataSource {
    var label: String {
        switch self {
        case .garminAPI: "Garmin"
        case .appleWatch: "Apple Watch"
        case .garminViaHealthKit: "Garmin via Health"
        case .whoopViaHealthKit: "Whoop via Health"
        case .ouraAPI: "Oura"
        case .ouraViaHealthKit: "Oura via Health"
        case .otherHealthKit: "Apple Health"
        }
    }

}

extension ActivityCategory {
    var label: String {
        switch self {
        case .running: "Laufen"
        case .cycling: "Radfahren"
        case .walking: "Gehen"
        case .hiking: "Wandern"
        case .swimming: "Schwimmen"
        case .rowing: "Rudern & Paddeln"
        case .strength: "Krafttraining"
        case .cardio: "Cardio"
        case .mobility: "Mobilität & Yoga"
        case .teamSport: "Teamsport"
        case .racketSport: "Rückschlagsport"
        case .winterSport: "Wintersport"
        case .other: "Workout"
        }
    }

    var symbol: String {
        switch self {
        case .running: "figure.run"
        case .cycling: "figure.outdoor.cycle"
        case .walking: "figure.walk"
        case .hiking: "figure.hiking"
        case .swimming: "figure.pool.swim"
        case .rowing: "figure.rower"
        case .strength: "figure.strengthtraining.traditional"
        case .cardio: "figure.highintensity.intervaltraining"
        case .mobility: "figure.yoga"
        case .teamSport: "figure.soccer"
        case .racketSport: "figure.tennis"
        case .winterSport: "figure.skiing.downhill"
        case .other: "figure.mixed.cardio"
        }
    }
}

extension TrainingSuggestion {
    var text: String {
        switch self {
        case let .zoneSession(minutes, zone): "~\(minutes) min Zone \(zone)"
        case let .activeRecovery(minutes): "~\(minutes) min lockere Bewegung (Zone 1)"
        case .rest: "Ruhetag – Erholung priorisieren"
        case .targetReached: "Tagesziel erreicht"
        }
    }
}

extension Course {
    var label: String {
        switch self {
        case .build: "Fitter werden"
        case .maintain: "Fitness halten"
        case .pause: "Ruhepause"
        }
    }
}

extension TrainingIntent {
    var label: String {
        switch self {
        case .push: "Belastung aufbauen"
        case .maintain: "Belastung halten"
        case .recover: "Erholen"
        }
    }
}

extension ACWRBand {
    var label: String {
        switch self {
        case .low: "Niedrig"
        case .sweetSpot: "Optimal"
        case .caution: "Vorsicht"
        case .high: "Hoch"
        }
    }
}

enum Format {
    /// Rounded down, so a shown number never names a level the day has not reached.
    static func exertion(_ value: Double) -> String { Int(value.rounded(.down)).formatted() }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? String(format: "%d:%02d h", minutes / 60, minutes % 60) : "\(minutes) min"
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    static func day(_ day: LocalDate) -> String {
        day.startDate(in: .current).formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    static func signed(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).sign(strategy: .always()))
    }
}

// MARK: Medication

extension Color {
    /// Medication phases: bands, labels, banners. A phase is context, not a verdict, so it is neutral and its
    /// bands are hatched; orange stays with "worse".
    static let medication = Color.unsure
}

extension MedicationKind {
    var label: String {
        switch self {
        case .betaBlocker: "Betablocker"
        case .pause: "Pause"
        case .other: "Andere"
        }
    }
}

extension MedicationPhase {
    var title: String { note.flatMap { $0.isEmpty ? nil : "\(kind.label) · \($0)" } ?? kind.label }

    /// "seit 1. Sep. 2026" or "1. Feb. – 31. Aug. 2026".
    var rangeText: String {
        guard let end else { return "seit \(Format.date(start))" }
        return "\(Format.date(start, year: start.year != end.year)) – \(Format.date(end))"
    }
}

extension MaxHeartRateEstimate {
    /// Short origin label for lists: "Workouts", "Formel", …
    var originLabel: String {
        switch origin {
        case .formula: "Formel"
        case .manual: "selbst eingegeben"
        case .workouts: "Workouts"
        case .previousPhase: "aus der letzten Phase"
        }
    }
}

struct PhaseLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.medication.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
    }
}

extension Format {
    static func date(_ day: LocalDate, year: Bool = true) -> String {
        let date = day.startDate(in: .current)
        return year ? date.formatted(.dateTime.day().month(.abbreviated).year()) : date.formatted(.dateTime.day().month(.abbreviated))
    }

    static func shortDay(_ day: LocalDate) -> String {
        day.startDate(in: .current).formatted(.dateTime.weekday(.abbreviated).day())
    }

    static func month(_ day: LocalDate) -> String {
        day.startDate(in: .current).formatted(.dateTime.month(.abbreviated))
    }

    static func number(_ value: Double, digits: Int = 0) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }

    static func relative(_ date: Date) -> String {
        date.formatted(.relative(presentation: .named))
    }
}

extension LocalDate {
    var date: Date { startDate(in: .current) }
}
