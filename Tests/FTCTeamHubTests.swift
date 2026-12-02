import Foundation
import SwiftData
import XCTest
@testable import FTCTeamHub

final class FTCTeamHubTests: XCTestCase {
    func testOperationsTagsAndBatteryInput() {
        XCTAssertTrue(OperationsProjection.matches([" Subsystem: Intake "], category: "subsystem: intake"))
        XCTAssertFalse(OperationsProjection.matches(["Intake"], category: OperationsProjection.subsystemTag("Intake")))
        XCTAssertEqual(OperationsProjection.batteryValue("12,45"), 12.45)
        XCTAssertNil(OperationsProjection.batteryValue("nan"))
        XCTAssertNil(OperationsProjection.batteryValue("-1"))
        XCTAssertNil(OperationsProjection.batteryValue("not a reading"))
    }

    func testVerificationCooldownClampsBeforeIntegerConversion() {
        let now = Date()
        XCTAssertEqual(VerificationCooldown.seconds(until: .distantPast, now: now), 0)
        XCTAssertEqual(VerificationCooldown.seconds(until: now.addingTimeInterval(4.2), now: now), 5)
        XCTAssertEqual(VerificationCooldown.seconds(until: .distantFuture, now: now), 60)
        XCTAssertEqual(VerificationCooldown.seconds(until: Date(timeIntervalSinceReferenceDate: .infinity), now: now), 0)
    }

    func testInventoryQRRejectsInvalidPayloadsAndPreservesLegacyIDs() {
        let id = UUID()
        XCTAssertEqual(InventoryQR.identifier(InventoryQR.payload(id)), id)
        XCTAssertEqual(InventoryQR.identifier(id.uuidString), id)
        XCTAssertNil(InventoryQR.identifier("https://example.invalid"))
        XCTAssertNil(InventoryQR.identifier("ftcteamhub:item:invalid"))
    }

    private let event = FTCEvent(season: 2026, code: "USNJSOM3", name: "Test meet", start: "2026-11-15",
                                 end: "2026-11-15", timezone: "America/New_York", location: nil, modifiedRules: nil)

