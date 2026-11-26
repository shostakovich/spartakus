import SwiftUI
import StrainCore

struct MedicationSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var draft: PhaseDraft?

    private var phases: [MedicationPhase] { model.settings.metrics.medication.phases.sorted { $0.start > $1.start } }

    var body: some View {
        @Bindable var settings = model.settings
        let medication = $settings.metrics.medication
        Form {
            if phases.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "pills").font(.title).foregroundStyle(Color.medication)
                        Text("Keine Medikation eingetragen").font(.headline)
                        Text("Manche Medikamente, etwa Betablocker, senken den Puls. Trägst du sie hier ein, rechnet Spartakus Zonen, Strain und Recovery passend zu jeder Phase.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button("Medikation hinzufügen") { addPhase() }
                            .buttonStyle(.borderedProminent)
                            .padding(.top, 4)
                    }
                    .padding(.vertical, 6)
                } footer: {
                    Text("Ohne Eintrag rechnet die App wie bisher. Vergangene Tage ändern sich nur, wenn du eine Phase mit früherem Beginn einträgst.")
                }
            } else {
                Section {
                    ForEach(phases) { phase in
                        Button { draft = PhaseDraft(phase: phase, isNew: false) } label: { row(phase) }
                            .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { phases[$0].id }
                        Task { for id in ids { await model.deletePhase(id: id) } }
                    }
                    Button("Phase hinzufügen", systemImage: "plus") { addPhase() }
                } header: {
                    Text("Phasen")
                } footer: {
                    Text("Vor dem \(Format.date(phases.last!.start)): ohne Medikation. Jeder Wechsel startet eine eigene Grundlinie für Recovery und Ruhepuls. Bis \(model.settings.metrics.recovery.calibrationNights) Nächte beisammen sind, zeigt die App „Kalibrierung“ statt einer falschen Zahl.")
                }

                if phases.contains(where: \.isBetaBlocker) {
                    let weights = model.settings.metrics.medication.config.betaBlockerWeights
                    Section {
                        Toggle(isOn: medication.reduceRestingHeartRateWeight) {
                            Text("Ruhepuls weniger gewichten")
                            Text("HRV \(percent(weights.hrv)) · Schlaf \(percent(weights.sleep)) · Ruhepuls \(percent(weights.restingHeartRate))")
                        }
                        Toggle(isOn: medication.markVO2MaxAsEstimate) {
                            Text("VO₂max als Schätzung markieren")
                            Text("Grau statt Fitnesswert")
                        }
                    } header: {
                        Text("Unter Betablocker")
                    } footer: {
                        Text("Gilt nur in Phasen mit Betablocker. Die Pause rechnet wieder wie ohne Medikation.")
                    }
                }
            }

            Section {
                Toggle("Sprünge im Ruhepuls melden", isOn: medication.detectRestingHeartRateJumps)
            } header: {
                Text("Erkennung")
            } footer: {
                let config = model.settings.metrics.medication.config
                Text("Liegt der Ruhepuls \(config.jumpNights) Nächte in Folge mehr als \(Format.number(config.jumpThreshold)) bpm neben der Grundlinie, fragt die App, ob sich an der Medikation etwas geändert hat.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Medikation")
        .appliesMetricsChanges()
        .sheet(item: $draft) { draft in
            NavigationStack { PhaseEditorView(draft: draft) }
        }
    }

    private func row(_ phase: MedicationPhase) -> some View {
        let maxHR = model.phaseMaxHeartRates[phase.id]
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(phase.title).font(.body.weight(.semibold))
                Text([phase.rangeText, maxHR.map { "Max-HF \(Int($0.value.rounded())) (\($0.originLabel))" }].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if phase.id == model.currentPhase?.id { PhaseLabel(text: "aktiv") }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    private func addPhase() {
        let kind: MedicationKind = model.currentPhase?.isBetaBlocker == true ? .pause : .betaBlocker
        draft = PhaseDraft(phase: MedicationPhase(kind: kind, start: model.today,
                                                  maxHeartRateSource: kind == .betaBlocker ? .workouts : .formula), isNew: true)
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded())) %" }
}

