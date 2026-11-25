import SwiftUI
import StrainCore

struct WorkoutRoute: Hashable {
    let clusterID: String
    let day: LocalDate
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView {
            Tab("Heute", systemImage: "sun.max") {
                NavigationStack { TodayView().withWorkoutDestination() }
            }
            Tab("Belastung", systemImage: "chart.bar.xaxis") {
                NavigationStack { TrainingLoadView() }
            }
            Tab("Einstellungen", systemImage: "gearshape") {
                NavigationStack { SettingsView() }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .alert("Fehler", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

extension View {
    func withWorkoutDestination() -> some View {
        navigationDestination(for: WorkoutRoute.self) { WorkoutDetailView(route: $0) }
    }
}
