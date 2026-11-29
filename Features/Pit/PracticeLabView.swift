import SwiftData
import SwiftUI

struct PracticeLabView: View {
    @Environment(CompetitionWorkspace.self) private var competition
    @Environment(\.teamWorkspace) private var shared
    @Query(sort: \PracticeSession.created, order: .reverse) private var sessions: [PracticeSession]
    @State private var adding = false

    var body: some View {
        List {
            let current = sessions.filter { $0.season == competition.season }
            if current.isEmpty {
                ContentUnavailableView("No practice sessions", systemImage: "stopwatch",
                                       description: Text("Record a robot configuration and capture repeatable trials."))
            }
            Section("\(String(competition.season)) Practice") {
                ForEach(current) { session in
                    NavigationLink { PracticeSessionView(session: session) } label: {
                        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                            Text(session.title).font(.headline)
                            Text(session.robotRevision).font(.subheadline).foregroundStyle(.secondary)
                            if session.readyAt != nil { Label("Competition ready", systemImage: "checkmark.seal") }
                        }
                    }
                }
            }
        }
        .navigationTitle("Practice Lab")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Practice Session", systemImage: "plus") { adding = true }
                    .disabled(shared?.team.canEdit == false)
            }
        }
        .sheet(isPresented: $adding) { PracticeSetupView(season: competition.season) }
    }
}

private struct PracticeSetupView: View {
    let season: Int
    @Environment(\.modelContext) private var context
    @Environment(\.teamWorkspace) private var shared
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var revision: String
    @State private var conditions: String
    @State private var target: Int
    @State private var error: String?

    init(season: Int, previous: PracticeSession? = nil) {
        self.season = season
        _title = State(initialValue: previous?.title ?? "")
        _revision = State(initialValue: previous?.robotRevision ?? "")
        _conditions = State(initialValue: previous?.conditions ?? "")
        _target = State(initialValue: previous?.targetPercent ?? 80)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Test objective", text: $title)
                TextField("Robot revision", text: $revision)
                TextField("Setup and conditions", text: $conditions, axis: .vertical).lineLimit(2...4)
                Stepper("Success target \(target)%", value: $target, in: 1...100)
                FormSaveError(message: error)
            }
            .navigationTitle("New Practice Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(title.trimmed.isEmpty || revision.trimmed.isEmpty)
                }
            }
        }
    }

    private func save() {
        context.insert(PracticeSession(season: season, title: String(title.trimmed.prefix(160)),
            robotRevision: String(revision.trimmed.prefix(100)), conditions: String(conditions.trimmed.prefix(1200)),
            targetPercent: target))
        do { try saveWorkspace(context, in: shared); dismiss() }
        catch { context.rollback(); self.error = "Couldn’t save this session. Your setup is still here." }
    }
}

private struct PracticeSessionView: View {
    let session: PracticeSession
    @Environment(\.modelContext) private var context
    @Environment(\.teamWorkspace) private var shared
    @Environment(AuthenticationViewModel.self) private var auth
    @Query private var trials: [PracticeTrial]
    @Query private var issues: [RobotIssue]
    @State private var showingRepeat = false
    @State private var showingReview = false
    @State private var start: ContinuousClock.Instant?
    @State private var seconds = ""
    @State private var note = ""
    @State private var lastTrialID: UUID?
    @State private var issueTrial: PracticeTrial?
    @State private var error: String?

