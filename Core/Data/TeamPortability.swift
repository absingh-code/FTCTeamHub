import FirebaseFirestore
import Foundation

struct SeasonChange: Identifiable {
    let previous: Int
    let active: Int
    let date: Date
    var id: Int { active }
}

extension SharedWorkspace {
    func exportConfirmedWorkspace() async throws -> LegacyArchive {
        guard team.canCoordinate, online else {
            throw WorkspaceError.message("Connect with lead access to export team records.")
        }
        let membership = try await tenant.collection("members").document(uid).getDocument(source: .server)
        guard membership.get("active") as? Bool == true,
              let role = membership.get("role") as? String, ["admin", "mentor"].contains(role) else {
            throw WorkspaceError.message("Your account no longer has permission to export the workspace.")
        }
        let snapshot = try await tenant.collection("records").getDocuments(source: .server)
        guard !snapshot.metadata.isFromCache, !snapshot.metadata.hasPendingWrites else {
            throw WorkspaceError.message("Wait for team records to finish syncing before exporting.")
        }
        let records: [[String: Any]] = snapshot.documents.compactMap { doc in
            guard doc.get("deleted") as? Bool == false, let kind = doc.get("kind") as? String,
                  SharedRecordKind(rawValue: kind) != nil, let key = doc.get("key") as? String,
                  let author = doc.get("author") as? String, let actor = doc.get("actor") as? String,
                  let revision = doc.get("revision") as? String, let data = doc.get("data") as? [String: Any],
                  JSONSerialization.isValidJSONObject(data) else { return nil }
            return ["id": doc.documentID, "kind": kind, "key": key, "author": author, "actor": actor,
                    "revision": revision, "data": data]
        }
        let payload: [String: Any] = [
            "format": "Wild Circuits Team Hub workspace", "schemaVersion": 1, "workspace": team.id,
            "teamNumber": team.number, "exportedAt": Date.now.ISO8601Format(),
            "recordDates": "seconds since 2001-01-01T00:00:00Z",
            "media": "Video clips are stored in the importing member’s on-device library.", "records": records
        ]
        return LegacyArchive(bytes: try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]))
    }

    func seasonHistory() async throws -> [SeasonChange] {
        guard team.canCoordinate, online else {
            throw WorkspaceError.message("Connect with lead access to view season history.")
        }
        let history = try await tenant.collection("seasonHistory").order(by: "active", descending: true)
            .limit(to: 12).getDocuments(source: .server)
        return history.documents.compactMap { doc in
            guard let active = doc.get("active") as? Int, let previous = doc.get("previous") as? Int,
                  let date = doc.get("updatedAt") as? Timestamp else { return nil }
            return SeasonChange(previous: previous, active: active, date: date.dateValue())
        }
    }

    func advanceSeason(from previous: Int) async throws {
        guard team.canCoordinate, online, previous < 2100 else {
            throw WorkspaceError.message("Connect with lead access to start the next season.")
        }
        let settings = tenant.collection("settings").document("season")
        let value = try await settings.getDocument(source: .server)
        guard (value.get("active") as? Int ?? 2026) == previous else {
            throw WorkspaceError.message("A teammate changed the active season. Refresh the workspace and try again.")
        }
        let next = previous + 1
        let db = settings.firestore
        let batch = db.batch()
        let fields: [String: Any] = ["active": next, "previous": previous, "actor": uid, "updatedAt": FieldValue.serverTimestamp()]
        batch.setData(fields, forDocument: settings)
        batch.setData(fields, forDocument: tenant.collection("seasonHistory").document(String(next)))
        try await batch.commit()
    }
}
