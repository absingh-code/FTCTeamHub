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
    @State private var preparing = false
    @State private var packetStatus: String?
    @State private var packet: CompetitionWorkspace.OfflinePacket?
    @State private var showSchedule = false
    @State private var scoutTarget: ScoutTarget?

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
            Section("Scouting") {
                if mine.isEmpty { Text("You have no open assignment for this match.").foregroundStyle(.secondary) }
                ForEach(mine) { assignment in
                    Button(directory.label(assignment.team)) {
                        scoutTarget = ScoutTarget(match: match, team: assignment.team)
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
            Section("Schedule Source") {
                LabeledContent("Provider", value: "FTCScout")
                if let date = competition.detail?.matches?.fetchedAt {
                    LabeledContent("Schedule retrieved", value: date.formatted(date: .abbreviated, time: .shortened))
                }
            }
            if workspace != nil {
                Section("Offline Event Packet") {
                    Button(preparing ? "Preparing Event" : "Prepare for Offline", systemImage: "arrow.down.circle", action: prepare)
                        .disabled(preparing || competition.selected?.id != event.id)
                    if let packet {
                        LabeledContent("Saved on this device", value: packet.capturedAt.formatted(date: .abbreviated, time: .shortened))
                        Text("\(packet.detail.matches?.value.count ?? 0) matches · \(packet.detail.names?.value.count ?? 0) team names · \(packet.assignments.count) of your assignments")
                            .font(.footnote).foregroundStyle(.secondary)
                        if !packet.assignments.isEmpty {
                            DisclosureGroup("Saved Assignments") { ForEach(packet.assignments, id: \.self) { Text($0) } }
                        }
                        Button("Preview Shareable Schedule") { showSchedule = true }
                    }
                    FormSaveError(message: packetStatus)
                }
            }
        }
        .navigationTitle("Match Day Brief")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: event.id) { packet = competition.offlinePacket(for: event) }
        .sheet(item: $scoutTarget) { MatchReportStart(target: $0) }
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
