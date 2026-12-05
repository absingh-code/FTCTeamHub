import SwiftData
import SwiftUI

struct ScrimmagesView: View {
    let workspace: SharedWorkspace
    @Environment(CompetitionWorkspace.self) private var competition
    @Environment(\.modelContext) private var context
    @Query(sort: \Scrimmage.starts, order: .reverse) private var sessions: [Scrimmage]
    @State private var showing = false
    @State private var name = ""
    @State private var venue = ""
    @State private var starts = Date.now
    @State private var error: String?

    var body: some View {
        List {
            let current = sessions.filter { $0.season == competition.season }
            if current.isEmpty { ContentUnavailableView("No internal scrimmages", systemImage: "flag.2.crossed") }
            ForEach(current) { session in
                NavigationLink { ScrimmageScheduleView(session: session, workspace: workspace) } label: {
                    LabeledContent(session.name, value: session.starts.formatted(date: .abbreviated, time: .shortened))
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DS.Color.background)
        .navigationTitle("Scrimmages")
        .toolbar {
            if workspace.team.canCoordinate { Button("New Scrimmage", systemImage: "plus") { showing = true } }
        }
        .sheet(isPresented: $showing) {
            NavigationStack {
                Form {
                    TextField("Scrimmage name", text: $name)
                    TextField("Venue", text: $venue)
                    DatePicker("Start time", selection: $starts)
                    FormSaveError(message: error)
                }
                .navigationTitle("New Internal Scrimmage")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showing = false } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(name.trimmed.isEmpty) }
                }
            }
        }
    }

    private func save() {
        context.insert(Scrimmage(season: competition.season, name: String(name.trimmed.prefix(160)),
                                 venue: String(venue.trimmed.prefix(200)), starts: starts))
        do {
            try saveWorkspace(context, in: workspace)
            showing = false
            name = ""
            venue = ""
            error = nil
        } catch {
            context.rollback()
            self.error = "Couldn’t save this scrimmage. Your entries are still here."
        }
    }
}

private struct ScrimmageScheduleView: View {
    let session: Scrimmage
    let workspace: SharedWorkspace
    @Query private var rounds: [ScrimmageRound]
    @State private var adding = false

    init(session: Scrimmage, workspace: SharedWorkspace) {
        self.session = session
        self.workspace = workspace
        let id = session.id
        _rounds = Query(filter: #Predicate { $0.scrimmageID == id }, sort: \ScrimmageRound.number)
    }

    var body: some View {
        List {
            Section("Internal Scrimmage") {
                LabeledContent("Starts", value: session.starts.formatted(date: .abbreviated, time: .shortened))
                if !session.venue.isEmpty { LabeledContent("Venue", value: session.venue) }
                if let next = rounds.first(where: { $0.status == ScrimmageRoundStatus.onDeck.rawValue }) {
                    LabeledContent("On deck", value: "Round \(next.number)")
                }
            }
            Section("Round Order") {
                if rounds.isEmpty { Text("No rounds scheduled").foregroundStyle(.secondary) }
                ForEach(rounds) { round in
                    NavigationLink { ScrimmageRoundView(session: session, round: round, workspace: workspace) } label: {
                        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                            LabeledContent("Round \(round.number)", value: round.status)
                            Text(round.scheduled.formatted(date: .omitted, time: .shortened)).foregroundStyle(.secondary)
                            if round.scoutID == nil || round.driveLeadID == nil {
                                Label("Coverage needed", systemImage: "person.badge.plus").font(.footnote)
                            }
                        }
                    }
                }
            }
            Section {
                NavigationLink { PracticeLabView() } label: { Label("Practice Lab", systemImage: "stopwatch") }
            }
        }
        .navigationTitle(session.name)
        .toolbar {
            if workspace.team.canCoordinate { Button("Add Round", systemImage: "plus") { adding = true } }
        }
        .sheet(isPresented: $adding) {
            ScrimmageRoundEditor(session: session, round: nil, workspace: workspace,
                                 next: min(999, (rounds.map(\.number).max() ?? 0) + 1))
        }
    }
}

private struct ScrimmageRoundView: View {
    let session: Scrimmage
    let round: ScrimmageRound
    let workspace: SharedWorkspace
    @State private var editing = false

