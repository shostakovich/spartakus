import SwiftData
import SwiftUI

@main
struct SpartakusApp: App {
    private let container: ModelContainer
    @State private var model: AppModel

    init() {
        let container = try! ModelContainer(for: SwiftData.Schema(PersistenceModels.models))
        self.container = container
        _model = State(initialValue: AppModel(container: container))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { await model.start() }
        }
        .modelContainer(container)
    }
}
