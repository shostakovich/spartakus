import SwiftUI
import SpartakusCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let settings = model.settings
        let profile = settings.metrics.profile
        Form {
            Section {
                NavigationLink { ProfileSettingsView() } label: {
                    LabeledContent("Profil", value: (["\(profile.age) Jahre"] + (profile.sex == .unspecified ? [] : [profile.sex.shortLabel]) + ["\(profile.sleepNeedHours.formatted()) h Schlaf"]).joined(separator: " · "))
                }
                NavigationLink { HeartRateSettingsView() } label: {
                    LabeledContent("Herzfrequenz", value: "Max-HF \(Int(model.heartRateProfile.maxHeartRate.value.rounded()))")
                }
                NavigationLink { MedicationSettingsView() } label: {
                    LabeledContent("Medikation", value: medicationSummary)
                }
            } header: {
                Text("Ich")
            } footer: {
                Text(settings.metrics.medication.phases.isEmpty
                     ? "Daraus rechnet Spartakus Zonen, Beanspruchung und Tagesform."
                     : "Daraus rechnet Spartakus Zonen, Beanspruchung und Tagesform. Herzfrequenz-Werte gelten jeweils für die aktuelle Medikationsphase.")
            }

            Section {
                if settings.deviceRole == .source {
                    NavigationLink { HealthSettingsView() } label: {
                        LabeledContent("Apple Health", value: healthStatus)
                    }
                    NavigationLink { OuraSettingsView() } label: {
                        LabeledContent("Oura", value: model.isOuraConnected ? "Verbunden" : "Nicht verbunden")
                    }
                }
                NavigationLink { PrioritySettingsView() } label: {
                    Text("Quellen-Priorität")
                }
            } header: {
                Text("Datenquellen")
            } footer: {
                Text(settings.deviceRole == .source
                     ? "Bei Duplikaten gewinnt die oberste Quelle."
                     : "Apple Health und Oura liest die Datenquelle (meist dein iPhone). Bei Duplikaten gewinnt die oberste Quelle.")
            }

            Section("Geräte & Sync") {
                NavigationLink { CloudSettingsView() } label: {
                    LabeledContent("iCloud", value: settings.deviceRole == .source ? "Datenquelle" : "Empfänger")
                }
                NavigationLink { SyncSettingsView() } label: {
                    LabeledContent("Synchronisierung", value: model.isSyncing ? "läuft …" : !model.syncFailures.isEmpty ? "mit Problemen" : (model.lastSync.map(Format.relative) ?? "–"))
                }
            }

            TrainingExportSection()
        }
        .formStyle(.grouped)
        .groupedOnPage()
        .navigationTitle("Einstellungen")
        .appliesMetricsChanges()
    }

    private var medicationSummary: String {
        if let phase = model.currentPhase { return phase.kind.label }
        return model.settings.metrics.medication.phases.isEmpty ? "Keine" : "Keine aktive Phase"
    }

    private var healthStatus: String {
        guard model.isHealthKitAvailable else { return "Nicht verfügbar" }
        return model.healthNeedsAuthorization ? "Zugriff anfragen" : "Verbunden"
    }
}

extension BiologicalSex {
    var shortLabel: String {
        switch self {
        case .female: "weiblich"
        case .male: "männlich"
        case .unspecified: "keine Angabe"
        }
    }
}

/// Applies changed metrics settings a second after the last edit, and right away when the page closes.
private struct AppliesMetricsChanges: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .task(id: model.settings.metrics) {
                guard model.appliedMetrics != model.settings.metrics else { return }
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                await model.metricsChanged()
            }
            .onDisappear { Task { await model.metricsChanged() } }
    }
}

extension View {
    func appliesMetricsChanges() -> some View { modifier(AppliesMetricsChanges()) }
}

// MARK: Ich

struct ProfileSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        let profile = $settings.metrics.profile
        Form {
            Section {
                Stepper("Alter: \(model.settings.metrics.profile.age)", value: profile.age, in: 12...100)
                Picker("Geschlecht (TRIMP-Faktor)", selection: profile.sex) {
                    Text("Weiblich").tag(BiologicalSex.female)
                    Text("Männlich").tag(BiologicalSex.male)
                    Text("Keine Angabe").tag(BiologicalSex.unspecified)
                }
                Stepper("Schlafbedarf: \(model.settings.metrics.profile.sleepNeedHours.formatted()) h", value: profile.sleepNeedHours, in: 5...11, step: 0.25)
            } footer: {
                Text("Das Alter bestimmt die Formel-Max-HF (208 − 0,7 × Alter), der Schlafbedarf den Schlaf-Anteil der Tagesform.")
            }
        }
        .formStyle(.grouped)
        .groupedOnPage()
        .navigationTitle("Profil")
        .appliesMetricsChanges()
    }
}

