import SwiftUI
import StrainCore

/// Max HR source, resting HR and zones. In a medication phase the values belong to that phase,
/// otherwise to the profile.
struct HeartRateSettingsView: View {
    @Environment(AppModel.self) private var model

    private var hr: HeartRateProfile { model.heartRateProfile }
    private var phase: MedicationPhase? { hr.segment.phase }
    private var minimumWorkouts: Int { model.settings.metrics.medication.config.minimumWorkoutsForMaxHeartRate }

    var body: some View {
        Form {
            if let phase {
                Section {
                    NavigationLink { MedicationSettingsView() } label: {
                        LabeledContent("Gilt für", value: "\(phase.kind.label) \(phase.rangeText)")
                    }
                } footer: {
                    Text("Andere Phasen stellst du unter Medikation ein.")
                }
            }
            maxSection
            restingSection
            zonesSection
        }
        .formStyle(.grouped)
        .groupedOnPage()
        .navigationTitle("Herzfrequenz")
        .appliesMetricsChanges()
    }

    // MARK: Max HR

    private var maxSection: some View {
        let order: [MaxHeartRateSource] = phase == nil ? [.formula, .workouts, .manual] : [.workouts, .manual, .formula]
        return Section {
            ForEach(order, id: \.self) { source in
                OptionRow(title: title(source), subtitle: subtitle(source), isSelected: maxSource == source, select: { maxSource = source }) {
                    if source == .manual && maxSource == .manual {
                        TextField("bpm", value: manualMax, format: .number)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 70)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                    } else if let value = value(source) {
                        Text("\(Int(value.rounded()))").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Maximale Herzfrequenz")
        } footer: {
            Text(phase == nil ? "Bestimmt Zonen und Strain." : "Ändert sich der Wert, rechnet die App Strain und Last ab Phasenbeginn neu.")
        }
    }

    private func title(_ source: MaxHeartRateSource) -> String {
        switch source {
        case .formula: "Formel"
        case .workouts: "Aus Workouts"
        case .manual: "Selbst eingeben"
        }
    }

    private func subtitle(_ source: MaxHeartRateSource) -> String {
        let since = phase.map { " seit \(Format.date($0.start, year: false))" } ?? ""
        switch source {
        case .formula:
            return phase?.isBetaBlocker == true ? "Unter Betablocker meist zu hoch" : "208 − 0,7 × Alter"
        case .workouts:
            if hr.workoutMaxHeartRate != nil { return "Höchste Minutenwerte aus \(hr.workoutCount) Workouts\(since)" }
            let interim = hr.interimMaxHeartRate
            let bridge = if case .previousPhase = interim.origin { "\(Int(interim.value)) bpm aus der letzten Phase" } else { "Formel" }
            return "Erst \(hr.workoutCount) von \(minimumWorkouts) Workouts\(since) – bis dahin \(bridge)"
        case .manual:
            return phase == nil ? "Etwa aus einem Leistungstest" : "Etwa aus einem Belastungs-EKG unter Medikation"
        }
    }

    private func value(_ source: MaxHeartRateSource) -> Double? {
        switch source {
        case .formula: hr.formulaMaxHeartRate
        case .workouts: hr.workoutMaxHeartRate
        case .manual: phase?.maxHeartRate ?? (phase == nil ? model.settings.metrics.profile.maxHeartRateOverride : nil)
        }
    }

    private var maxSource: MaxHeartRateSource {
        get { phase?.maxHeartRateSource ?? model.settings.metrics.profile.maxHeartRateSource }
        nonmutating set {
            let current = hr.maxHeartRate.value.rounded()
            if let phase {
                updatePhase(phase.id) {
                    $0.maxHeartRateSource = newValue
                    if newValue == .manual && $0.maxHeartRate == nil { $0.maxHeartRate = current }
                }
            } else {
                model.settings.metrics.profile.maxHeartRateSource = newValue
                if newValue == .manual && model.settings.metrics.profile.maxHeartRateOverride == nil {
                    model.settings.metrics.profile.maxHeartRateOverride = current
                }
            }
        }
    }

    private var manualMax: Binding<Double?> {
        Binding {
            phase.map(\.maxHeartRate) ?? model.settings.metrics.profile.maxHeartRateOverride
        } set: { value in
            if let phase {
                updatePhase(phase.id) { $0.maxHeartRate = value }
            } else {
                model.settings.metrics.profile.maxHeartRateOverride = value
            }
        }
    }

    // MARK: Resting HR

    private var restingSection: some View {
        let isManual = manualResting.wrappedValue != nil
        return Section {
            OptionRow(title: phase == nil ? "Aus Nächten" : "Aus Nächten dieser Phase",
                      subtitle: phase.map { "Median der letzten 30 Nächte seit \(Format.date($0.start, year: false))" } ?? "Median der letzten 30 Nächte",
                      isSelected: !isManual, select: { manualResting.wrappedValue = nil }) {
                if let value = hr.nightBaselineResting {
                    Text("\(Int(value.rounded()))").monospacedDigit().foregroundStyle(.secondary)
                }
            }
            OptionRow(title: "Selbst eingeben", isSelected: isManual,
                      select: { if !isManual { manualResting.wrappedValue = hr.resting.rounded() } }) {
                if isManual {
                    TextField("bpm", value: manualResting, format: .number)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                }
            }
        } header: {
            Text("Ruhepuls")
        } footer: {
            Text(phase == nil ? "Untergrenze der Herzfrequenzreserve für TRIMP." : "Nächte vor dem Phasenbeginn zählen nicht mit.")
        }
    }

    private var manualResting: Binding<Double?> {
        Binding {
            phase.map(\.restingHeartRate) ?? model.settings.metrics.profile.restingHeartRateOverride
        } set: { value in
            if let phase {
                updatePhase(phase.id) { $0.restingHeartRate = value }
            } else {
                model.settings.metrics.profile.restingHeartRateOverride = value
            }
        }
    }

    // MARK: Zones

    private var zonesSection: some View {
        Section("Zonen · % der Max-HF") {
            ForEach(1...5, id: \.self) { zone in
                let range = hr.zones.range(of: zone)
                let lower = Int(HeartRateZones.lowerBounds[zone - 1] * 100)
                LabeledContent("Zone \(zone) · \(lower)–\(lower + 10) %", value: "\(Int(range.lowerBound.rounded()))–\(Int(range.upperBound.rounded()))")
                    .monospacedDigit()
            }
        }
    }

    private func updatePhase(_ id: UUID, _ change: (inout MedicationPhase) -> Void) {
        guard let index = model.settings.metrics.medication.phases.firstIndex(where: { $0.id == id }) else { return }
        change(&model.settings.metrics.medication.phases[index])
    }
}
