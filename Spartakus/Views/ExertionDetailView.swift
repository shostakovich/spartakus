import SwiftUI
import SpartakusCore

struct ExertionRoute: Hashable {
    let day: LocalDate
}

/// Behind the Beanspruchung ring: the day against its target, the trainings that made it, and the way to the training load.
struct ExertionDetailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let dashboard = model.dashboard {
                    if let target = dashboard.target, let exertion = dashboard.exertion {
                        ExertionTargetCard(dashboard: dashboard, target: target, exertion: exertion.exertion)
                    } else {
                        ContentUnavailableView("Kein Tagespuls", systemImage: "heart.slash",
                                               description: Text("Für diesen Tag fehlt die Herzfrequenz, aus der die Beanspruchung entsteht."))
                    }
                    if !dashboard.workouts.isEmpty {
                        Text(dashboard.workouts.count == 1 ? "Training" : "Trainings").font(.headline).padding(.top, 4)
                        WorkoutRows(dashboard: dashboard)
                    }
                    TrainingLoadLink()
                } else {
                    ProgressView().padding(.top, 60).frame(maxWidth: .infinity)
                }
            }
            .padding()
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .onPage()
        .navigationTitle("Beanspruchung")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