// MARK: Datenquellen

struct HealthSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                if model.isHealthKitAvailable {
                    if model.healthNeedsAuthorization {
                        Text("Spartakus liest neue Werte (Trainingsrouten, Tageslicht). Dafür braucht es einmal deine Zustimmung.")
                            .font(.callout)
                    }
                    Button("Health-Zugriff anfragen") { Task { await model.requestHealthAccess() } }
                } else {
                    Text("Apple Health ist auf diesem Gerät nicht verfügbar.").foregroundStyle(.secondary)
                }
            } footer: {
                Text("Gelesen werden Herzfrequenz, Ruhepuls, HRV, Schlaf, Atemfrequenz, Blutsauerstoff, Workouts mit ihren Routen, Aktivenergie, Puls beim Gehen, Erholungspuls, VO₂max, Achtsamkeit und Zeit im Tageslicht. Berechtigungen änderst du in der Health-App.")
            }
        }
        .formStyle(.grouped)
        .groupedOnPage()
        .navigationTitle("Apple Health")
    }
}

struct OuraSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var clientSecret = ""
    @State private var confirmDisconnect = false

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                if model.isOuraConnected {
                    LabeledContent("Status", value: "Verbunden")
                    if let expiry = model.ouraTokenExpiry {
                        LabeledContent("Token gültig bis", value: expiry.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button("Oura trennen", role: .destructive) { confirmDisconnect = true }
                } else {
                    TextField("Client-ID", text: $settings.ouraClientID)
                        .autocorrectionDisabled()
                    SecureField("Client-Secret (optional)", text: $clientSecret)
                        .onChange(of: clientSecret) { model.settings.ouraClientSecret = clientSecret }
                    Button("Mit Oura verbinden") { Task { await model.connectOura() } }
                        .disabled(model.settings.ouraClientID.isEmpty)
                }
            } footer: {
                Text("Redirect-URI der Oura-App: spartakus://oauth/oura. Ohne Client-Secret wird der Client-Flow genutzt (Token 30 Tage gültig, danach neu verbinden). Mit Secret: Code-Flow mit PKCE und automatischer Erneuerung. Wer vor dem Blutsauerstoff verbunden hat, verbindet einmal neu, damit Oura SpO₂ freigibt.")
            }
        }
        .formStyle(.grouped)
        .groupedOnPage()
        .navigationTitle("Oura")
        .onAppear { clientSecret = model.settings.ouraClientSecret }
        .confirmationDialog("Oura trennen?", isPresented: $confirmDisconnect) {
            Button("Trennen, Daten behalten") { Task { await model.disconnectOura(deleteData: false) } }
            Button("Trennen und Oura-Daten löschen", role: .destructive) { Task { await model.disconnectOura(deleteData: true) } }
        }
    }
}

struct PrioritySettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                PriorityList(title: "Workouts & Herzfrequenz", order: $settings.metrics.workoutPriority.order)
                PriorityList(title: "Schlaf & HRV", order: $settings.metrics.nightlyPriority.order)
            } footer: {
                Text("Bei Duplikaten gewinnt die oberste Quelle. Herzfrequenz pro Minute stammt immer nur aus einer Quelle.")
            }
        }
        .formStyle(.grouped)
        .groupedOnPage()
        .navigationTitle("Quellen-Priorität")
        .appliesMetricsChanges()
    }
}

// MARK: Geräte & Sync

struct CloudSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                Picker("Rolle dieses Geräts", selection: $settings.deviceRole) {
                    Text("Datenquelle").tag(DeviceRole.source)
                    Text("Empfänger").tag(DeviceRole.receiver)
                }
                .onChange(of: model.settings.deviceRole) { Task { await model.sync() } }
                if model.settings.deviceRole == .source, let upload = model.lastUpload {
                    LabeledContent("Zuletzt hochgeladen", value: "\(upload.days) Tage · \(upload.date.formatted(date: .omitted, time: .shortened))")
                }
            } footer: {
                Text(model.settings.deviceRole == .source
                     ? "Dieses Gerät liest Apple Health und Oura und lädt die Daten pro Tag in deine private iCloud. Mac und iPad übernehmen sie von dort."
                     : "Dieses Gerät übernimmt alle Daten aus deiner iCloud, so wie die Datenquelle (meist dein iPhone) sie zuletzt hochgeladen hat. Einstellungen, Medikationsphasen und manuelle Zusammenführungen werden zwischen allen Geräten abgeglichen.")
            }
        }
        .formStyle(.grouped)
        .groupedOnPage()
        .navigationTitle("iCloud")
    }
}

