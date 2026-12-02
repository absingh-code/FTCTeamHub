import SwiftUI

struct TeamsTabView: View {
    @Binding var filter: Filter

    enum Filter: String, CaseIterable {
        case search = "Find Teams"
        case saved = "Saved Teams"
    }

    var body: some View {
        NavigationStack { TeamDirectoryView(filter: $filter, showFilter: true) }
    }
}

struct TeamDirectoryView: View {
    @Binding var filter: TeamsTabView.Filter
    var showFilter = false
    @Environment(CompetitionWorkspace.self) private var event
    @Environment(\.savedTeams) private var saved
    @Environment(\.teamWorkspace) private var shared
    @State private var input = ""
    @State private var remote: [SavedTeam] = []
    @State private var loading = false
    @State private var error: String?
    @State private var removed: SavedTeam?
    @State private var eventOnly = false

    private var term: TeamSearchTerm { TeamSearchTerm(input) }

    private var roster: [SavedTeam] {
        (event.detail?.names?.value ?? [:]).map { SavedTeam(number: $0.key, name: $0.value, region: nil) }
    }

    private var displayed: [SavedTeam] {
        let rows: [SavedTeam]
        if filter == .saved {
            rows = saved?.teams ?? []
        } else {
            var distinct = Dictionary(uniqueKeysWithValues: roster.map { ($0.id, $0) })
            if !eventOnly {
                for row in saved?.teams ?? [] { distinct[row.number] = row }
                for row in remote { distinct[row.number] = row }
            }
            rows = Array(distinct.values)
        }
        let scoped = eventOnly ? rows.filter { row in roster.contains { $0.id == row.id } } : rows
        return term.ordered(scoped.filter { filter == .search && !eventOnly && remote.contains($0) || term.matches($0) })
    }