struct PhaseEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var phase: MedicationPhase
    @State private var isRunning: Bool
    @State private var confirmDelete = false
    private let isNew: Bool
    private let fromJump: Bool

    init(draft: PhaseDraft) {
        _phase = State(initialValue: draft.phase)
        _isRunning = State(initialValue: draft.phase.end == nil)
        isNew = draft.isNew
        fromJump = draft.fromJump
    }

    /// Bounds as they would be with this draft saved.
    private var preview: HeartRateProfile {
        var settings = model.settings.metrics
        settings.medication.phases = settings.medication.phases.filter { $0.id != phase.id } + [saved]
        return MetricsEngine(settings: settings).heartRateProfile(nights: model.recentNights, asOf: phase.start, workoutPeaks: model.workoutPeaks)
    }

    private var saved: MedicationPhase {
        var result = phase
        result.end = isRunning ? nil : max(phase.end ?? model.today, phase.start)
        result.note = phase.note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        return result
    }

    var body: some View {
        let preview = preview
        Form {
            Section {
                Picker("Art", selection: $phase.kind) {
                    ForEach(MedicationKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Section {
                DatePicker("Beginn", selection: date(\.start), in: ...model.today.date, displayedComponents: .date)
                Toggle("Läuft noch", isOn: $isRunning)
                if !isRunning {
                    DatePicker("Ende", selection: endDate, in: phase.start.date...model.today.date, displayedComponents: .date)
                }
            } footer: {
                if fromJump { Text("Vorgeschlagen: die erste Nacht mit dem auffälligen Ruhepuls.") }
            }

            Section {
                OptionRow(title: "Aus Workouts schätzen", subtitle: workoutSubtitle(preview), isSelected: phase.maxHeartRateSource == .workouts,
                          select: { phase.maxHeartRateSource = .workouts }) {
                    if let value = preview.workoutMaxHeartRate { Text("\(Int(value))").monospacedDigit().foregroundStyle(.secondary) }
                }
                OptionRow(title: "Selbst eingeben", subtitle: "Etwa aus einem Belastungs-EKG unter Medikation",
                          isSelected: phase.maxHeartRateSource == .manual, select: { phase.maxHeartRateSource = .manual }) {
                    if phase.maxHeartRateSource == .manual {
                        TextField("bpm", value: $phase.maxHeartRate, format: .number)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 70)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                    }
                }
                OptionRow(title: "Formel",
                          subtitle: "208 − 0,7 × Alter = \(Int(preview.formulaMaxHeartRate)) bpm\(phase.kind == .betaBlocker ? " · unter Betablocker meist zu hoch" : "")",
                          isSelected: phase.maxHeartRateSource == .formula, select: { phase.maxHeartRateSource = .formula }) {
                    EmptyView()
                }
            } header: {
                Text("Max-HF in dieser Phase")
            } footer: {
                let config = model.settings.metrics.medication.config
                Text("Schätzung: ein hoher Minutenwert aus deinen Workouts dieser Phase, sobald es mindestens \(config.minimumWorkoutsForMaxHeartRate) sind.")
            }

            Section {
                TextField("Notiz, z. B. Wirkstoff und Dosis", text: Binding { phase.note ?? "" } set: { phase.note = $0 }, axis: .vertical)
            } header: {
                Text("Notiz")
            } footer: {
                Text("Ab dem Beginn baut die App neue Grundlinien auf. Tage ab dann werden neu berechnet, ältere bleiben wie sie sind.")
            }

            if !isNew {
                Section {
                    Button("Phase löschen", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(isNew ? "Neue Phase" : phase.kind.label)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Sichern") {
                    let phase = saved
                    dismiss()
                    Task { await model.save(phase: phase) }
                }
                .disabled(phase.maxHeartRateSource == .manual && (phase.maxHeartRate ?? 0) < 80)
            }
        }
        .confirmationDialog("Phase löschen?", isPresented: $confirmDelete) {
            Button("Löschen", role: .destructive) {
                let id = phase.id
                dismiss()
                Task { await model.deletePhase(id: id) }
            }
        } message: {
            Text("Die Tage der Phase werden danach wieder wie ohne Medikation berechnet.")
        }
    }

    private func workoutSubtitle(_ preview: HeartRateProfile) -> String {
        if preview.workoutMaxHeartRate != nil { return "Aus \(preview.workoutCount) Workouts dieser Phase" }
        let interim = preview.interimMaxHeartRate
        if case let .previousPhase(previous) = interim.origin {
            return "Bis genug Workouts da sind: \(Int(interim.value)) bpm aus der letzten Phase „\(previous.kind.label)“"
        }
        return "Bis genug Workouts da sind: Formel (\(Int(interim.value)) bpm)"
    }

    private func date(_ keyPath: WritableKeyPath<MedicationPhase, LocalDate>) -> Binding<Date> {
        Binding { phase[keyPath: keyPath].date } set: { phase[keyPath: keyPath] = LocalDate($0, in: .current) }
    }

    private var endDate: Binding<Date> {
        Binding { (phase.end ?? model.today).date } set: { phase.end = LocalDate($0, in: .current) }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
