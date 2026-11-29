import SwiftUI
import SpartakusCore

/// A failed action in words: the Igel shrugs, one sentence says what happened, one what to do. The raw text is
/// under Details.
struct ProblemSheet: View {
    let problem: Problem
    @Environment(\.dismiss) private var dismiss
    /// The sheet is as tall as what it says.
    @State private var height: CGFloat = 320

    var body: some View {
        let text = Narrative.problem(problem.kind)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                IgelSays(picture: .oops, line: "Hoppla. Das ging daneben.")
                VStack(alignment: .leading, spacing: 6) {
                    Text(text.title).font(.title3.bold())
                    Text(text.advice).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                ProblemDetails(problem: problem)
                Button { dismiss() } label: { Text("OK").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)
            .padding(.top, 8)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onPage()
        .presentationDetents([.height(height)])
        #if os(macOS)
        .frame(width: 420)
        #endif
    }
}

/// The raw error text, folded away.
struct ProblemDetails: View {
    let problem: Problem

    var body: some View {
        DisclosureGroup("Details") {
            Text(problem.detail)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
        }
        .font(.subheadline)
    }
}

extension View {
    /// Shows what the user just asked for and did not get. On the Mac the settings window shows its own.
    func showsProblems(of model: AppModel, in scope: AppModel.ProblemScope) -> some View {
        #if os(macOS)
        let shown = model.problem.flatMap { $0.scope == scope ? $0.problem : nil }
        #else
        let shown = model.problem?.problem
        #endif
        return sheet(isPresented: Binding(get: { shown != nil }, set: { if !$0 { model.problem = nil } })) {
            if let shown { ProblemSheet(problem: shown).fontDesign(.rounded).tint(.brand) }
        }
    }
}