    var body: some View {
        List {
            Section("Internal Round") {
                LabeledContent("Status", value: round.status)
                LabeledContent("Schedule time", value: round.scheduled.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Red teams", value: teams(round.red))
                LabeledContent("Blue teams", value: teams(round.blue))
                LabeledContent("Scout", value: memberName(round.scoutID))
                LabeledContent("Drive lead", value: memberName(round.driveLeadID))
                if let red = round.redScore, let blue = round.blueScore {
                    LabeledContent("Internal score · red / blue", value: "\(red) / \(blue)").monospacedDigit()
                }
                NavigationLink {
                    FilmLibraryView(library: workspace.film, matchKey: "scrimmage:\(round.id)",
                                    contextLabel: "\(session.name) · Round \(round.number)")
                } label: { Label("Scrimmage Film", systemImage: "film") }
            }
        }
        .navigationTitle("Round \(round.number)")
        .toolbar {
            if workspace.team.canCoordinate { Button("Edit") { editing = true } }
        }
        .sheet(isPresented: $editing) {
            ScrimmageRoundEditor(session: session, round: round, workspace: workspace, next: round.number)
        }
    }

    private func teams(_ numbers: [Int]) -> String { numbers.isEmpty ? "Pending" : numbers.map { "#\($0)" }.joined(separator: ", ") }

    private func memberName(_ id: String?) -> String {
        guard let id else { return "Unassigned" }
        return workspace.members.first { $0.id == id }?.name ?? "Assigned teammate"
    }
}

private struct ScrimmageRoundEditor: View {
    let session: Scrimmage
    let round: ScrimmageRound?
    let workspace: SharedWorkspace
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var number: Int
    @State private var scheduled: Date
    @State private var redTeams: String
    @State private var blueTeams: String
    @State private var scout: String
    @State private var drive: String
    @State private var status: ScrimmageRoundStatus
    @State private var redScore: String
    @State private var blueScore: String
    @State private var error: String?

    init(session: Scrimmage, round: ScrimmageRound?, workspace: SharedWorkspace, next: Int) {
        self.session = session
        self.round = round
        self.workspace = workspace
        _number = State(initialValue: next)
        _scheduled = State(initialValue: round?.scheduled ?? session.starts)
        _redTeams = State(initialValue: round?.red.map(String.init).joined(separator: ", ") ?? "")
        _blueTeams = State(initialValue: round?.blue.map(String.init).joined(separator: ", ") ?? "")
        _scout = State(initialValue: round?.scoutID ?? "")
        _drive = State(initialValue: round?.driveLeadID ?? "")
        _status = State(initialValue: ScrimmageRoundStatus(rawValue: round?.status ?? "") ?? .planned)
        _redScore = State(initialValue: round?.redScore.map(String.init) ?? "")
        _blueScore = State(initialValue: round?.blueScore.map(String.init) ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Schedule") {
                    Stepper("Round \(number)", value: $number, in: 1...999)
                    DatePicker("Round time", selection: $scheduled)
                    Picker("Status", selection: $status) {
                        ForEach(ScrimmageRoundStatus.allCases) { Text($0.rawValue).tag($0) }
                    }
                    TextField("Red team numbers, separated by commas", text: $redTeams)
                    TextField("Blue team numbers, separated by commas", text: $blueTeams)
                }
                Section("Assignments") {
                    memberPicker("Scout", selection: $scout)
                    memberPicker("Drive lead", selection: $drive)
                }
                Section("Internal Scores") {
                    TextField("Red score", text: $redScore).keyboardType(.numberPad)
                    TextField("Blue score", text: $blueScore).keyboardType(.numberPad)
                }
                FormSaveError(message: error)
            }
            .navigationTitle(round == nil ? "New Internal Round" : "Edit Internal Round")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
    }

    private func memberPicker(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text("Unassigned").tag("")
            ForEach(workspace.members.filter { $0.role != "viewer" }) { member in Text(member.name).tag(member.id) }
        }
    }

    private func save() {
        guard let red = parseTeams(redTeams), let blue = parseTeams(blueTeams), Set(red).isDisjoint(with: blue) else {
            error = "Enter unique FTC team numbers for both alliances."
            return
        }
        let firstScore = Int(redScore)
        let secondScore = Int(blueScore)
        guard validScore(redScore, firstScore), validScore(blueScore, secondScore),
              status != .complete || (firstScore != nil && secondScore != nil) else {
            error = "Enter both scores before completing the round. Scores must be between 0 and 9,999."
            return
        }
        let row = round ?? ScrimmageRound(scrimmageID: session.id, number: number, scheduled: scheduled)
        row.number = number
        row.scheduled = scheduled
        row.red = red
        row.blue = blue
        row.scoutID = scout.isEmpty ? nil : scout
        row.driveLeadID = drive.isEmpty ? nil : drive
        row.status = status.rawValue
        row.redScore = firstScore
        row.blueScore = secondScore
        if round == nil { context.insert(row) }
        do { try saveWorkspace(context, in: workspace); dismiss() }
        catch { context.rollback(); self.error = "Couldn’t save this round. Your entries are still here." }
    }

    private func parseTeams(_ input: String) -> [Int]? {
        let parts = input.split { $0.isWhitespace || $0 == "," }
        let values = parts.compactMap { TeamSearchTerm(String($0)).exactNumber }
        return values.count == parts.count && values.count <= 10 && Set(values).count == values.count ? values : nil
    }

    private func validScore(_ text: String, _ number: Int?) -> Bool {
        text.trimmed.isEmpty || number.map { (0...9999).contains($0) } == true
    }
}
