import SwiftUI
import SwiftData

struct MatchDetailView: View {
    let event: FTCEvent
    let match: FTCMatch
    let directory: TeamDirectory

    @Environment(\.modelContext) private var context
    @Environment(\.teamWorkspace) private var shared
    @Environment(AuthenticationViewModel.self) private var auth
    @Environment(CompetitionWorkspace.self) private var competition
    @Query private var assignments: [ScoutAssignment]
    @Query private var observations: [MatchObservation]
    @State private var target: ScoutTarget?
    @State private var showPlan = false
    @State private var showIssue = false
    @State private var assignmentTeam: ScoutTarget?
    @State private var saveError: String?

    init(event: FTCEvent, match: FTCMatch, directory: TeamDirectory) {
        self.event = event
        self.match = match
        self.directory = directory
        let key = match.key.id
        _assignments = Query(filter: #Predicate { $0.matchKey == key })
        _observations = Query(filter: #Predicate { $0.matchKey == key })
    }

    var body: some View {
        List {
            Section(event.name) {
                MatchRow(match: match, zone: event.zone)
                if let scores = match.scores, match.isPlayed {
                    if let red = scores.red, let blue = scores.blue {
                        LabeledContent("Auto · red / blue", value: score(red.autoPoints, blue.autoPoints))
                        LabeledContent("TeleOp · red / blue", value: score(red.dcPoints, blue.dcPoints))
                        LabeledContent("Non-penalty · red / blue", value: score(red.totalPointsNp, blue.totalPointsNp))
                    }
                }
                if match.teamNumbers.isEmpty {
                    Text("The provider hasn’t published alliance assignments.").foregroundStyle(.secondary)
                }
            }
            if !match.teamNumbers.isEmpty {
                Section {
                    ForEach(match.competitors.filter { $0.alliance.lowercased() != "solo" && $0.teamNumber > 0 },
                            id: \.teamNumber) { entry in
                        competitorRow(entry)
                    }
                    if match.competitors.contains(where: { $0.alliance.lowercased() == "solo" }) {
                        ForEach(match.teamNumbers, id: \.self) { number in
                            Button(directory.label(number)) { target = ScoutTarget(match: match, team: number) }
                        }
                    }
                    FormSaveError(message: saveError)
                } header: {
                    Text("Scouting & Assignments")
                } footer: {
                    Text("Assignments are visible to the team after they sync.")
                }
            }
            Section("Match Preparation") {
                if let shared {
                    NavigationLink {
                        FilmLibraryView(library: shared.film, matchKey: match.key.id, contextLabel: "\(event.name) · \(match.label)")
                    } label: { Label("Match Film", systemImage: "film") }
                }
                Button { showPlan = true } label: {
                    Label("Open Strategy Plan", systemImage: "list.bullet.clipboard")
                }
                NavigationLink {
                    ChecklistHub(match: match, event: event)
                } label: {
                    Label("Match Readiness Checks", systemImage: "checklist")
                }
                Button { showIssue = true } label: {
                    Label("Report Robot Issue", systemImage: "wrench.and.screwdriver")
                }
            }
        }
        .navigationTitle(match.label)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $target) { MatchReportStart(target: $0) }
        .sheet(item: $assignmentTeam) { target in
            if let shared {
                NavigationStack {
                    List {
                        ForEach(shared.members.filter { $0.role != "viewer" }) { member in
                            let assigned = assignments.contains { $0.team == target.team && $0.author == member.id }
                            Button {
                                toggleAssignment(team: target.team, author: member.id)
                            } label: {
                                LabeledContent(member.name, value: assigned ? "Assigned" : "Available")
                            }
                        }
                        FormSaveError(message: saveError)
                    }
                    .navigationTitle("Scouts for #\(String(target.team))")
                    .toolbar { Button("Done") { assignmentTeam = nil } }
                }
            }
        }
        .sheet(isPresented: $showPlan) { MatchPlanEditor(event: event, match: match, directory: directory) }
        .sheet(isPresented: $showIssue) { RobotIssueFormSheet(match: match) }
    }

    private func competitorRow(_ entry: FTCMatch.Entry) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack {
                NavigationLink {
                    teamProfile(entry.teamNumber)
                } label: {
                    Text(directory.label(entry.teamNumber)).font(.headline)
                }
                Spacer()
                BookmarkTeamButton(team: SavedTeam(number: entry.teamNumber,
                    name: directory.names[entry.teamNumber] ?? "Team \(entry.teamNumber)", region: nil))
            }
            Text(allianceLabel(entry)).font(.footnote).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack { scoutingActions(entry.teamNumber) }
                VStack(alignment: .leading) { scoutingActions(entry.teamNumber) }
            }
            .controlSize(.large)
            if shared?.team.canCoordinate == true {
                Button {
                    assignmentTeam = ScoutTarget(match: match, team: entry.teamNumber)
                } label: {
                    Label("Manage Assignments", systemImage: "person.2")
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, DS.Spacing.xs)
    }

    private func allianceLabel(_ entry: FTCMatch.Entry) -> String {
        var labels = [entry.alliance.capitalized]
        if entry.noShow == true { labels.append("No show") }
        if entry.dq == true { labels.append("Disqualified") }
        if entry.surrogate == true { labels.append("Surrogate") }
        return labels.joined(separator: " · ")
    }

    private func teamProfile(_ number: Int) -> TeamProfileView {
        let detail = competition.selected?.id == event.id ? competition.detail : nil
        let stats = detail?.standings?.value.first { $0.teamNumber == number }?.stats
        let relevantMatches = detail?.matches?.value ?? [match]
        return TeamProfileView(number: number, event: event, directory: directory, stats: stats, matches: relevantMatches)
    }

