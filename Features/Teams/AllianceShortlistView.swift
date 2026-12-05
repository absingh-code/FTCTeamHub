import SwiftData
import SwiftUI

struct AllianceShortlistView: View {
    let event: FTCEvent
    let directory: TeamDirectory
    @Environment(\.modelContext) private var context
    @Environment(\.teamWorkspace) private var shared
    @Query private var records: [AllianceShortlist]
    @Query(sort: \MatchObservation.updated, order: .reverse) private var reports: [MatchObservation]
    @Query(sort: \PitObservation.created, order: .reverse) private var pits: [PitObservation]
    @Query(sort: \NotebookEntry.timestamp, order: .reverse) private var notes: [NotebookEntry]
    @Environment(AuthenticationViewModel.self) private var auth
    @State private var classificationError: String?
    @State private var draft: [Int]?
    @State private var baseline: [Int] = []
    @State private var newTeam = ""
    @State private var error: String?

    init(event: FTCEvent, directory: TeamDirectory) {
        self.event = event
        self.directory = directory
        let eventID = event.id
        _records = Query(filter: #Predicate { $0.eventID == eventID })
    }

    private var record: AllianceShortlist? { records.first }
    private var ranks: [Int] { draft ?? record?.teams ?? [] }

    var body: some View {
        List {
            Section(event.name) {
                if ranks.isEmpty { Text("No teams on the shortlist").foregroundStyle(.secondary) }
                ForEach(Array(ranks.enumerated()), id: \.element) { index, team in
                    HStack {
                        Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(directory.label(team)).font(.headline)
                            Text(index == 0 ? "1st Pick" : index == 1 ? "2nd Pick" : "Rank \(index + 1)")
                                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            Text("\(matchReports(team).count) match reports").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if draft != nil {
                            Button("Move up", systemImage: "arrow.up") { move(index, by: -1) }
                                .disabled(index == 0)
                            Button("Move down", systemImage: "arrow.down") { move(index, by: 1) }
                                .disabled(index == ranks.count - 1)
                            Button("Remove team", systemImage: "minus.circle", role: .destructive) {
                                if let current = draft, current.indices.contains(index) { draft?.remove(at: index) }
                            }
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
                if draft != nil {
                    TextField("Add team by number", text: $newTeam).keyboardType(.numberPad)
                    Button("Add Team", action: add).disabled(ranks.count >= 10 || newTeam.isEmpty)
                    if let previous = record?.previous, !previous.isEmpty {
                        Button("Use Previous Order") { draft = previous }
                    }
                }
            }
            Section("Scouting evidence") {
                if candidates.isEmpty { Text("No submitted scouting reports for this event.").foregroundStyle(.secondary) }
                ForEach(candidates, id: \.self) { team in
                    NavigationLink {
                        List {
                            ForEach(matchReports(team)) { report in
                                NavigationLink { MatchReportSummary(report: report) } label: { ReportHeading(report: report) }
                            }
                            ForEach(pits.filter { $0.team == team && $0.season == event.season && $0.eventCode == event.code }) { pit in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Pit observation").font(.headline)
                                    Text(pit.capabilities)
                                    Text(pit.reliability).foregroundStyle(.secondary)
                                    Text(pit.notes).foregroundStyle(.secondary)
                                }
                            }
                            if let note = avoidNote(team) {
                                Section("Selection note") { Text(note.content) }
                            }
                        }.navigationTitle(directory.label(team))
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(directory.label(team))
                            Text(avoidNote(team) == nil ? "\(matchReports(team).count) submitted reports" : "Avoid · team lead decision")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if shared?.team.canCoordinate == true {
                        Button(avoidNote(team) == nil ? "Mark \(team) Avoid" : "Clear Avoid for \(team)") {
                            markAvoid(team, avoid: avoidNote(team) == nil)
                        }
                        .font(.subheadline)
                        if draft != nil && !ranks.contains(team) && ranks.count < 10 {
                            Button("Add \(team) to Picklist") { draft?.append(team) }
                        }
                    }
                }
                FormSaveError(message: classificationError)
            }
            Section {
                if let shared, let record {
                    LabeledContent("Team shortlist", value: shared.delivery(.shortlist, key: event.id))
                    LabeledContent("Updated", value: record.updated.formatted(date: .abbreviated, time: .shortened))
                }
                FormSaveError(message: error)
            } footer: {
                Text("Team leads set this order for the event. Watchlists belong to individual accounts.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(DS.Color.background)
        .navigationTitle("Alliance Picklist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if shared?.team.canCoordinate == true {
                ToolbarItem(placement: .primaryAction) {
                    if draft == nil {
                        Button("Edit", action: begin)
                    } else {
                        Button("Save", action: save).disabled(ranks == baseline)
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    if draft != nil { Button("Cancel") { draft = nil; error = nil } }
                }
            }
        }
    }

    private var candidates: [Int] {
        let numbers = reports.filter { $0.season == event.season && $0.eventCode == event.code && $0.submittedAt != nil }.map(\.team)
        let pitNumbers = pits.filter { $0.season == event.season && $0.eventCode == event.code }.map(\.team)
        return Array(Set(numbers + pitNumbers + ranks)).sorted()
    }

    private func matchReports(_ team: Int) -> [MatchObservation] {
        reports.filter { $0.team == team && $0.season == event.season && $0.eventCode == event.code && $0.submittedAt != nil }
    }

    private func selectionTag(_ team: Int) -> String { "Alliance selection:\(event.id):\(team)" }
    private func avoidNote(_ team: Int) -> NotebookEntry? {
        guard let latest = notes.first(where: { $0.tags.contains(selectionTag(team)) }),
              latest.content == "Avoid" else { return nil }
        return latest
    }

    private func markAvoid(_ team: Int, avoid: Bool) {
        guard shared?.team.canCoordinate == true, let user = auth.currentUser else { return }
        context.insert(NotebookEntry(authorID: user.id, authorName: user.name, content: avoid ? "Avoid" : "Cleared",
                                     tags: ["Alliance selection", selectionTag(team)]))
        do { try saveWorkspace(context, in: shared); classificationError = nil }
        catch { context.rollback(); classificationError = "Couldn’t save the selection note." }
    }

    private func begin() {
        baseline = ranks
        draft = ranks
    }

    private func move(_ index: Int, by offset: Int) {
        guard let current = draft, current.indices.contains(index), current.indices.contains(index + offset) else { return }
        draft?.swapAt(index, index + offset)
    }

    private func add() {
        let term = TeamSearchTerm(newTeam)
        guard let team = term.exactNumber, !ranks.contains(team), ranks.count < 10 else {
            error = "Enter a team number that’s missing from the shortlist."
            return
        }
        draft?.append(team)
        newTeam = ""
        error = nil
    }

    private func save() {
        guard let shared, shared.team.canCoordinate, let draft else { return }
        guard baseline == (record?.teams ?? []) else {
            error = "The team order changed while you were editing. Cancel and reopen the latest order."
            return
        }
        if let record {
            record.previous = baseline
            record.teams = draft
            record.updated = .now
            record.editor = shared.uid
        } else {
            context.insert(AllianceShortlist(eventID: event.id, teams: draft, previous: [], editor: shared.uid))
        }
        do {
            try saveWorkspace(context, in: shared)
            self.draft = nil
            error = nil
        } catch {
            context.rollback()
            self.error = "Couldn’t save the shortlist on this device. Your draft order is still here."
        }
    }
}