    @MainActor
    func testWatchlistReopensAndNormalizesTheExactTeam() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("watchlist.json")
        let team = SavedTeam(number: 36611, name: "Wild Circuits", region: nil)
        XCTAssertTrue(SavedTeamsStore(url: url).set(team, active: true))
        XCTAssertEqual(TeamSearchTerm(" FTC #36611 ").exactNumber, team.number)
        let reopened = SavedTeamsStore(url: url)
        XCTAssertEqual(reopened.teams, [team])
        XCTAssertTrue(reopened.set(team, active: false))
        XCTAssertFalse(SavedTeamsStore(url: url).contains(team.number))
    }

    @MainActor
    func testPracticeProjectionKeepsTrialsIndependentAndExcludesIncompleteAttempts() throws {
        let schema = WorkspaceStore.current
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext
        let session = UUID()
        for (outcome, seconds) in [("Success", 4.0), ("Miss", 8.0), ("Incomplete", 99.0)] {
            let trial = PracticeTrial(sessionID: session, outcome: outcome, duration: seconds, note: "", author: "scout")
            let record = try XCTUnwrap(SharedRecord.capture(trial))
            try record.apply(in: context, deleted: false)
        }
        try context.save()
        let rows = try context.fetch(FetchDescriptor<PracticeTrial>())
        XCTAssertEqual(rows.count, 3)
        let results = PracticeResults(trials: rows)
        XCTAssertEqual(results.completed, 2)
        XCTAssertEqual(results.successes, 1)
        XCTAssertEqual(results.medianSeconds, 6.0)
    }

    func testPartialMatchLeavesMissingFieldsUnknown() throws {
        let match = try decodeMatch("""
            {"eventSeason":2026,"eventCode":"USNJSOM3","id":10006,"hasBeenPlayed":false,"tournamentLevel":"Quals"}
            """)
        XCTAssertEqual(match.key.id, "2026:USNJSOM3:10006")
        XCTAssertEqual(match.label, "Qualification 6")
        XCTAssertFalse(match.isPlayed)
        XCTAssertNil(match.scheduledDate)
        XCTAssertNil(match.scores)
        XCTAssertEqual(match.teamNumbers, [])
    }

    func testPlayedZeroScoreIsDifferentFromMissingScore() throws {
        let match = try decodeMatch("""
            {"eventSeason":2026,"eventCode":"USNJSOM3","id":10006,"hasBeenPlayed":true,
             "scheduledStartTime":"2026-11-15T16:30:00.000Z","actualStartTime":"2026-11-15T16:32:00Z",
             "scores":{"red":{"totalPoints":0},"blue":null},
             "teams":[{"teamNumber":36611,"alliance":"Red","station":"One"},{"teamNumber":1,"alliance":"Blue","station":"NotOnField"}]}
            """)
        XCTAssertTrue(match.isPlayed)
        XCTAssertEqual(match.teamNumbers, [36611])
        XCTAssertEqual(match.scores?.red?.totalPoints, 0)
        XCTAssertNil(match.scores?.blue?.totalPoints)
        XCTAssertEqual(match.actualDate?.timeIntervalSince(try XCTUnwrap(match.scheduledDate)), 120)
    }

    func testFTCScoutCacheDeduplicatesAndSurvivesNetworkLoss() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ScoutStub.self]
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let client = FTCScoutAPIClient(session: URLSession(configuration: config), cacheDirectory: folder)
        ScoutStub.setBody("""
            [{"eventSeason":2026,"eventCode":"USNJSOM3","id":10006,"hasBeenPlayed":false}]
            """)

        async let first = client.matches(event: event, refresh: true)
        async let second = client.matches(event: event, refresh: true)
        let (a, b) = try await (first, second)
        XCTAssertEqual(a.value, b.value)
        XCTAssertEqual(ScoutStub.requests, 1)

        ScoutStub.setBody("{ \"message\": \"invalid schema\" }")
        let restoredClient = FTCScoutAPIClient(session: URLSession(configuration: config), cacheDirectory: folder)
        let cached = try await restoredClient.matches(event: event, refresh: true)
        XCTAssertTrue(cached.fallback)
        XCTAssertEqual(cached.value, a.value)
    }

    @MainActor
    func testDraftAndSubmissionReopenWithoutCreatingDuplicate() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("scout.store")
        let match = try decodeMatch("""
            {"eventSeason":2026,"eventCode":"USNJSOM3","id":10006,"tournamentLevel":"Quals"}
            """)
        let target = ScoutTarget(match: match, team: 36611)
        let key = match.key.entryID(team: 36611, author: "scout-a")

        do {
            let container = try WorkspaceStore.open(at: url)
            let draft = MatchObservation(target: target, author: "scout-a")
            XCTAssertFalse(draft.hasObservations)
            XCTAssertEqual(draft.schemaVersion, 1)
            draft.gardenPieces = 0
            XCTAssertTrue(draft.hasObservations)
            container.mainContext.insert(draft)
            try container.mainContext.save()
        }
        do {
            let container = try WorkspaceStore.open(at: url)
            let fetch = FetchDescriptor<MatchObservation>(predicate: #Predicate { $0.identity == key })
            let rows = try container.mainContext.fetch(fetch)
            XCTAssertEqual(rows.count, 1)
            let draft = try XCTUnwrap(rows.first)
            XCTAssertEqual(draft.gardenPieces, 0)
            XCTAssertNil(draft.autoHiveTips)
            XCTAssertNil(draft.submittedAt)
            XCTAssertNotEqual(key, match.key.entryID(team: 36611, author: "scout-b"))
            draft.submittedAt = .now
            try container.mainContext.save()
        }
        let container = try WorkspaceStore.open(at: url)
        let saved = try container.mainContext.fetch(FetchDescriptor<MatchObservation>())
        XCTAssertEqual(saved.count, 1)
        XCTAssertNotNil(saved.first?.submittedAt)
    }

    @MainActor
    func testLegacyStoreRemainsReadableAndNeedsMatchingAuthor() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("legacy.store")
        let config = ModelConfiguration(schema: WorkspaceStore.legacy, url: url, cloudKitDatabase: .none)
        do {
            let db = try ModelContainer(for: WorkspaceStore.legacy, configurations: [config])
            db.mainContext.insert(ScoutingRecord(matchNumber: 6, teamScouted: 36611, authorID: "original", autoScore: 5))
            db.mainContext.insert(TaskItem(title: "Check the drivetrain"))
            try db.mainContext.save()
        }
        XCTAssertFalse(try WorkspaceStore.legacyBelongs(to: "different", configuration: config))
        XCTAssertTrue(try WorkspaceStore.legacyBelongs(to: "original", configuration: config))
        let upgraded = try WorkspaceStore.open(at: url)
        XCTAssertEqual(try upgraded.mainContext.fetch(FetchDescriptor<ScoutingRecord>()).first?.autoScore, 5)
        XCTAssertEqual(try upgraded.mainContext.fetch(FetchDescriptor<TaskItem>()).first?.title, "Check the drivetrain")
    }

    @MainActor
    func testChecklistProgressStaysWithOneRun() throws {
        let base = try XCTUnwrap(ChecklistDefinition.defaults.first { $0.id == "pre-match" })
        let first = try decodeMatch("""
            {"eventSeason":2026,"eventCode":"USNJSOM3","id":10006}
            """)
        let second = try decodeMatch("""
            {"eventSeason":2026,"eventCode":"USNJSOM3","id":10007}
            """)
        let a = ChecklistRun(template: base, eventID: event.id, match: first)
        let b = ChecklistRun(template: base, eventID: event.id, match: second)
        a.completedIndices = Array(base.items.indices)
        XCTAssertTrue(a.readyToComplete)
        XCTAssertFalse(b.readyToComplete)
        XCTAssertNotEqual(a.matchKey, b.matchKey)
    }

    func testCSVQuotesNewlinesAndFormulaPrefixes() {
        XCTAssertEqual(CSVExporter.escape("a,b"), "\"a,b\"")
        XCTAssertEqual(CSVExporter.escape("a\"b"), "\"a\"\"b\"")
        XCTAssertEqual(CSVExporter.escape("line\nnext"), "\"line\nnext\"")
        XCTAssertEqual(CSVExporter.escape(" =1+1"), "\"' =1+1\"")
    }

    @MainActor
    func testSharedTaskProjectionPreservesStableIdentifierAndAssignments() throws {
        let schema = WorkspaceStore.current
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        let task = TaskItem(title: "Check the drivetrain", assignedToID: "scout-a", priority: "high",
                            deadline: Date(timeIntervalSinceReferenceDate: 500), tags: ["Electrical"])
        let first = try XCTUnwrap(SharedRecord.capture(task))
        try first.apply(in: container.mainContext, deleted: false)
        try container.mainContext.save()
        task.status = "done"
        let second = try XCTUnwrap(SharedRecord.capture(task))
        XCTAssertEqual(first.id, second.id)
        try second.apply(in: container.mainContext, deleted: false)
        try container.mainContext.save()
        let rows = try container.mainContext.fetch(FetchDescriptor<TaskItem>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.assignedToID, "scout-a")
        XCTAssertEqual(rows.first?.status, "done")
        XCTAssertEqual(rows.first?.deadline, task.deadline)
        try second.apply(in: container.mainContext, deleted: true)
        try container.mainContext.save()
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<TaskItem>()).isEmpty)
    }

    func testEventDateDoesNotDisplayProviderISOValue() {
        let event = FTCEvent(season: 2026, code: "USNJSOM3", name: "League Meet",
                             start: "2026-11-15", end: "2026-11-16", timezone: "America/New_York",
                             location: nil, modifiedRules: nil)
        XCTAssertNotNil(event.dateLabel)
        XCTAssertFalse(event.dateLabel?.contains("2026-11-15") ?? true)
        XCTAssertEqual(event.id, "2026:USNJSOM3")
        XCTAssertEqual(TeamDirectory().label(36611), "#36611")
    }

    private func decodeMatch(_ json: String) throws -> FTCMatch {
        try JSONDecoder().decode(FTCMatch.self, from: Data(json.utf8))
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

private final class ScoutStub: URLProtocol {
    private static let lock = NSLock()
    private static var body = Data()
    private static var count = 0

    static var requests: Int { lock.withLock { count } }

    static func setBody(_ json: String) {
        lock.withLock {
            body = Data(json.utf8)
            count = 0
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let bytes = Self.lock.withLock {
            Self.count += 1
            return Self.body
        }
        guard let url = request.url, let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(120)) { [weak self] in
            guard let self else { return }
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: bytes)
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}
