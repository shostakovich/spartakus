import SwiftUI
import StrainCore

extension Color {
    static let strain = Color(red: 0.184, green: 0.482, blue: 0.965)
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
        case .low: .blue
        case .caution: .yellow
        case .high: .red
        case nil: .gray
        }
    }
}

struct RingView: View {
    let progress: Double
    let color: Color
    let value: String
    let title: String
    var caption: String?
    /// Small tag under the title, e.g. "Betablocker".
    var label: String?

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(color.opacity(0.18), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: max(0.001, min(1, progress)))
                    .stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut, value: progress)
                VStack(spacing: 0) {
                    Text(value).font(.title2.bold().monospacedDigit()).minimumScaleFactor(0.6)
                    if let caption { Text(caption).font(.caption2).foregroundStyle(.secondary) }
                }
                .padding(12)
            }
            .frame(width: 96, height: 96)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            if let label { PhaseLabel(text: label).padding(.top, -4) }
        }
        .frame(maxWidth: .infinity)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct MetricTile: View {
    let title: String
    let value: String
    var detail: String?
    var color: Color = .primary

    var body: some View {
        Card {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(color)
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
            .background(source.color.opacity(0.18), in: Capsule())
            .foregroundStyle(source.color)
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

    var color: Color {
        switch self {
        case .garminAPI, .garminViaHealthKit: .teal
        case .appleWatch: .pink
        case .whoopViaHealthKit: .yellow
        case .ouraAPI, .ouraViaHealthKit: .indigo
        case .otherHealthKit: .orange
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
    static func strain(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }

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
    /// Beta-blocker phases: bands, labels, banners.
    static let medication = Color.orange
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
            .foregroundStyle(Color.medication)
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
