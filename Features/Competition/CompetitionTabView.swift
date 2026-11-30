import SwiftUI

struct CompetitionTabView: View {
    @Environment(CompetitionWorkspace.self) private var workspace
    @Environment(\.savedTeams) private var saved
    @Environment(\.teamWorkspace) private var shared
    @State private var section = SectionKind.schedule
    @State private var search = ""
    @State private var oursOnly = false
    @State private var savedOnly = false
    @State private var qualificationsOnly = false

    enum SectionKind: String, CaseIterable {
        case schedule = "Schedule"
        case standings = "Rankings"
        case teams = "Teams"
        case results = "Results"
    }

    var body: some View {
        @Bindable var workspace = workspace
        NavigationStack {
            List {
                Section {
                    if workspace.connection == .offline {
                        Label("Offline", systemImage: "wifi.slash").font(.footnote).foregroundStyle(.secondary)
                    }
                    Picker("Season", selection: $workspace.season) {
                        ForEach(workspace.seasons, id: \.self) { year in
                            Text(year == 2026 ? "2026–27 · BIOBUZZ" : "\(String(year))–\(String(year + 1))").tag(year)
                        }
                    }
                    if workspace.selected != nil {
                        if let active = workspace.selected {
                            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                                Text(active.name).font(DS.Font.title)
                                if let venue = active.venueLabel { Text(venue).font(.footnote).foregroundStyle(DS.Color.detail) }
                            }
                            .padding(.vertical, DS.Spacing.sm)
                            if let retrieved = workspace.detail?.matches {
                                Label(retrieved.fallback ? "Cached schedule" : "Schedule updated",
                                      systemImage: retrieved.fallback ? "clock.arrow.circlepath" : "clock")
                                    .font(.footnote)
                            }
                        }
                    }
                    if !workspace.loadingEvents || workspace.selected != nil {
                        NavigationLink {
                            EventSelectionView(events: workspace.events?.value ?? [])
                        } label: {
                            Label("Find or Switch Event", systemImage: "calendar")
                        }
                    }
                    if workspace.loadingEvents && workspace.selected == nil {
                        ProgressView("Loading team events")
                    } else if let error = workspace.eventError {
                        DataNotice(title: "Events unavailable", detail: error, icon: "wifi.exclamationmark") {
                            Task { await workspace.loadEvents(refresh: true) }
                        }
                    } else if workspace.events?.value.isEmpty == true && workspace.selected == nil {
                        DataNotice(title: "No events for this season", detail: "Choose another season to see where Wild Circuits competed.", icon: "calendar")
                    }
                }

                Section("Full season") {
                    NavigationLink { TeamCalendarView() } label: { Label("Team Calendar", systemImage: "calendar.badge.clock") }
                    if let events = workspace.events?.value, !events.isEmpty {
                        ForEach(events.sorted { ($0.firstDay ?? "9999") < ($1.firstDay ?? "9999") }) { event in
                            Button { workspace.choose(event); section = .schedule } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(event.name).foregroundStyle(.primary)
                                        Text(event.dateLabel ?? "Dates pending").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if workspace.selected?.id == event.id { Image(systemName: "checkmark.circle.fill") }
                                }
                            }
                        }
                    }
                }

