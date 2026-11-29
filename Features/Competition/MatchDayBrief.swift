import SwiftData
import SwiftUI

struct MatchDayBrief: View {
    let event: FTCEvent
    let match: FTCMatch
    let directory: TeamDirectory

    @Environment(CompetitionWorkspace.self) private var competition
    @Environment(AuthenticationViewModel.self) private var auth
    @Query private var assignments: [ScoutAssignment]
    @Query private var issues: [RobotIssue]
    @Query private var reports: [MatchObservation]
    @Query private var runs: [ChecklistRun]
    @State private var preparing = false
    @State private var packetStatus: String?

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
                    NavigationLink(directory.label(assignment.team)) {
                        MatchReportStart(target: ScoutTarget(match: match, team: assignment.team))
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
                Button(preparing ? "Preparing Schedule" : "Prepare Schedule for Offline", systemImage: "arrow.down.circle") {
                    preparing = true
                    Task {
                        await competition.loadSelected(refresh: true)
                        if let schedule = competition.detail?.matches {
                            let count = schedule.value.count
                            packetStatus = schedule.fallback
                                ? "Retained \(count) previously downloaded matches."
                                : "Downloaded \(count) matches, with team names and rankings when available."
                        } else {
                            packetStatus = "The schedule is unavailable. Connect and try again."
                        }
                        preparing = false
                    }
                }
                .disabled(preparing || competition.selected?.id != event.id)
                if let packetStatus { Text(packetStatus).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Match Day Brief")
        .navigationBarTitleDisplayMode(.inline)
    }
}
