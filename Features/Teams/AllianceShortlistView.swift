import SwiftData
import SwiftUI

struct AllianceShortlistView: View {
    let event: FTCEvent
    let directory: TeamDirectory
    @Environment(\.modelContext) private var context
    @Environment(\.teamWorkspace) private var shared
    @Query private var records: [AllianceShortlist]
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
                        Text(directory.label(team))
                        Spacer()
                        if draft != nil {
                            Button("Move up", systemImage: "arrow.up") { move(index, by: -1) }
                                .disabled(index == 0)
                            Button("Move down", systemImage: "arrow.down") { move(index, by: 1) }
                                .disabled(index == ranks.count - 1)
                            Button("Remove team", systemImage: "minus.circle", role: .destructive) {
                                draft?.remove(at: index)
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
        .navigationTitle("Alliance Shortlist")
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

    private func begin() {
        baseline = ranks
        draft = ranks
    }

    private func move(_ index: Int, by offset: Int) {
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
