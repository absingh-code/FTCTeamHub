import Foundation
import CryptoKit
import Network
import Observation

enum ConnectionState {
    case checking, available, offline
}

@MainActor
@Observable
final class CompetitionWorkspace {
    let teamNumber: Int
    private let selectionScope: String
    private let packetFolder: URL?
    var seasons: [Int] { Array((2019...max(2026, max(season, Calendar.current.component(.year, from: .now)))).reversed()) }
    var season = 2026 {
        didSet {
            if oldValue != season {
                UserDefaults.standard.set(season, forKey: "season-" + selectionScope)
                events = nil
                selected = nil
                eventError = nil
                detail = nil
            }
        }
    }
    private(set) var events: ScoutFeed<[FTCEvent]>?
    private(set) var eventError: String?
    private(set) var loadingEvents = false
    private(set) var selected: FTCEvent?
    private(set) var followed: [FTCEvent] = []
    private(set) var detail: EventDetail?
    private(set) var loadingDetail = false

    private(set) var connection = ConnectionState.checking
    private let monitor = NWPathMonitor()

    init(teamNumber: Int = 36611, scope: String = "preview", packetFolder: URL? = nil) {
        self.teamNumber = teamNumber
        selectionScope = scope
        self.packetFolder = packetFolder
        let retained = UserDefaults.standard.integer(forKey: "season-" + scope)
        if (2019...2100).contains(retained) { season = retained }
        if let data = UserDefaults.standard.data(forKey: "followed-events-" + scope) {
            followed = (try? JSONDecoder().decode([FTCEvent].self, from: data)) ?? []
        }
        monitor.pathUpdateHandler = { [weak self] path in
            let state: ConnectionState = path.status == .satisfied ? .available : .offline
            Task { @MainActor in self?.connection = state }
        }
        monitor.start(queue: DispatchQueue(label: "FTCScout.network"))
    }

    deinit { monitor.cancel() }

    private let api = FTCScoutAPIClient.shared
    private var eventRequest = UUID()
    private var detailRequest = UUID()

    #if DEBUG
    private var usesFixture = false

    func setFixture(event: FTCEvent, matches: [FTCMatch], names: [Int: String]) {
        usesFixture = true
        selected = event
        events = ScoutFeed(value: [event], fetchedAt: .now, fallback: false)
        detail = EventDetail(matches: ScoutFeed(value: matches, fetchedAt: .now, fallback: false),
                             names: ScoutFeed(value: names, fetchedAt: .now, fallback: false))
    }
    #endif

    struct EventDetail: Codable {
        var matches: ScoutFeed<[FTCMatch]>?
        var standings: ScoutFeed<[FTCParticipation]>?
        var names: ScoutFeed<[Int: String]>?
        var matchesError: String?
        var standingsError: String?
        var namesError: String?

        var directory: TeamDirectory { TeamDirectory(names: names?.value ?? [:]) }
        var hasError: Bool { matchesError != nil || standingsError != nil || namesError != nil }
        var hasCachedData: Bool {
            matches?.fallback == true || standings?.fallback == true || names?.fallback == true
        }
        var lastUpdated: Date? {
            [matches?.fetchedAt, standings?.fetchedAt, names?.fetchedAt].compactMap { $0 }.min()
        }
    }

    struct OfflinePacket: Codable {
        let event: FTCEvent
        let capturedAt: Date
        let detail: EventDetail
        let assignments: [String]

        var scheduleText: String {
            var format = Date.FormatStyle(date: .abbreviated, time: .shortened)
            format.timeZone = event.zone
            let source = detail.matches?.fetchedAt.formatted(format) ?? "Unavailable"
            var rows = [event.name, "FTCScout schedule retrieved \(source)",
                        "Prepared \(capturedAt.formatted(format)) · \(event.zone.identifier)"]
            for match in detail.matches?.value ?? [] {
                let time = match.scheduledDate?.formatted(format) ?? "Time pending"
                let teams = match.teamNumbers.map { detail.directory.label($0) }.joined(separator: ", ")
                rows.append("\(match.label) · \(time) · \(teams)")
            }
            return rows.joined(separator: "\n")
        }
    }

    func offlinePacket(for event: FTCEvent) -> OfflinePacket? {
        guard let url = packetURL(for: event), let data = try? Data(contentsOf: url),
              let packet = try? JSONDecoder().decode(OfflinePacket.self, from: data),
              packet.event.id == event.id else { return nil }
        return packet
    }

    func preparePacket(for event: FTCEvent, assignments: [String]) async throws -> OfflinePacket {
        guard let url = packetURL(for: event), selected?.id == event.id else {
            throw WorkspaceError.message("Select this event in Events before downloading it.")
        }
        await loadSelected(refresh: true)
        guard selected?.id == event.id, let detail, detail.matches != nil else {
            throw WorkspaceError.message("The schedule couldn’t be retrieved. Connect and try again.")
        }
        let packet = OfflinePacket(event: event, capturedAt: .now, detail: detail, assignments: assignments)
        do {
            try JSONEncoder().encode(packet).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            throw WorkspaceError.message("The event packet couldn’t be saved on this device.")
        }
        return packet
    }

