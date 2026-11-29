import FirebaseFirestore
import Foundation

enum MessageReportReason: String, CaseIterable, Identifiable {
    case harassment = "Harassment or bullying"
    case privacy = "Private information"
    case safety = "Safety concern"
    case other = "Other concern"
    var id: Self { self }
}

struct WorkspaceMessageReport: Identifiable {
    let id: String
    let date: Date
    let reason: String
    let messageID: String
}

extension SharedWorkspace {
    private var mutedSendersURL: URL { privateFolder.appendingPathComponent("muted-senders.json") }

    func loadMutedSenders() -> Set<String> {
        guard let data = try? Data(contentsOf: mutedSendersURL) else { return [] }
        return (try? JSONDecoder().decode(Set<String>.self, from: data)) ?? []
    }

    func saveMutedSenders(_ senders: Set<String>) throws {
        try JSONEncoder().encode(senders).write(to: mutedSendersURL,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func report(_ message: WorkspaceMessage, reason: MessageReportReason) async throws {
        guard online, message.delivery == .sent, message.sender != uid else {
            throw WorkspaceError.message("Connect to the workspace before reporting this message.")
        }
        let report = tenant.collection("messageReports").document(message.id + ":" + uid)
        if try await report.getDocument(source: .server).exists { return }
        try await report.setData(["messageID": message.id, "reporter": uid, "reason": reason.rawValue,
                                  "status": "open", "createdAt": FieldValue.serverTimestamp()])
    }

    func pendingMessageReports() async throws -> [WorkspaceMessageReport] {
        guard online, team.canCoordinate else { throw WorkspaceError.message("Connect with lead access to review reports.") }
        let snapshot = try await tenant.collection("messageReports").whereField("status", isEqualTo: "open")
            .limit(to: 50).getDocuments(source: .server)
        return snapshot.documents.compactMap { doc in
            guard let reason = doc.get("reason") as? String, let message = doc.get("messageID") as? String,
                  let date = doc.get("createdAt") as? Timestamp else { return nil }
            return WorkspaceMessageReport(id: doc.documentID, date: date.dateValue(), reason: reason, messageID: message)
        }.sorted { $0.date < $1.date }
    }

    func reportedMessage(_ item: WorkspaceMessageReport) async throws -> String? {
        guard online, team.canCoordinate else { throw WorkspaceError.message("Connect with lead access to review reports.") }
        return try await tenant.collection("messages").document(item.messageID).getDocument(source: .server).get("text") as? String
    }

    func completeReview(_ item: WorkspaceMessageReport, note: String) async throws {
        guard online, team.canCoordinate else { throw WorkspaceError.message("Connect with lead access to resolve reports.") }
        try await tenant.collection("messageReports").document(item.id).updateData([
            "status": "reviewed", "reviewedBy": uid, "reviewedAt": FieldValue.serverTimestamp(),
            "reviewNote": String(note.trimmed.prefix(1000))
        ])
    }

    func didAcknowledge(_ notice: WorkspaceMessage) async throws -> Bool {
        guard online else { throw WorkspaceError.message("Connect to check your acknowledgement.") }
        return try await acknowledgement(notice).getDocument(source: .server).exists
    }

    func acknowledge(_ notice: WorkspaceMessage) async throws {
        guard online, notice.requiresAcknowledgement else { throw WorkspaceError.message("Connect to acknowledge this announcement.") }
        if try await didAcknowledge(notice) { return }
        try await acknowledgement(notice).setData(["createdAt": FieldValue.serverTimestamp()])
    }

    private func acknowledgement(_ notice: WorkspaceMessage) -> DocumentReference {
        tenant.collection("announcements").document(notice.id).collection("acknowledgements").document(uid)
    }
}