    var body: some View {
        List {
            Section {
                if showFilter {
                    Picker("Team view", selection: $filter) {
                        ForEach(TeamsTabView.Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if let active = event.selected {
                    Toggle(active.name, isOn: $eventOnly)
                }
            }
            if let saved, filter == .saved {
                if let error = saved.error {
                    DataNotice(title: "Watchlist sync", detail: error, icon: "arrow.clockwise", retry: saved.connect)
                } else if saved.pendingCount > 0 {
                    Label("\(saved.pendingCount) waiting to sync", systemImage: "clock").font(.footnote)
                }
            }
            Section(filter == .saved ? "Your Watchlist" : input.trimmed.isEmpty ? "Event Teams" : "Search Results") {
                if loading { ProgressView("Searching FTCScout") }
                if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                if displayed.isEmpty && !loading {
                    if filter == .saved && input.trimmed.isEmpty {
                        ContentUnavailableView("No saved teams", systemImage: "bookmark",
                            description: Text("Find a team and save it to see it here."))
                        if showFilter { Button("Find Teams") { filter = .search } }
                    } else if input.trimmed.isEmpty {
                        Text("Search by team number or name, or choose an event.").foregroundStyle(.secondary)
                    } else {
                        Text("No teams match this search.").foregroundStyle(.secondary)
                    }
                }
                ForEach(displayed) { row in teamRow(row) }
            }
            if let detail = event.detail, let active = event.selected {
                let candidates = displayed.map(\.number).filter { n in roster.contains { $0.number == n } }
                if candidates.count >= 2 {
                    NavigationLink {
                        CompareTeamsView(event: active, numbers: candidates, directory: detail.directory,
                            standings: detail.standings?.value.reduce(into: [:]) { $0[$1.teamNumber] = $1.stats } ?? [:])
                    } label: { Label("Compare Event Teams", systemImage: "rectangle.split.2x1") }
                }
            }
            if shared != nil, let active = event.selected {
                NavigationLink {
                    AllianceShortlistView(event: active, directory: event.detail?.directory ?? TeamDirectory(names: [:]))
                } label: { Label("Alliance Shortlist", systemImage: "list.number") }
            }
        }
        .navigationTitle(showFilter ? "Teams" : "Saved Teams")
        .navigationBarTitleDisplayMode(showFilter ? .large : .inline)
        .background(DS.Color.background)
        .scrollContentBackground(.hidden)
        .searchable(text: $input, prompt: "Team number, name or region")
        .task(id: SearchKey(filter: filter, query: term.text, eventOnly: eventOnly)) { await search() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let removed {
                HStack {
                    Text("Removed #\(String(removed.number))").font(.subheadline)
                    Spacer()
                    Button("Undo") {
                        if saved?.set(removed, active: true) == true { self.removed = nil }
                    }
                    Button("Dismiss", systemImage: "xmark") { self.removed = nil }.labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, DS.Spacing.xl)
                .background(DS.Color.surface)
            }
        }
        .task(id: removed?.id) {
            guard removed != nil else { return }
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { removed = nil }
        }
    }

    private func teamRow(_ row: SavedTeam) -> some View {
        HStack(spacing: DS.Spacing.md) {
            NavigationLink {
                TeamDirectoryProfile(team: row)
            } label: {
                VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                    Text("#\(String(row.number))").font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(DS.Color.accent)
                    Text(row.name).font(.headline)
                    if let region = row.region { Text(region).font(.footnote).foregroundStyle(.secondary) }
                    if row.number == event.teamNumber {
                        Label("Our team", systemImage: "flag.fill").font(.caption)
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer()
            if let saved {
                BookmarkTeamButton(team: row) { if !saved.contains(row.number) { removed = row } }
            }
        }
        .padding(.vertical, DS.Spacing.xs)
    }

    private struct SearchKey: Hashable {
        let filter: TeamsTabView.Filter
        let query: String
        let eventOnly: Bool
    }

    private func search() async {
        remote = []
        error = nil
        loading = false
        let query = term
        guard filter == .search, !eventOnly, query.text.count >= 2 else { return }
        do {
            try await Task.sleep(for: .milliseconds(280))
            try Task.checkCancellation()
            loading = true
            let api = FTCScoutAPIClient.shared
            async let search = try? api.searchTeams(query.text)
            async let exact = lookupExact(query.exactNumber, api: api)
            let (found, match) = await (search, exact)
            guard !Task.isCancelled else { return }
            var results = (found?.value ?? []).map {
                SavedTeam(number: $0.number, name: $0.name, region: $0.location.isEmpty ? nil : $0.location)
            }
            if let match {
                results.removeAll { $0.number == match.number }
                results.insert(SavedTeam(number: match.number, name: match.name,
                    region: match.location.isEmpty ? nil : match.location), at: 0)
            }
            remote = results
            loading = false
            if found == nil && match == nil { error = "FTCScout is unavailable. Showing teams already on this device." }
        } catch {
            if !Task.isCancelled { loading = false }
        }
    }

    private func lookupExact(_ number: Int?, api: FTCScoutAPIClient) async -> FTCTeam? {
        guard let number else { return nil }
        return try? await api.team(number: number).value
    }
}

struct BookmarkTeamButton: View {
    let team: SavedTeam
    var onChange: () -> Void = {}
    @Environment(\.savedTeams) private var saved
    @State private var failed = false

    var body: some View {
        if let saved {
            let active = saved.contains(team.number)
            Button {
                if saved.set(team, active: !active) { onChange() }
                else { failed = true }
            } label: {
                Image(systemName: active ? "bookmark.fill" : "bookmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(DS.Color.accent)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(active ? "Remove saved team \(String(team.number))" : "Save team \(String(team.number))")
            .alert("Couldn’t update the watchlist", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            }
        }
    }
}

struct TeamDirectoryProfile: View {
    let team: SavedTeam
    @Environment(CompetitionWorkspace.self) private var competition
    @State private var appearances: ScoutFeed<[FTCParticipation]>?
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        if let event = competition.selected {
            let detail = competition.detail
            TeamProfileView(number: team.number, event: event,
                directory: TeamDirectory(names: (detail?.directory.names ?? [:]).merging([team.number: team.name]) { current, _ in current }),
                stats: detail?.standings?.value.first { $0.teamNumber == team.number }?.stats,
                matches: detail?.matches?.value ?? [])
        } else {
            List {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                            Text("#\(String(team.number))").foregroundStyle(DS.Color.accent).monospacedDigit()
                            Text(team.name).font(DS.Font.display)
                            if let region = team.region { Text(region).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        BookmarkTeamButton(team: team)
                    }
                }
                Section("Event Participation · \(String(competition.season))") {
                    if loading { ProgressView("Loading events") }
                    if let error { FormSaveError(message: error) }
                    if let appearances, appearances.value.isEmpty { Text("No events are listed for this season.") }
                    ForEach(appearances?.value ?? []) { entry in
                        NavigationLink(entry.eventCode) { EventParticipationView(participation: entry) }
                    }
                }
            }
            .navigationTitle("Team \(String(team.number))")
            .task(id: competition.season) {
                loading = true
                defer { loading = false }
                do {
                    appearances = try await FTCScoutAPIClient.shared.teamEvents(number: team.number, season: competition.season)
                    error = nil
                } catch { self.error = "Couldn’t load FTCScout event history." }
            }
        }
    }
}