    private func packetURL(for event: FTCEvent) -> URL? {
        let key = SHA256.hash(data: Data(event.id.utf8)).map { String(format: "%02x", $0) }.joined()
        return packetFolder?.appendingPathComponent("event-\(key).json")
    }

    var upcomingMatch: FTCMatch? {
        detail?.matches?.value.filter { match in
            !match.isPlayed && match.actualDate == nil &&
            match.teamNumbers.contains(teamNumber) &&
            (match.scheduledDate.map { $0 >= .now } ?? true)
        }
        .min { ($0.scheduledDate ?? .distantFuture, $0.id) < ($1.scheduledDate ?? .distantFuture, $1.id) }
    }

    func choose(_ event: FTCEvent) {
        if event.id != selected?.id { detail = nil }
        selected = event
        UserDefaults.standard.set(event.id, forKey: selectionKey(event.season))
        UserDefaults.standard.set(try? JSONEncoder().encode(event), forKey: selectionKey(event.season) + "-snapshot")
    }

    func toggleFollow(_ event: FTCEvent) {
        if let index = followed.firstIndex(where: { $0.id == event.id }) { followed.remove(at: index) }
        else { followed.append(event) }
        UserDefaults.standard.set(try? JSONEncoder().encode(followed), forKey: "followed-events-" + selectionScope)
    }

    func loadEvents(refresh: Bool = false) async {
        #if DEBUG
        guard !usesFixture else { return }
        #endif
        let request = UUID()
        eventRequest = request
        let year = season
        if selected == nil,
           let data = UserDefaults.standard.data(forKey: selectionKey(year) + "-snapshot"),
           let retained = try? JSONDecoder().decode(FTCEvent.self, from: data), retained.season == year {
            selected = retained
        }
        loadingEvents = true
        eventError = nil
        defer { if eventRequest == request { loadingEvents = false } }

        do {
            let feed = try await api.events(team: teamNumber, season: year, refresh: refresh)
            guard request == eventRequest, year == season else { return }
            events = feed
            if let active = selected {
                if let matching = feed.value.first(where: { $0.id == active.id }) { selected = matching }
            } else {
                let pref = UserDefaults.standard.string(forKey: selectionKey(year))
                let choice = feed.value.first { $0.id == pref }
                    ?? feed.value.first { $0.isCurrent }
                    ?? feed.value.first { ($0.firstDay ?? "") >= Date.now.formatted(.iso8601.year().month().day()) }
                    ?? feed.value.last
                if let choice {
                    choose(choice)
                } else {
                    selected = nil
                    detail = nil
                }
            }
        } catch {
            guard request == eventRequest, year == season else { return }
            eventError = error.localizedDescription
        }
    }

    private func selectionKey(_ year: Int) -> String { "event-\(selectionScope)-\(year)" }

    func refreshIfStale() async {
        guard connection == .available, !loadingEvents, !loadingDetail else { return }
        if events?.isStale != false {
            await loadEvents(refresh: true)
        }
        if selected != nil, detail?.matches?.isStale != false {
            await loadSelected(refresh: true)
        }
    }

    func loadSelected(refresh: Bool = false) async {
        #if DEBUG
        guard !usesFixture else { return }
        #endif
        let request = UUID()
        detailRequest = request
        guard let event = selected else {
            loadingDetail = false
            return
        }
        if detail == nil, let packet = offlinePacket(for: event) { detail = packet.detail }
        loadingDetail = true
        defer { if detailRequest == request { loadingDetail = false } }

        async let matches = capture { try await self.api.matches(event: event, refresh: refresh) }
        async let standings = capture { try await self.api.standings(event: event, refresh: refresh) }
        async let names = capture { try await self.api.names(event: event, refresh: refresh) }

        let (matchResult, standingResult, nameResult) = await (matches, standings, names)
        guard request == detailRequest, selected?.id == event.id else { return }
        var snapshot = detail ?? EventDetail()
        switch matchResult {
        case .success(let feed): snapshot.matches = feed; snapshot.matchesError = nil
        case .failure(let error): snapshot.matchesError = error.localizedDescription
        }
        switch standingResult {
        case .success(let feed): snapshot.standings = feed; snapshot.standingsError = nil
        case .failure(let error): snapshot.standingsError = error.localizedDescription
        }
        switch nameResult {
        case .success(let feed): snapshot.names = feed; snapshot.namesError = nil
        case .failure(let error): snapshot.namesError = error.localizedDescription
        }
        detail = snapshot
    }

    private func capture<T: Sendable>(_ operation: () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await operation()) }
        catch { return .failure(error) }
    }
}