    init(session: PracticeSession) {
        self.session = session
        let id = session.id
        _trials = Query(filter: #Predicate { $0.sessionID == id }, sort: \PracticeTrial.created, order: .reverse)
    }

    var body: some View {
        List {
            Section("Setup") {
                LabeledContent("Robot revision", value: session.robotRevision)
                if !session.conditions.isEmpty { Text(session.conditions) }
                LabeledContent("Success target", value: "\(session.targetPercent)%")
                if shared?.team.canEdit != false { Button("Repeat Setup") { showingRepeat = true } }
                if let shared {
                    NavigationLink {
                        FilmLibraryView(library: shared.film, matchKey: "practice:\(session.id)", contextLabel: session.title)
                    } label: { Label("Practice Film", systemImage: "film") }
                }
            }
            Section("Results") {
                let results = PracticeResults(trials: trials)
                LabeledContent("Successful trials", value: "\(results.successes) of \(results.completed)")
                if let seconds = results.medianSeconds {
                    LabeledContent("Median measured time", value: seconds.formatted(.number.precision(.fractionLength(1))) + " s")
                }
                if let date = session.readyAt {
                    LabeledContent("Reviewed competition ready", value: date.formatted(date: .abbreviated, time: .shortened))
                } else if shared?.team.canCoordinate == true, results.completed > 0 {
                    Button("Mark Competition Ready") { showingReview = true }
                }
            }
            if shared?.team.canEdit != false {
                Section("Record Trial") {
                    TextField("Duration in seconds", text: $seconds).keyboardType(.decimalPad)
                    Button(start == nil ? "Start Stopwatch" : "Stop Stopwatch", systemImage: "stopwatch", action: toggleStopwatch)
                    TextField("Observation", text: $note, axis: .vertical).lineLimit(2...3)
                    ForEach(PracticeOutcome.allCases) { outcome in
                        Button("Record \(outcome.rawValue)", systemImage: symbol(outcome)) { record(outcome) }
                    }
                    if let lastTrialID, let last = trials.first(where: { $0.id == lastTrialID }) {
                        Button("Undo Last Trial", action: { undo(last) })
                    }
                    FormSaveError(message: error)
                }
            }
            Section("Trials") {
                ForEach(trials) { trial in
                    VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                        LabeledContent(trial.outcome, value: trial.created.formatted(date: .omitted, time: .shortened))
                        if let seconds = trial.duration {
                            Text(seconds.formatted(.number.precision(.fractionLength(1))) + " s").monospacedDigit()
                        }
                        if !trial.note.isEmpty { Text(trial.note) }
                        if let shared {
                            Text(shared.delivery(.practiceTrial, key: trial.id.uuidString)).font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(issues.filter { $0.practiceTrialID == trial.id }) { issue in
                            NavigationLink(issue.title) { RobotIssueEditor(issue: issue) }
                        }
                        if trial.outcome == PracticeOutcome.miss.rawValue, shared?.team.canEdit != false {
                            Button("Report a Robot Issue") { issueTrial = trial }.buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingRepeat) { PracticeSetupView(season: session.season, previous: session) }
        .sheet(item: $issueTrial) { trial in NavigationStack { RobotIssueEditor(practiceTrial: trial) } }
        .confirmationDialog("Confirm this configuration is competition ready?", isPresented: $showingReview) {
            Button("Confirm Readiness") { markReady() }
        } message: {
            Text("Review the trial sample size, target and outstanding robot issues before confirming.")
        }
    }

    private func toggleStopwatch() {
        if let start {
            let elapsed = start.duration(to: ContinuousClock().now).components
            seconds = (Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
                .formatted(.number.precision(.fractionLength(1)).grouping(.never))
            self.start = nil
        } else { start = ContinuousClock().now }
    }

    private func record(_ outcome: PracticeOutcome) {
        guard let uid = auth.currentUser?.id else { return }
        if start != nil { toggleStopwatch() }
        let duration = Double(seconds.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: "."))
        guard seconds.trimmed.isEmpty || duration.map({ $0.isFinite && (0...3600).contains($0) }) == true else {
            error = "Enter a duration between 0 and 3,600 seconds."
            return
        }
        let trial = PracticeTrial(sessionID: session.id, outcome: outcome.rawValue, duration: duration,
                                  note: String(note.trimmed.prefix(600)), author: uid)
        context.insert(trial)
        if save() { lastTrialID = trial.id; seconds = ""; note = "" }
    }

    private func undo(_ trial: PracticeTrial) {
        guard !issues.contains(where: { $0.practiceTrialID == trial.id }) else {
            error = "This trial already has a linked robot issue."
            return
        }
        context.delete(trial)
        if save() { lastTrialID = nil }
    }

    private func markReady() {
        session.readyBy = shared?.uid
        session.readyAt = .now
        _ = save()
    }

    @discardableResult private func save() -> Bool {
        do { try saveWorkspace(context, in: shared); error = nil; return true }
        catch { context.rollback(); self.error = "Couldn’t save this change on this device."; return false }
    }

    private func symbol(_ outcome: PracticeOutcome) -> String {
        switch outcome {
        case .success: "checkmark.circle"
        case .miss: "xmark.circle"
        case .incomplete: "circle.dotted"
        }
    }
}
