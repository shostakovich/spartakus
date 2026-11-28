import SwiftUI
import StrainCore

struct RecoveryRoute: Hashable {
    let day: LocalDate
}

/// A phase being edited in a sheet.
struct PhaseDraft: Identifiable {
    var phase: MedicationPhase
    var isNew: Bool
    /// Opened from the resting HR jump banner: the start date is a suggestion.
    var fromJump = false
    var id: UUID { phase.id }
}

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @State private var phaseDraft: PhaseDraft?
    @State private var journalOpen = false
    @State private var width: CGFloat = 0

    var body: some View {
        ScrollView {
            Group {
                if let dashboard = model.dashboard {
                    if width >= 900 { wide(dashboard) } else { narrow(dashboard) }
                } else {
                    ProgressView().padding(.top, 60).frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: 1240)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onPage()
        .navigationTitle(title)
        .refreshable { await model.sync() }
        .toolbar { toolbar }
        .sheet(item: $phaseDraft) { draft in
            NavigationStack { PhaseEditorView(draft: draft) }
        }
        .sheet(isPresented: $journalOpen) {
            JournalSheet(day: model.journalDay)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .topBarLeading) { dayPicker }
        #else
        ToolbarItem(placement: .principal) { dayPicker }
        #endif
        ToolbarItem(placement: .primaryAction) {
            if model.isSyncing {
                ProgressView()
            } else {
                Button("Synchronisieren", systemImage: model.syncFailures.isEmpty ? "arrow.triangle.2.circlepath" : "exclamationmark.arrow.triangle.2.circlepath") {
                    Task { await model.sync() }
                }
            }
        }
    }

    /// "Heute" only for today, so the title never contradicts the day picker.
    private var title: String {
        switch model.selectedDay.days(until: model.today) {
        case 0: "Heute"
        case 1: "Gestern"
        default: Format.weekday(model.selectedDay)
        }
    }

    private var dayPicker: some View {
        HStack(spacing: 0) {
            Button("Vorheriger Tag", systemImage: "chevron.left") { Task { await model.select(day: model.selectedDay.adding(days: -1)) } }
                .labelStyle(.iconOnly)
                .frame(minWidth: 36, minHeight: 36)
            #if os(iOS)
            Text(Format.shortDate(model.selectedDay)).font(.subheadline.weight(.semibold)).fixedSize()
            #else
            Text(Format.longDate(model.selectedDay)).font(.headline).fixedSize().frame(minWidth: 200)
            #endif
            Button("Nächster Tag", systemImage: "chevron.right") { Task { await model.select(day: model.selectedDay.adding(days: 1)) } }
                .labelStyle(.iconOnly)
                .frame(minWidth: 36, minHeight: 36)
                .disabled(model.selectedDay >= model.today)
        }
        .buttonStyle(.borderless)
    }

    // MARK: Layouts

    @ViewBuilder
    private func banners(_ dashboard: Dashboard) -> some View {
        if let jump = model.visibleJump { jumpBanner(jump) }
        if case .calibrating = dashboard.recovery, let phase = dashboard.phase { phaseBanner(phase, dashboard) }
        if case let .calibrating(nights, required) = dashboard.recovery { calibrationCard(nights: nights, required: required, dashboard) }
    }

    /// Today the Igel speaks first; the sentence under him stays factual.
    @ViewBuilder
    private func story(_ dashboard: Dashboard) -> some View {
        let moment = dashboard.day == model.today ? igelMoment(dashboard) : nil
        VStack(alignment: .leading, spacing: 10) {
            if let moment { IgelGreeting(moment: moment) }
            headline(dashboard, moment: moment)
        }
    }

    /// What the Igel or the calibration card already says is not said again: before the first night nothing is
    /// left, on a calibrating day only the bedtime.
    @ViewBuilder
    private func headline(_ dashboard: Dashboard, moment: IgelMoment?) -> some View {
        let bedtime = moment == nil ? nil : dashboard.sleep?.bedtime.map { Format.clock($0.bedtime) }
        let isCalibrating = if case .calibrating = dashboard.recovery { moment != nil } else { false }
        let recovery = isCalibrating ? "" : Narrative.headline(dashboard.recovery) + " "
        if moment != .welcome, moment != .warmUp, !(isCalibrating && bedtime == nil) {
            Group {
                if let bedtime {
                    Text(recovery + "Heute um ") + Text(bedtime).fontWeight(.semibold).foregroundStyle(Color.primary) + Text(" ins Bett.")
                } else {
                    Text(Narrative.headline(dashboard.recovery))
                }
            }
            .font(.body)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func igelMoment(_ dashboard: Dashboard) -> IgelMoment {
        DemoMode.igelMoment ?? IgelMoment(dashboard: dashboard, now: .now, isSyncing: model.isSyncing)
    }

    private func narrow(_ dashboard: Dashboard) -> some View {
        VStack(spacing: 12) {
            story(dashboard)
            banners(dashboard)
            TodayRings(dashboard: dashboard, reserved: model.visibleJump != nil).padding(.top, 4)
            SleepLine(dashboard: dashboard)
            JournalPromptRow { journalOpen = true }
            if let plan = dashboard.sleep?.bedtime {
                NavigationLink(value: SleepRoute(day: dashboard.day)) { BedtimeCard(plan: plan, isToday: dashboard.day == model.today) }
                    .buttonStyle(.plain)
            }
            if let target = dashboard.target, let strain = dashboard.strain {
                StrainTargetCard(dashboard: dashboard, target: target, strain: strain.strain)
            }
            daylight
            if let score = dashboard.recovery.score {
                RecoveryContributorsCard(score: score, day: dashboard.day, compact: true)
                NightVitalsCard(vitals: score.vitals, night: dashboard.night?.recovery, compact: true)
            }
            workouts(dashboard)
        }
    }

    /// Mac and wide iPad: rings, journal, target and workouts left; sleep and recovery right.
    private func wide(_ dashboard: Dashboard) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 12) {
                story(dashboard)
                banners(dashboard)
                Panel {
                    TodayRings(dashboard: dashboard, reserved: model.visibleJump != nil, size: 120)
                    SleepLine(dashboard: dashboard)
                }
                JournalPromptRow(compact: true) { journalOpen = true }
                if let target = dashboard.target, let strain = dashboard.strain {
                    StrainTargetCard(dashboard: dashboard, target: target, strain: strain.strain, compact: true)
                }
                daylight
                workouts(dashboard)
                strongestLink
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 12) {
                if let plan = dashboard.sleep?.bedtime { BedtimeCard(plan: plan, isToday: dashboard.day == model.today, detailed: true) }
                if let sleep = dashboard.sleep { SleepSummaryCard(dashboard: dashboard, sleep: sleep) }
                if let score = dashboard.recovery.score {
                    RecoveryContributorsCard(score: score, day: dashboard.day, compact: true)
                    NightVitalsCard(vitals: score.vitals, night: dashboard.night?.recovery, compact: true)
                }
            }
            .frame(width: 520)
        }
    }

    /// Left out for a week without any daylight, e.g. without an Apple Watch.
    @ViewBuilder
    private var daylight: some View {
        if model.daylightWeek.contains(where: { $0.minutes > 0 }) {
            DaylightCard(week: model.daylightWeek, goal: model.dailyDaylightGoal?.target)
        }
    }

    /// "Zusammenhang der Woche": the clearest tag effect on recovery.
    @ViewBuilder
    private var strongestLink: some View {
        if let impact = model.journalInsights?.impacts[.recovery]?.filter({ $0.status == .clear }).max(by: { abs($0.difference ?? 0) < abs($1.difference ?? 0) }),
           let difference = impact.difference {
            NavigationLink(value: TagRoute(tag: impact.tag)) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Zusammenhang der Woche").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        (Text("\(Narrative.tagName(impact.tag, journal: model.journal)) · Recovery ")
                            + Text(Format.signedInt(difference)).foregroundStyle(Color.effectText(difference)).fontDesign(.rounded))
                            .font(.headline)
                        Text("\(impact.withCount) Tage mit · \(impact.withoutCount) ohne\(impact.tag.isAuto ? " · aus deinen Daten" : "")")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(16)
                .background(Color.cardFill, in: RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Banners (only on a detected jump and while calibrating)

    private func jumpBanner(_ jump: RestingHeartRateJump) -> some View {
        let lower = jump.delta < 0
        return Panel(spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "waveform.path.ecg")
                    .font(.title3)
                    .foregroundStyle(Color.medication)
                    .frame(width: 36, height: 36)
                    .background(Color.medication.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text(lower ? "Ruhepuls deutlich niedriger" : "Ruhepuls deutlich höher").font(.headline)
                    Text("Seit \(jump.nights) Nächten \(Format.number(abs(jump.delta))) bpm \(lower ? "unter" : "über") deiner Grundlinie (\(Format.number(jump.recent)) statt \(Format.number(jump.baseline))). Hat sich an deiner Medikation etwas geändert?")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Button {
                    phaseDraft = PhaseDraft(phase: suggestedPhase(for: jump), isNew: true, fromJump: true)
                } label: {
                    Text("Phase eintragen").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button {
                    model.dismissJump()
                } label: {
                    Text("Nein").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
        .overlay(RoundedRectangle(cornerRadius: Corner.card, style: .continuous).strokeBorder(Color.medication, lineWidth: 2))
    }

    /// A lower resting HR most likely means a beta blocker started; a higher one under a beta blocker a pause.
    private func suggestedPhase(for jump: RestingHeartRateJump) -> MedicationPhase {
        let kind: MedicationKind = jump.delta < 0 ? .betaBlocker : (model.currentPhase?.isBetaBlocker == true ? .pause : .other)
        return MedicationPhase(kind: kind, start: jump.since, maxHeartRateSource: kind == .betaBlocker ? .workouts : .formula)
    }

    private func phaseBanner(_ phase: MedicationPhase, _ dashboard: Dashboard) -> some View {
        let days = phase.start.days(until: dashboard.day) + 1
        let provisional = if case .previousPhase = dashboard.maxHeartRate.origin { "vorläufig " } else { "" }
        return NavigationLink {
            MedicationSettingsView()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "pills").foregroundStyle(Color.medication)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(phase.kind.label) · seit \(days == 1 ? "heute" : "\(days) Tagen")").font(.subheadline.weight(.semibold))
                    Text("Max-HF \(provisional)\(Int(dashboard.maxHeartRate.value.rounded())) · \(dashboard.maxHeartRate.originLabel)").font(.caption)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .padding(12)
            .foregroundStyle(.primary)
            .background(Color.medication.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func calibrationCard(nights: Int, required: Int, _ dashboard: Dashboard) -> some View {
        Panel(spacing: 8) {
            Text(dashboard.phase == nil ? "Grundlinie im Aufbau" : "Neue Grundlinie im Aufbau").font(.headline)
            HStack(spacing: 4) {
                ForEach(0..<required, id: \.self) { index in
                    Capsule().fill(index < nights ? Color.gray : Color.gray.opacity(0.2)).frame(height: 8)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(nights) von \(required) Nächten gesammelt")
            Text(calibrationText(missing: required - nights, phase: dashboard.phase))
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func calibrationText(missing: Int, phase: MedicationPhase?) -> String {
        let nights = missing == 1 ? "1 Nacht" : "\(missing) Nächte"
        guard let phase else { return "Noch \(nights), dann gibt es einen Recovery-Wert." }
        let scope = phase.isBetaBlocker ? "unter Betablocker" : "dieser Phase"
        return "Noch \(nights), dann gibt es wieder einen Recovery-Wert, verglichen nur mit Nächten \(scope)."
    }

    private func workouts(_ dashboard: Dashboard) -> some View {
        VStack(spacing: 8) {
            ForEach(dashboard.workouts) { summary in
                NavigationLink(value: WorkoutRoute(clusterID: summary.id, day: dashboard.day)) {
                    WorkoutRow(summary: summary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
