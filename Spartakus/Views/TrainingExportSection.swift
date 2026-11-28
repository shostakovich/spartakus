import SwiftUI
import UniformTypeIdentifiers

/// Writes every training with each source's raw values to a file the user picks, for checking the choice rules.
struct TrainingExportSection: View {
    @Environment(AppModel.self) private var model
    @State private var document: JSONFile?
    @State private var isPreparing = false
    @State private var message: String?

    var body: some View {
        Section {
            Button(isPreparing ? "Bereite Export vor …" : "Trainingsdaten exportieren") { Task { await prepare() } }
                .disabled(isPreparing)
            if let message {
                Text(message).foregroundStyle(.secondary)
            }
        } header: {
            Text("Daten")
        } footer: {
            Text("Schreibt alle Trainings mit den Rohwerten jeder Quelle und den gewählten Werten als JSON an einen Ort deiner Wahl. Die Datei enthält Gesundheitsdaten; Spartakus sendet sie nirgendwohin.")
        }
        .fileExporter(isPresented: isExporting, document: document, contentType: .json, defaultFilename: filename) { result in
            switch result {
            case .success: message = "Export gespeichert."
            case let .failure(error): message = error.localizedDescription
            }
            document = nil
        }
    }

    private var isExporting: Binding<Bool> {
        Binding { document != nil } set: { if !$0 { document = nil } }
    }

    private var filename: String {
        "Spartakus-Trainings-\(Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()))"
    }

    private func prepare() async {
        isPreparing = true
        defer { isPreparing = false }
        message = nil
        do {
            document = JSONFile(data: try await model.trainingExport())
        } catch {
            message = error.localizedDescription
        }
    }
}

struct JSONFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json]

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