    @ViewBuilder
    private func scoutingActions(_ number: Int) -> some View {
        Button {
            target = ScoutTarget(match: match, team: number)
        } label: {
            Label(scoutLabel(number), systemImage: "square.and.pencil")
        }
        .buttonStyle(.bordered)
        .disabled(shared?.team.canEdit == false)
        if let user = auth.currentUser, number != auth.team?.number, shared?.team.canEdit != false {
            let assigned = assignments.contains { $0.team == number && $0.author == user.id }
            Button {
                toggleAssignment(team: number, author: user.id)
            } label: {
                Label(assigned ? "Assigned" : "Assign to Me",
                      systemImage: assigned ? "checkmark.circle.fill" : "person.badge.plus")
            }
            .buttonStyle(.bordered)
            .accessibilityHint(assigned ? "Removes your assignment" : "Adds this robot to your scouting assignments")
        }
    }

    private func score(_ red: Int?, _ blue: Int?) -> String {
        [red, blue].map { $0.map { String($0) } ?? "—" }.joined(separator: " / ")
    }

    private func scoutLabel(_ number: Int) -> String {
        guard let user = auth.currentUser,
              let row = observations.first(where: { $0.team == number && $0.author == user.id })
        else { return "Scout" }
        return row.submittedAt == nil ? "Resume Draft" : "View Report"
    }

    private func toggleAssignment(team: Int, author: String) {
        let id = match.key.entryID(team: team, author: author)
        if let saved = assignments.first(where: { $0.identity == id }) {
            context.delete(saved)
        } else {
            context.insert(ScoutAssignment(match: match, team: team, author: author))
        }
        do {
            try saveWorkspace(context, in: shared)
            saveError = nil
        } catch {
            context.rollback()
            saveError = "Couldn’t update the assignment. Try again."
        }
    }
}

struct MatchPlanEditor: View {
    let event: FTCEvent
    let match: FTCMatch
    let directory: TeamDirectory

    @Environment(\.modelContext) private var context
    @Environment(\.teamWorkspace) private var shared
    @Environment(\.dismiss) private var dismiss
    @Query private var plans: [MatchPlan]
    @Query private var pits: [PitObservation]
    @State private var auto = ""
    @State private var strategy = ""
    @State private var reminders = ""
    @State private var field = ""
    @State private var hasQueueTime = false
    @State private var queueTime = Date.now
    @State private var error: String?

    init(event: FTCEvent, match: FTCMatch, directory: TeamDirectory) {
        self.event = event
        self.match = match
        self.directory = directory
        let key = match.key.id
        let code = event.code
        let season = event.season
        _plans = Query(filter: #Predicate { $0.matchKey == key })
        _pits = Query(filter: #Predicate { $0.eventCode == code && $0.season == season },
                      sort: \.created, order: .reverse)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(event.name) { MatchRow(match: match, zone: event.zone) }
                Section("Scouting Notes") {
                    ForEach(match.teamNumbers, id: \.self) { number in
                        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                            Text(directory.label(number)).font(.headline)
                            if let pit = pits.first(where: { $0.team == number }) {
                                if !pit.autonomous.trimmed.isEmpty { Text("Auto · \(pit.autonomous)") }
                                if !pit.startPositions.trimmed.isEmpty { Text("Start · \(pit.startPositions)") }
                                if !pit.reliability.trimmed.isEmpty { Text("Reliability · \(pit.reliability)") }
                                if !pit.capabilities.trimmed.isEmpty { Text("Capabilities · \(pit.capabilities)") }
                            } else {
                                Text("No pit observations for this team yet.")
                            }
                        }
                        .font(.subheadline)
                    }
                }
                Section("Drive Team Plan") {
                    TextField("Autonomous and starting positions", text: $auto, axis: .vertical).lineLimit(2...5)
                    TextField("Alliance roles and match strategy", text: $strategy, axis: .vertical).lineLimit(3...7)
                    TextField("Drive team reminders", text: $reminders, axis: .vertical).lineLimit(2...5)
                }
                if shared?.team.canCoordinate == true {
                    Section("Confirmed Logistics") {
                        TextField("Field", text: $field)
                        Toggle("Queue or check-in time confirmed", isOn: $hasQueueTime)
                        if hasQueueTime { DatePicker("Queue or check-in", selection: $queueTime) }
                    }
                    .environment(\.timeZone, event.zone)
                }
                FormSaveError(message: error)
            }
            .navigationTitle("Strategy Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(shared?.team.canEdit == false) }
            }
            .onAppear {
                if let plan = plans.first {
                    auto = plan.autonomous
                    strategy = plan.strategy
                    reminders = plan.reminders
                    field = plan.field ?? ""
                    hasQueueTime = plan.queueTime != nil
                    queueTime = plan.queueTime ?? match.scheduledDate ?? .now
                } else {
                    queueTime = match.scheduledDate ?? .now
                }
            }
        }
    }

    private func save() {
        let plan = plans.first ?? MatchPlan(matchKey: match.key.id, autonomous: "", strategy: "", reminders: "")
        if plans.isEmpty { context.insert(plan) }
        plan.autonomous = auto.trimmed
        plan.strategy = strategy.trimmed
        plan.reminders = reminders.trimmed
        plan.updated = .now
        if let shared, shared.team.canCoordinate {
            let value = field.trimmed.isEmpty ? nil : String(field.trimmed.prefix(120))
            let time = hasQueueTime ? queueTime : nil
            if value != plan.field || time != plan.queueTime {
                plan.field = value
                plan.queueTime = time
                plan.logisticsEditor = shared.uid
                plan.logisticsUpdated = .now
            }
        }
        do {
            try saveWorkspace(context, in: shared)
            dismiss()
        } catch {
            context.rollback()
            self.error = "Couldn’t save the strategy plan. Your edits are still here."
        }
    }
}
