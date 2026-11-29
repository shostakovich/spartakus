import SwiftUI
import SpartakusCore

/// Tags for one day. Auto tags are pre-checked and can be turned off; manual tags count from saving on,
/// unpicked ones as "no".
struct JournalSheet: View {
    let day: LocalDate
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var rejected: Set<AutoTag> = []
    @State private var search = ""
    @State private var loaded = false
    @State private var newTagOpen = false
    @State private var newTagName = ""
    @State private var saved = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if !autos.isEmpty && search.isEmpty { autoSection }
                    tagSection
                    Text("Daten-Tags zählen auch rückwirkend. Deine Tags zählen ab dem Sichern; was du dann nicht wählst, gilt als „nein“.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .onPage()
            .searchable(text: $search, prompt: "Tag suchen oder anlegen")
            .onSubmit(of: .search) { createFromSearch() }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text("Journal").font(.headline)
                        Text(Format.mediumDate(day)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern", systemImage: "checkmark") { save() }
                }
            }
            .alert("Neuer Tag", isPresented: $newTagOpen) {
                TextField("Name", text: $newTagName)
                Button("Abbrechen", role: .cancel) { newTagName = "" }
                Button("Anlegen") { create(newTagName) }
            }
            .sensoryFeedback(.success, trigger: saved)
        }
        .onAppear(perform: load)
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 640)
        #endif
    }

    private var autos: [AutoTagMatch] { model.journalInsights?.autoTags[day] ?? [] }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let entry = model.journal.entry(on: day) {
            selected = entry.tags
            rejected = entry.rejectedAutoTags
        }
    }

    // MARK: Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(day == model.today.adding(days: -1) ? "Was war gestern?" : "Was war am \(Format.weekday(day))?")
                .font(.title2.bold())
            if let recovery = morningRecovery {
                Text("Vergleich mit \(day == model.today.adding(days: -1) ? "heutiger" : "der") Tagesform: \(recovery) %")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.top, 4)
    }

    private var morningRecovery: Int? {
        guard let dashboard = model.dashboard, dashboard.day == day.adding(days: 1) else { return nil }
        return dashboard.recovery.score.map { Int($0.value.rounded()) }
    }

    private var autoSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Aus deinen Daten").font(.headline)
                Text("Antippen, wenn etwas nicht stimmt.").font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
            ForEach(autos, id: \.tag) { match in
                let on = !rejected.contains(match.tag)
                Divider()
                Button {
                    if on { rejected.insert(match.tag) } else { rejected.remove(match.tag) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "waveform.path.ecg").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(Narrative.autoTagName(match.tag))
                                .font(.body.weight(.medium))
                                .strikethrough(!on)
                                .foregroundStyle(on ? Color.primary : Color.secondary)
                            Text(Narrative.evidence(match.evidence)).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(on ? Color.primary : Color.secondary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(on ? "zählt" : "abgewählt")
                .sensoryFeedback(.selection, trigger: on)
            }
        }
        .background(Color.cardFill, in: RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
    }

    private var tagSection: some View {
        let catalog = model.journal.catalog
        let frequent = model.journal.frequentTags()
        let frequentIDs = Set(frequent.map(\.id))
        let query = search.trimmingCharacters(in: .whitespaces)
        let matches = catalog.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        let exact = catalog.contains { $0.name.localizedCaseInsensitiveCompare(query) == .orderedSame }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Deine Tags").font(.headline)
                Spacer()
                Text("\(selected.count) gewählt").font(.footnote).foregroundStyle(.secondary)
            }
            if query.isEmpty {
                Text("Häufig").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                chips(frequent)
                Text("Weitere").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
                chips(catalog.filter { !frequentIDs.contains($0.id) }, newTag: true)
            } else {
                chips(matches)
                if !exact {
                    Button { createFromSearch() } label: {
                        Label("„\(query)“ anlegen", systemImage: "plus")
                            .font(.subheadline)
                            .padding(.horizontal, 14).frame(minHeight: 36)
                            .overlay(Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.secondary))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func chips(_ tags: [JournalTag], newTag: Bool = false) -> some View {
        FlowLayout(spacing: 8, lineSpacing: 0) {
            ForEach(tags) { tag in
                TagChip(title: tag.name, isOn: selected.contains(tag.id)) {
                    if selected.contains(tag.id) { selected.remove(tag.id) } else { selected.insert(tag.id) }
                }
            }
            if newTag {
                Button { newTagOpen = true } label: {
                    Label("Neuer Tag", systemImage: "plus")
                        .font(.subheadline)
                        .padding(.horizontal, 14).frame(minHeight: 36)
                        .overlay(Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.secondary))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Actions

    private func createFromSearch() {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        create(query)
        search = ""
    }

    private func create(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        newTagName = ""
        guard !trimmed.isEmpty else { return }
        Task {
            let tag = await model.createTag(named: trimmed)
            selected.insert(tag.id)
        }
    }

    private func save() {
        // Only auto tags shown for the day can be turned off.
        let shown = Set(autos.map(\.tag))
        Task {
            await model.saveJournal(day: day, tags: selected, rejectedAutoTags: rejected.intersection(shown))
            saved = true
            dismiss()
        }
    }
}
