import SwiftUI
import StrainCore

struct WorkoutRoute: Hashable {
    let clusterID: String
    let day: LocalDate
}

struct JournalInsightsRoute: Hashable {}

struct TrainingLoadRoute: Hashable {}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        content
            .alert("Fehler", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
    }

    @ViewBuilder
    private var content: some View {
        #if os(macOS)
        MacRootView()
        #else
        TabView {
            Tab("Heute", systemImage: "sun.max") {
                NavigationStack { TodayView().withAppDestinations() }
            }
            Tab("Training", systemImage: "chart.bar.xaxis") {
                NavigationStack { TrainingView().withAppDestinations() }
            }
            Tab("Trends", systemImage: "chart.line.uptrend.xyaxis") {
                NavigationStack { TrendsView().withAppDestinations() }
            }
            Tab("Einstellungen", systemImage: "gearshape") {
                NavigationStack { SettingsView() }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        #endif
    }
}

extension View {
    func withAppDestinations() -> some View {
        navigationDestination(for: WorkoutRoute.self) { WorkoutDetailView(route: $0) }
            .navigationDestination(for: RecoveryRoute.self) { _ in RecoveryDetailView() }
            .navigationDestination(for: SleepRoute.self) { _ in SleepDetailView() }
            .navigationDestination(for: TagRoute.self) { TagDetailView(tag: $0.tag) }
            .navigationDestination(for: JournalInsightsRoute.self) { _ in JournalInsightsView() }
            .navigationDestination(for: TrainingLoadRoute.self) { _ in TrainingLoadView() }
    }
}

#if os(macOS)
/// Mac: a sidebar with the areas, the last days and the sync state; settings live in the Settings window.
struct MacRootView: View {
    @Environment(AppModel.self) private var model
    @State private var area: Area? = .today
    @State private var path = NavigationPath()

    enum Area: Hashable {
        case today, training, restingHeartRate, journal, sleep
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $area) {
                Label("Heute", systemImage: "sun.max").tag(Area.today)
                Label("Training", systemImage: "chart.bar.xaxis").tag(Area.training)
                Section("Trends") {
                    Label("Ruhepuls & Phasen", systemImage: "chart.line.uptrend.xyaxis").tag(Area.restingHeartRate)
                    Label("Journal-Einblicke", systemImage: "book.pages").tag(Area.journal)
                    Label("Schlaf", systemImage: "moon").tag(Area.sleep)
                }
                Section("Letzte Tage") {
                    ForEach(model.dashboard?.recentNights ?? [], id: \.day) { entry in
                        Button {
                            area = .today
                            Task { await model.select(day: entry.day) }
                        } label: {
                            HStack(spacing: 9) {
                                Circle().fill(Color.recovery(entry.recovery.score?.zone)).frame(width: 8, height: 8)
                                Text(entry.day == model.today ? "Heute · \(Format.shortDate(entry.day))" : Format.shortDate(entry.day))
                                    .fontWeight(entry.day == model.selectedDay ? .semibold : .regular)
                                Spacer()
                                Text(entry.recovery.score.map { "\(Int($0.value.rounded()))" } ?? "–").foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 6) {
                    Image(systemName: model.isSyncing ? "arrow.triangle.2.circlepath" : "icloud")
                    Text(syncText)
                }
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
        } detail: {
            NavigationStack(path: $path) {
                detail.withAppDestinations()
            }
            .id(area)
        }
    }

    private var syncText: String {
        if model.isSyncing { return "Synchronisiert …" }
        guard let date = model.lastSync ?? model.lastUpload?.date else { return "Noch nicht synchronisiert" }
        return "iCloud · \(Format.relative(date))"
    }

    @ViewBuilder
    private var detail: some View {
        switch area ?? .today {
        case .today: TodayView()
        case .training: TrainingView()
        case .restingHeartRate: TrendsView(showsJournalLink: false)
        case .journal: JournalInsightsView()
        case .sleep: SleepDetailView()
        }
    }
}
#endif
