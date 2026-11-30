import SwiftData
import SwiftUI

struct MatchDayBrief: View {
    let event: FTCEvent
    let match: FTCMatch
    let directory: TeamDirectory

    @Environment(CompetitionWorkspace.self) private var competition
    @Environment(AuthenticationViewModel.self) private var auth
    @Environment(\.teamWorkspace) private var workspace
    @Query private var assignments: [ScoutAssignment]
    @Query private var issues: [RobotIssue]
    @Query private var reports: [MatchObservation]
    @Query private var runs: [ChecklistRun]
    @Query private var tasks: [TaskItem]
    @Query private var plans: [MatchPlan]
    @State private var scoutTarget: ScoutTarget?
    @State private var editingLogistics = false

    private var mine: [ScoutAssignment] {
        assignments.filter { row in
            row.matchKey == match.key.id && row.author == auth.currentUser?.id &&
            !reports.contains { $0.identity == row.identity && $0.submittedAt != nil }
        }
    }

    var body: some View {
        List {
            Section(event.name) {
                MatchRow(match: match, zone: event.zone)
                if let venue = event.venueLabel { Label(venue, systemImage: "mappin") }
                if let own = match.competitors.first(where: { $0.teamNumber == competition.teamNumber }) {
                    LabeledContent("Alliance", value: own.alliance.capitalized)
                    if let station = own.station { LabeledContent("Station", value: station) }
                }
                NavigationLink("Open Match Details") { MatchDetailView(event: event, match: match, directory: directory) }
            }
            if let workspace, let announcement = workspace.announcements.first(where: { $0.eventID == event.id }) {
                Section("Pinned Event Update") { AnnouncementRow(announcement: announcement, workspace: workspace) }
            }
            if let plan = plans.first(where: { $0.matchKey == match.key.id }), plan.logisticsUpdated != nil {
                Section("Team-Confirmed Logistics") {
                    if let field = plan.field { LabeledContent("Field", value: field) }
                    if let time = plan.queueTime {
                        LabeledContent("Queue or check-in", value: time.formatted(eventTimeFormat))
                    }
                    if let date = plan.logisticsUpdated {
                        let editor = workspace?.members.first(where: { $0.id == plan.logisticsEditor })?.name ?? "Team lead"
                        Text("Updated by \(editor) · \(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Scouting") {
                if mine.isEmpty { Text("You have no open assignment for this match.").foregroundStyle(.secondary) }
                ForEach(mine) { assignment in
                    Button(directory.label(assignment.team)) {
                        scoutTarget = ScoutTarget(match: match, team: assignment.team)
                    }
                }
                if workspace?.team.canCoordinate == true || workspace?.team.role == "scout" {
                    let covered = Set(assignments.filter { $0.matchKey == match.key.id }.map(\.team))
                        .union(reports.filter { $0.matchKey == match.key.id && $0.submittedAt != nil }.map(\.team))
                    let missing = match.teamNumbers.filter { !covered.contains($0) }
                    if !missing.isEmpty {
                        Text("Coverage needed: " + missing.map { "#\($0)" }.joined(separator: ", "))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Robot Readiness") {
                let check = runs.filter { $0.matchKey == match.key.id && $0.templateKey == "pre-match" }
                    .max { $0.started < $1.started }
                NavigationLink {
                    ChecklistHub(match: match, event: event)
                } label: {
                    LabeledContent("Pre-match checklist", value: check?.completed != nil ? "Complete" : check == nil ? "Not started" : "In progress")
                }
                ForEach(issues.filter { $0.isOpen && $0.severity == IssueSeverity.critical.rawValue }) { item in
                    NavigationLink { RobotIssueEditor(issue: item) } label: {
                        Label(item.title, systemImage: "exclamationmark.octagon")
                    }
                }
            }
            let assigned = tasks.filter { $0.assignedToID == auth.currentUser?.id && $0.status != "done" }
            if !assigned.isEmpty {
                Section("Your Open Tasks") {
                    ForEach(assigned.prefix(3)) { task in
                        NavigationLink { TaskEditor(task: task) } label: { TaskRow(task: task) }
                    }
                }
            }
            Section("Schedule Source") {
                LabeledContent("Provider", value: "FTCScout")
                if let date = competition.detail?.matches?.fetchedAt {
                    LabeledContent("Schedule retrieved", value: date.formatted(date: .abbreviated, time: .shortened))
                }
            }
            if workspace != nil { OfflineEventPacketSection(event: event, directory: directory) }
        }
        .navigationTitle("Match Day Brief")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if workspace?.team.canCoordinate == true {
                Button("Edit Logistics", systemImage: "pencil") { editingLogistics = true }
            }
        }
        .sheet(item: $scoutTarget) { MatchReportStart(target: $0) }
        .sheet(isPresented: $editingLogistics) { MatchPlanEditor(event: event, match: match, directory: directory) }
    }

    private var eventTimeFormat: Date.FormatStyle {
        var format = Date.FormatStyle(date: .abbreviated, time: .shortened)
        format.timeZone = event.zone
        return format
    }
}

struct OfflineEventPacketSection: View {
    let event: FTCEvent
    let directory: TeamDirectory
    @Environment(CompetitionWorkspace.self) private var competition
    @Environment(AuthenticationViewModel.self) private var auth
    @Query private var assignments: [ScoutAssignment]
    @Query private var reports: [MatchObservation]
    @State private var preparing = false
    @State private var packetStatus: String?
    @State private var packet: CompetitionWorkspace.OfflinePacket?
    @State private var showSchedule = false

    var body: some View {
        Section("Offline Event Packet") {
            Button(preparing ? "Preparing Event" : "Prepare for Offline", systemImage: "arrow.down.circle", action: prepare)
                .disabled(preparing || competition.selected?.id != event.id)
            if let packet {
                LabeledContent("Saved on this device", value: packet.capturedAt.formatted(date: .abbreviated, time: .shortened))
                Text("\(packet.detail.matches?.value.count ?? 0) matches · \(packet.detail.names?.value.count ?? 0) team names · \(packet.assignments.count) of your assignments")
                    .font(.footnote).foregroundStyle(.secondary)
                if packet.detail.hasCachedData {
                    Label("Includes previously downloaded data", systemImage: "clock.arrow.circlepath").font(.footnote)
                }
                if !packet.assignments.isEmpty {
                    DisclosureGroup("Saved Assignments") { ForEach(Array(packet.assignments.enumerated()), id: \.offset) { _, assignment in Text(assignment) } }
                }
                Button("Preview Shareable Schedule") { showSchedule = true }
            }
            FormSaveError(message: packetStatus)
        }
        .task(id: event.id) { packet = competition.offlinePacket(for: event) }
        .sheet(isPresented: $showSchedule) {
            if let packet {
                NavigationStack {
                    ScrollView { Text(packet.scheduleText).frame(maxWidth: .infinity, alignment: .leading).padding() }
                        .navigationTitle("Schedule Preview")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Done") { showSchedule = false } }
                            ToolbarItem(placement: .primaryAction) { ShareLink(item: packet.scheduleText) }
                        }
                }
            }
        }
    }

    private func prepare() {
        preparing = true
        packetStatus = nil
        let prefix = "\(event.season):\(event.code.uppercased()):"
        let pending = assignments.filter { row in
            row.matchKey.hasPrefix(prefix) && row.author == auth.currentUser?.id &&
            !reports.contains { $0.identity == row.identity && $0.submittedAt != nil }
        }.map { "\($0.matchLabel) · \(directory.label($0.team))" }.sorted()
        Task {
            defer { preparing = false }
            do { packet = try await competition.preparePacket(for: event, assignments: pending) }
            catch { packetStatus = error.localizedDescription }
        }
    }
}
