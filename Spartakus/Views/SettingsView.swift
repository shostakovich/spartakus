import SwiftUI
import StrainCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var clientSecret = ""
    @State private var confirmDisconnect = false
    @State private var appliedMetrics: MetricsSettings?

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            iCloudSection($settings)
            if model.settings.deviceRole == .source {
                ouraSection($settings)
                healthSection
            }
            profileSection($settings)
            prioritySection($settings)
            dataSection
        }
        .formStyle(.grouped)
        .navigationTitle("Einstellungen")
        .onAppear { clientSecret = model.settings.ouraClientSecret }
        .task(id: model.settings.metrics) {
            let current = model.settings.metrics
            guard let applied = appliedMetrics else { appliedMetrics = current; return }
            guard applied != current else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            appliedMetrics = current
            await model.metricsChanged()
        }
    }

    private func iCloudSection(_ settings: Bindable<AppSettings>) -> some View {
        Section {
            Picker("Rolle dieses Geräts", selection: settings.deviceRole) {
                Text("Datenquelle").tag(DeviceRole.source)
                Text("Empfänger").tag(DeviceRole.receiver)
            }
            .onChange(of: model.settings.deviceRole) { Task { await model.sync() } }
            if model.settings.deviceRole == .source, let upload = model.lastUpload {
                LabeledContent("Zuletzt hochgeladen", value: "\(upload.days) Tage · \(upload.date.formatted(date: .omitted, time: .shortened))")
            }
        } header: {
            Text("iCloud")
        } footer: {
            Text(model.settings.deviceRole == .source
                 ? "Dieses Gerät liest Apple Health und Oura und lädt die Daten pro Tag in deine private iCloud. Mac und iPad übernehmen sie von dort."
                 : "Dieses Gerät übernimmt alle Daten aus deiner iCloud, so wie die Datenquelle (meist dein iPhone) sie zuletzt hochgeladen hat. Einstellungen und manuelle Zusammenführungen werden zwischen allen Geräten abgeglichen.")
        }
    }

    private func ouraSection(_ settings: Bindable<AppSettings>) -> some View {
        Section {
            if model.isOuraConnected {
                LabeledContent("Status", value: "Verbunden")
                if let expiry = model.ouraTokenExpiry {
                    LabeledContent("Token gültig bis", value: expiry.formatted(date: .abbreviated, time: .shortened))
                }
                Button("Oura trennen", role: .destructive) { confirmDisconnect = true }
            } else {
                TextField("Client-ID", text: settings.ouraClientID)
                    .autocorrectionDisabled()
                SecureField("Client-Secret (optional)", text: $clientSecret)
                    .onChange(of: clientSecret) { model.settings.ouraClientSecret = clientSecret }
                Button("Mit Oura verbinden") { Task { await model.connectOura() } }
                    .disabled(model.settings.ouraClientID.isEmpty)
            }
        } header: {
            Text("Oura")
        } footer: {
            Text("Redirect-URI der Oura-App: strain://oauth/oura. Ohne Client-Secret wird der Client-Flow genutzt (Token 30 Tage gültig, danach neu verbinden). Mit Secret: Code-Flow mit PKCE und automatischer Erneuerung.")
        }
        .confirmationDialog("Oura trennen?", isPresented: $confirmDisconnect) {
            Button("Trennen, Daten behalten") { Task { await model.disconnectOura(deleteData: false) } }
            Button("Trennen und Oura-Daten löschen", role: .destructive) { Task { await model.disconnectOura(deleteData: true) } }
        }
    }

    private var healthSection: some View {
        Section {
            if model.isHealthKitAvailable {
                Button("Health-Zugriff anfragen") { Task { await model.requestHealthAccess() } }
            } else {
                Text("Apple Health ist auf diesem Gerät nicht verfügbar.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Apple Health")
        } footer: {
            Text("Gelesen werden Herzfrequenz, Ruhepuls, HRV, Schlaf, Workouts und Aktivenergie. Berechtigungen änderst du in der Health-App.")
        }
    }

    private func profileSection(_ settings: Bindable<AppSettings>) -> some View {
        let profile = settings.metrics.profile
        return Section("Profil") {
            Stepper("Alter: \(model.settings.metrics.profile.age)", value: profile.age, in: 12...100)
            Picker("Geschlecht (TRIMP-Faktor)", selection: profile.sex) {
                Text("Weiblich").tag(BiologicalSex.female)
                Text("Männlich").tag(BiologicalSex.male)
                Text("Keine Angabe").tag(BiologicalSex.unspecified)
            }
            OptionalNumberField(title: "Max-HF (bpm)", placeholder: "\(Int(model.settings.metrics.profile.estimatedMaxHeartRate)) (208 − 0,7 × Alter)", value: profile.maxHeartRateOverride)
            OptionalNumberField(title: "Ruhepuls (bpm)", placeholder: model.dashboard.map { "\(Int($0.bounds.resting)) (aus Baseline)" } ?? "aus Baseline", value: profile.restingHeartRateOverride)
            Stepper("Schlafbedarf: \(model.settings.metrics.profile.sleepNeedHours.formatted()) h", value: profile.sleepNeedHours, in: 5...11, step: 0.25)
        }
    }

    private func prioritySection(_ settings: Bindable<AppSettings>) -> some View {
        Section {
            PriorityList(title: "Workouts & Herzfrequenz", order: settings.metrics.workoutPriority.order)
            PriorityList(title: "Schlaf & HRV", order: settings.metrics.nightlyPriority.order)
        } header: {
            Text("Quellen-Priorität")
        } footer: {
            Text("Bei Duplikaten gewinnt die oberste Quelle. Herzfrequenz pro Minute stammt immer nur aus einer Quelle.")
        }
    }

    private var dataSection: some View {
        Section("Daten") {
            Button(model.isSyncing ? "Synchronisiere …" : "Jetzt synchronisieren") { Task { await model.sync() } }
                .disabled(model.isSyncing)
            Button("Komplett neu synchronisieren") { Task { await model.sync(full: true) } }
                .disabled(model.isSyncing)
            if let lastSync = model.lastSync {
                LabeledContent("Letzte Synchronisierung", value: lastSync.formatted(date: .abbreviated, time: .shortened))
            }
            ForEach(model.syncFailures.sorted { $0.key < $1.key }, id: \.key) { failure in
                LabeledContent(failure.key, value: failure.value).foregroundStyle(.red)
            }
        }
    }
}

private struct OptionalNumberField: View {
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
            .navigationTitle(title)
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            #endif
        }
    }
}