/// One source that failed in the background: what happened, what to do, and the raw text one tap away.
private struct SyncFailureRow: View {
    let source: String
    let problem: Problem

    var body: some View {
        let text = Narrative.problem(problem.kind)
        VStack(alignment: .leading, spacing: 6) {
            Label { Text(Narrative.sourceName(source)) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.harmText) }
                .font(.subheadline.weight(.semibold))
            Text("\(text.title) \(text.advice)").font(.subheadline).foregroundStyle(.secondary)
            ProblemDetails(problem: problem)
        }
        .padding(.vertical, 4)
    }
}

struct SyncSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                Button(model.isSyncing ? "Synchronisiere …" : "Jetzt synchronisieren") { Task { await model.sync() } }
                    .disabled(model.isSyncing)
                Button("Komplett neu synchronisieren") { Task { await model.sync(full: true) } }
                    .disabled(model.isSyncing)
                if let lastSync = model.lastSync {
                    LabeledContent("Letzte Synchronisierung", value: lastSync.formatted(date: .abbreviated, time: .shortened))
                }
                if model.settings.deviceRole == .source {
                    LabeledContent("Historie", value: historyText)
                }
                ForEach(model.syncFailures.sorted { $0.key < $1.key }, id: \.key) { failure in
                    SyncFailureRow(source: failure.key, problem: failure.value)
                }
            } footer: {
                if model.settings.deviceRole == .source {
                    Text("Zuerst kommt, was Heute braucht. Ältere Nächte und Trainings (bis 10 Jahre zurück) und der erste große iCloud-Upload folgen in Etappen, wenn die App offen ist oder nachts am Ladekabel im Hintergrund. Neue Workouts und Nächte meldet Apple Health auch bei geschlossener App.")
                } else {
                    Text("Neue Tage vom iPhone kommen per Push, solange die App läuft, auch im Hintergrund.")
                }
            }
            Section {
                NavigationLink { SyncLogView() } label: {
                    LabeledContent("Protokoll", value: "\(SyncLabels.runs(model.traceLog.runs(since: .now.addingTimeInterval(-86_400)).count)) in 24 h")
                }
                NavigationLink { SyncMeasurementsView() } label: { Text("Messwerte") }
            } footer: {
                Text("Was die Synchronisierung auf diesem Gerät tut und wie lange sie braucht.")
            }
        }
        .formStyle(.grouped)
        .groupedOnPage()
        .navigationTitle("Synchronisierung")
    }

    private var historyText: String {
        switch model.history {
        case .pending: "ausstehend"
        case let .loading(kind, reachedBack):
            reachedBack.map { "\(loadingText(kind)) · bis \($0.date.formatted(.dateTime.month(.abbreviated).year()))" } ?? loadingText(kind)
        case .uploading: "lädt in iCloud hoch"
        case .complete: "vollständig"
        }
    }

    private func loadingText(_ kind: HistoryBackfill.Kind) -> String {
        switch kind {
        case .nights: "lädt Nächte"
        case .trainings: "lädt Trainings"
        case .heartRate: "lädt Herzfrequenz"
        }
    }
}

// MARK: Shared

struct OptionalNumberField: View {
    let title: String
    let placeholder: String
    @Binding var value: Double?

    var body: some View {
        LabeledContent(title) {
            TextField(placeholder, value: $value, format: .number)
                .multilineTextAlignment(.trailing)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
        }
    }
}

/// A selectable option with a subtitle and a value on the right, like a radio button row.
struct OptionRow<Trailing: View>: View {
    let title: String
    var subtitle: String?
    let isSelected: Bool
    let select: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        Button(action: select) {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.brand : Color.secondary)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                trailing
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct PriorityList: View {
    let title: String
    @Binding var order: [DataSource]

    var body: some View {
        NavigationLink(title) {
            List {
                ForEach(order, id: \.self) { source in
                    HStack {
                        Text("\((order.firstIndex(of: source) ?? 0) + 1).").monospacedDigit().foregroundStyle(.secondary)
                        SourceBadge(source: source)
                    }
                }
                .onMove { order.move(fromOffsets: $0, toOffset: $1) }
            }
            .groupedOnPage()
            .navigationTitle(title)
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            #endif
        }
    }
}
