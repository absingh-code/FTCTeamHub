import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import Foundation
import SwiftData
import XCTest
@testable import FTCTeamHub

final class NativeCollaborationTests: XCTestCase {
    private let emulatorHost = "127.0.0.1"

    @MainActor
    func testNativeClientsShareRecordsAndReplayDurableOutbox() async throws {
        let endpoint = URL(string: "http://\(emulatorHost):9099/")!
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 10
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var ready = false
        var lastFailure = "No response"
        for attempt in 1...3 {
            do {
                let (body, response) = try await session.data(from: endpoint)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(status),
                   String(decoding: body, as: UTF8.self).localizedCaseInsensitiveContains("emulator") {
                    ready = true
                    break
                }
                lastFailure = "Unexpected emulator response (HTTP \(status))"
            } catch {
                lastFailure = error.localizedDescription
            }
            print("Auth emulator readiness attempt \(attempt): \(lastFailure)")
            if attempt < 3 { try await Task.sleep(for: .seconds(2)) }
        }
        guard ready else {
            throw XCTSkip("Firebase Authentication emulator unavailable after three attempts: \(lastFailure)")
        }

        let sender = try await connect("native-sender")
        let scout = try await connect("native-scout")
        XCTAssertNotEqual(sender.uid, scout.uid)
        let access = TeamAccess(id: "native-fixture", name: "Wild Circuits simulator", number: 36611, role: "member")
        let first = try SharedWorkspace(db: sender.db, team: access, uid: sender.uid)
        let second = try SharedWorkspace(db: scout.db, team: access, uid: scout.uid)
        defer { first.stop(); second.stop() }
        second.openChat()
        // Confirm the seeded memberships using the same authenticated native clients.
        for client in [sender, scout] {
            let membership = try await client.db.collection("workspaces").document(access.id)
                .collection("members").document(client.uid).getDocument(source: .server)
            XCTAssertEqual(membership.get("active") as? Bool, true, "Native fixture membership is missing or inactive: \(client.uid)")
        }
        try await until("Both workspaces loaded and the chat listener was ready", timeout: 45, diagnostics: {
            "first.recordsReady=\(first.recordsReady), second.recordsReady=\(second.recordsReady), second.messagesReady=\(second.messagesReady)"
        }) {
            first.recordsReady && second.recordsReady && second.messagesReady
        }

        let message = "Native test " + UUID().uuidString
        try first.enqueueMessage(message)
        try await until("Teammate received an acknowledged chat message") {
            second.messages.contains { $0.text == message && $0.sender == sender.uid && $0.delivery == .sent }
        }

        let task = TaskItem(title: "Native task " + UUID().uuidString, assignedToID: scout.uid)
        let taskID = task.id
        first.container.mainContext.insert(task)
        try first.save(first.container.mainContext)
        try await until("Teammate received the task") { try self.task(taskID, in: second)?.status == "todo" }

        try await scout.db.disableNetwork()
        try await until("Second device reported its offline state") { !second.online }
        let assigned = try XCTUnwrap(self.task(taskID, in: second))
        assigned.status = "done"
        try second.save(second.container.mainContext)
        XCTAssertTrue(second.pending.contains { $0.record?.key == taskID.uuidString })
        second.stop()

        let reopened = try SharedWorkspace(db: scout.db, team: access, uid: scout.uid)
        defer { reopened.stop() }
        XCTAssertTrue(reopened.pending.contains { $0.record?.key == taskID.uuidString })
        try await scout.db.enableNetwork()
        try await until("First device received the second device's restored update") {
            try self.task(taskID, in: first)?.status == "done" && reopened.pending.isEmpty
        }
    }

    @MainActor
    private func connect(_ name: String) async throws -> (uid: String, db: Firestore) {
        let options = FirebaseOptions(googleAppID: "1:1234567890:ios:0123456789abcdef", gcmSenderID: "1234567890")
        options.projectID = "demo-ftcteamhub"
        options.apiKey = "demo-emulator-key"
        let instance = name + "-" + UUID().uuidString
        FirebaseApp.configure(name: instance, options: options)
        let app = try XCTUnwrap(FirebaseApp.app(name: instance))
        let auth = Auth.auth(app: app)
        auth.useEmulator(withHost: emulatorHost, port: 9099)
        let claims = ["sub": name, "email": name + "@example.test", "email_verified": true, "name": name] as [String: Any]
        let token = String(decoding: try JSONSerialization.data(withJSONObject: claims), as: UTF8.self)
        let result = try await auth.signIn(with: GoogleAuthProvider.credential(withIDToken: token, accessToken: ""))
        XCTAssertTrue(result.user.isEmailVerified)
        let db = Firestore.firestore(app: app)
        let settings = db.settings
        settings.host = "\(emulatorHost):8080"
        settings.isSSLEnabled = false
        settings.cacheSettings = MemoryCacheSettings()
        db.settings = settings
        return (result.user.uid, db)
    }

    @MainActor
    private func task(_ id: UUID, in workspace: SharedWorkspace) throws -> TaskItem? {
        try workspace.container.mainContext.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first
    }

    private struct ReadinessTimeout: LocalizedError {
        let details: String
        var errorDescription: String? { details }
    }

    @MainActor
    private func until(_ description: String, timeout: TimeInterval = 16, diagnostics: () -> String = { "" }, _ condition: () throws -> Bool) async throws {
        let limit = Date.now.addingTimeInterval(timeout)
        repeat {
            if try condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        } while Date.now < limit
        throw ReadinessTimeout(details: "\(description) timed out after \(timeout)s. \(diagnostics())")
    }
}