                if let event = workspace.selected {
                    Section {
                        Picker("Event view", selection: $section) {
                            ForEach(SectionKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        if let url = URL(string: "https://ftc-events.firstinspires.org/\(event.season)/\(event.code)") {
                            Link(destination: url) {
                                Label("Official FIRST Event", systemImage: "arrow.up.right.square")
                            }
                        }
                    }
                    if shared != nil, section == .schedule {
                        NavigationLink {
                            List {
                                OfflineEventPacketSection(event: event, directory: workspace.detail?.directory ?? TeamDirectory(names: [:]))
                            }
                            .navigationTitle("Event Packet")
                        } label: { Label("Offline Event Packet", systemImage: "arrow.down.circle") }
                    }

                    if let detail = workspace.detail {
                        eventContent(event, detail: detail)
                        Section {
                            if let updated = detail.lastUpdated {
                                LabeledContent("FTCScout data", value: updated.formatted(date: .abbreviated, time: .shortened))
                            }
                            if detail.hasCachedData || workspace.events?.fallback == true {
                                Label("Showing previously downloaded data", systemImage: "clock.arrow.circlepath")
                                    .foregroundStyle(.secondary)
                            }
                            if detail.hasError {
                                Button("Retry Event Data") { Task { await workspace.loadSelected(refresh: true) } }
                            }
                        }
                        .font(.footnote)
                    } else if workspace.loadingDetail {
                        Section { ProgressView("Loading event data") }
                    }
                }
            }
            .navigationTitle("Events")
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(DS.Color.background)
            .searchable(text: $search, prompt: section == .schedule || section == .results ? "Match or team number" : "Team name or number")
            .refreshable {
                await workspace.loadEvents(refresh: true)
                await workspace.loadSelected(refresh: true)
            }
        }
    }

    @ViewBuilder
    private func eventContent(_ event: FTCEvent, detail: CompetitionWorkspace.EventDetail) -> some View {
        switch section {
        case .schedule, .results:
            Section {
                Toggle("Our team only", isOn: $oursOnly)
                Toggle("Saved teams only", isOn: $savedOnly)
                Toggle("Qualifications only", isOn: $qualificationsOnly)
            }
            Section("Matches") {
                if let error = detail.matchesError {
                    DataNotice(title: "Schedule refresh failed", detail: error, icon: "wifi.exclamationmark")
                }
                if let matches = detail.matches?.value {
                    let filtered = matches.filter { match in
                        (!oursOnly || match.teamNumbers.contains(workspace.teamNumber)) &&
                        (!savedOnly || match.teamNumbers.contains { saved?.contains($0) == true }) &&
                        (section != .results || match.isPlayed) &&
                        (!qualificationsOnly || match.isQualification) &&
                        (search.trimmed.isEmpty || match.label.localizedCaseInsensitiveContains(search.trimmed) ||
                         match.teamNumbers.contains { String($0).contains(search.trimmed) })
                    }
                    if filtered.isEmpty {
                        DataNotice(title: matches.isEmpty ? "Schedule unavailable" : "No matching matches",
                                   detail: matches.isEmpty ? "FTCScout has no matches for this event yet." : "Try changing your filters or search.",
                                   icon: "calendar")
                    }
                    ForEach(filtered) { match in
                        NavigationLink {
                            MatchDetailView(event: event, match: match, directory: detail.directory)
                        } label: {
                            MatchRow(match: match, zone: event.zone, ourTeam: workspace.teamNumber,
                                     highlightNext: match.key.id == workspace.upcomingMatch?.key.id)
                        }
                    }
                }
            }
        case .teams, .standings:
            let numbers = Set((detail.standings?.value ?? []).map(\.teamNumber))
                .union(detail.names?.value.keys.map { $0 } ?? [])
                .union(detail.matches?.value.flatMap(\.teamNumbers) ?? [])
            let standings = (detail.standings?.value ?? []).reduce(into: [Int: FTCParticipation.Stats]()) {
                $0[$1.teamNumber] = $1.stats
            }
            let displayed = numbers.filter { detail.directory.label($0).localizedCaseInsensitiveContains(search.trimmed) || search.trimmed.isEmpty }
                .sorted { a, b in
                    if section == .teams { return a < b }
                    return (standings[a]?.standingRank ?? Int.max, a) < (standings[b]?.standingRank ?? Int.max, b)
                }
            if section == .teams && numbers.count >= 2 {
                Section {
                    NavigationLink {
                        CompareTeamsView(event: event, numbers: numbers.sorted(), directory: detail.directory, standings: standings)
                    } label: {
                        Label("Compare Teams", systemImage: "rectangle.split.2x1")
                    }
                }
            }
            Section(section.rawValue) {
                if let error = detail.standingsError {
                    DataNotice(title: "Rankings unavailable", detail: error, icon: "chart.bar.xaxis")
                } else if let error = detail.namesError {
                    DataNotice(title: "Team names unavailable", detail: error, icon: "person.2")
                }
                if displayed.isEmpty {
                    DataNotice(title: numbers.isEmpty ? "No teams available" : "No matching teams",
                               detail: numbers.isEmpty ? "Check back when a roster is available." : "Try another team name or number.",
                               icon: "person.2")
                }
                ForEach(displayed, id: \.self) { number in
                    HStack {
                        NavigationLink {
                            TeamProfileView(number: number, event: event, directory: detail.directory,
                                            stats: standings[number], matches: detail.matches?.value ?? [])
                        } label: {
                            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                                Text(detail.directory.label(number))
                                if number == workspace.teamNumber { Label("Our team", systemImage: "flag.fill").font(.caption) }
                                if section == .standings {
                                    Text(standings[number]?.standingRank.map { "Rank \($0)" } ?? "Rank pending")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        if section == .teams {
                            Spacer()
                            BookmarkTeamButton(team: SavedTeam(number: number, name: detail.directory.names[number] ?? "Team \(number)", region: nil))
                        }
                    }
                }
            }
        }
    }
}

private struct EventSelectionView: View {
    let events: [FTCEvent]
    @Environment(CompetitionWorkspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var remote: [FTCEvent] = []
    @State private var searching = false
    @State private var searchError = false

    var body: some View {
        let term = search.trimmed
        let visible = (workspace.followed + events + remote).reduce(into: [String: FTCEvent]()) { $0[$1.id] = $1 }
        let shown = visible.values.filter {
            $0.season == workspace.season && (term.isEmpty || remote.contains($0) ||
               [$0.name, $0.code, $0.dateLabel ?? "", $0.venueLabel ?? ""].contains { $0.localizedCaseInsensitiveContains(term) })
        }.sorted { ($0.firstDay ?? "", $0.code) > ($1.firstDay ?? "", $1.code) }
        List {
            if searching { ProgressView("Searching events") }
            if searchError { Text("FTCScout is unavailable. Showing downloaded events.").foregroundStyle(.secondary) }
            if shown.isEmpty && !searching { ContentUnavailableView.search(text: search) }
            ForEach(shown) { event in
                HStack(alignment: .firstTextBaseline) {
                    Button {
                        workspace.choose(event)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                            Text(event.name).foregroundStyle(.primary)
                            if let label = event.dateLabel {
                                Text(label).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                    if event.id == workspace.selected?.id {
                        Image(systemName: "checkmark.circle.fill").accessibilityLabel("Selected")
                    }
                    let followed = workspace.followed.contains { $0.id == event.id }
                    Button {
                        workspace.toggleFollow(event)
                    } label: {
                        Image(systemName: followed ? "bookmark.fill" : "bookmark").frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(followed ? "Unfollow \(event.name)" : "Follow \(event.name)")
                }
            }
        }
        .navigationTitle("Find Events")
        .searchable(text: $search, prompt: "Event name, code or region")
        .task(id: term) {
            remote = []
            searchError = false
            searching = false
            guard term.count >= 2 else { return }
            do {
                try await Task.sleep(for: .milliseconds(280))
                try Task.checkCancellation()
                searching = true
                let found = try await FTCScoutAPIClient.shared.searchEvents(term, season: workspace.season)
                guard !Task.isCancelled else { return }
                remote = found.value
                searching = false
            } catch {
                if !Task.isCancelled { searchError = true; searching = false }
            }
        }
    }
}

struct MatchRow: View {
    let match: FTCMatch
    let zone: TimeZone
    var ourTeam: Int? = nil
    var highlightNext = false
    @Environment(\.savedTeams) private var saved

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack(alignment: .top) {
                Text(match.label).font(.headline)
                Spacer()
                if match.isPlayed {
                    Text("Final").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                } else if highlightNext {
                    Label("Next", systemImage: "arrow.right.circle.fill").font(.footnote.weight(.semibold))
                        .foregroundStyle(DS.Color.accent)
                }
            }
            ForEach(["Red", "Blue"], id: \.self) { alliance in
                let entries = match.teams(on: alliance)
                if !entries.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Text(alliance).font(.caption.weight(.semibold))
                            .foregroundStyle(alliance == "Red" ? Color.red : Color.blue)
                        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                            ForEach(entries, id: \.teamNumber) { entry in
                                if entry.teamNumber == ourTeam {
                                    Label("#\(String(entry.teamNumber))", systemImage: "flag.fill")
                                        .accessibilityLabel("Our team \(String(entry.teamNumber))")
                                } else if saved?.contains(entry.teamNumber) == true {
                                    Label("#\(String(entry.teamNumber))", systemImage: "bookmark.fill")
                                        .accessibilityLabel("Saved team \(String(entry.teamNumber))")
                                } else {
                                    Text("#\(String(entry.teamNumber))")
                                }
                            }
                        }
                        .font(.subheadline.monospacedDigit())
                        Spacer(minLength: 4)
                        if match.isPlayed {
                            let score = alliance == "Red" ? match.scores?.red?.totalPoints : match.scores?.blue?.totalPoints
                            Text(score.map { String($0) } ?? "—")
                                .font(DS.Font.number)
                                .accessibilityLabel(score.map { "\($0) points" } ?? "Score unavailable")
                        }
                    }
                }
            }
            MatchTime(match: match)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .environment(\.timeZone, zone)
        .padding(.vertical, DS.Spacing.xs)
        .accessibilityElement(children: .combine)
    }
}

struct MatchTime: View {
    let match: FTCMatch

    var body: some View {
        if let actual = match.actualDate {
            Text("Started \(actual, format: .dateTime.month(.abbreviated).day().hour().minute())")
        } else if !match.isPlayed, let scheduled = match.scheduledDate {
            Text("Scheduled \(scheduled, format: .dateTime.month(.abbreviated).day().hour().minute())")
        } else if match.isPlayed {
            Text("Actual start unavailable")
        } else {
            Text("Match time unavailable")
        }
    }
}
