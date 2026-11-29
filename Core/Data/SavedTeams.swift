import FirebaseFirestore
import Foundation
import SwiftUI

struct SavedTeam: Codable, Identifiable, Equatable {
    let number: Int
    let name: String
    let region: String?
    var id: Int { number }
}

struct TeamSearchTerm: Equatable {
    let text: String

    init(_ input: String) {
        var value = input.trimmed
        if value.range(of: #"^FTC[\s#]*[0-9]"#, options: [.regularExpression, .caseInsensitive]) != nil {
            value = String(value.dropFirst(3)).trimmed
        }
        if value.hasPrefix("#") { value = String(value.dropFirst()).trimmed }
        text = value
    }

    var exactNumber: Int? {
        guard !text.isEmpty, text.allSatisfy(\.isASCII), text.allSatisfy(\.isNumber),
              let n = Int(text), (1...999_999).contains(n) else { return nil }
        return n
    }

    func matches(_ team: SavedTeam) -> Bool {
        text.isEmpty || String(team.number).contains(text) ||
        team.name.localizedCaseInsensitiveContains(text) ||
        team.region?.localizedCaseInsensitiveContains(text) == true
    }

    func ordered(_ teams: [SavedTeam]) -> [SavedTeam] {
        let exact = exactNumber
        return teams.sorted {
            ($0.number == exact ? 0 : 1, $0.number) < ($1.number == exact ? 0 : 1, $1.number)
        }
    }
}

@MainActor
@Observable
final class SavedTeamsStore {
    struct Change: Codable {
        let team: SavedTeam
        let active: Bool
        let id: String
    }

    struct Snapshot: Codable {
        var teams: [Int: SavedTeam] = [:]
        var pending: [Int: Change] = [:]
    }

    private let url: URL?
    private let collection: CollectionReference?
    private var listener: ListenerRegistration?
    private var running = true
    private var flushing = false
    private var ready = false
    private var online = false
    private var snapshot = Snapshot()
    private(set) var error: String?

    var teams: [SavedTeam] {
        var result = snapshot.teams
        for change in snapshot.pending.values {
            result[change.team.number] = change.active ? change.team : nil
        }
        return result.values.sorted { $0.number < $1.number }
    }

    var pendingCount: Int { snapshot.pending.count }
    func contains(_ number: Int) -> Bool { snapshot.pending[number]?.active ?? (snapshot.teams[number] != nil) }

    init(url: URL? = nil, collection: CollectionReference? = nil) {
        self.url = url
        self.collection = collection
        if let url, FileManager.default.fileExists(atPath: url.path) {
            do { snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: url)) }
            catch { self.error = "Couldn’t load saved teams on this device." }
        }
    }

    @discardableResult
    func set(_ team: SavedTeam, active: Bool) -> Bool {
        guard running else { return false }
        var next = snapshot
        if collection == nil {
            next.teams[team.number] = active ? team : nil
        } else {
            next.pending[team.number] = Change(team: team, active: active, id: UUID().uuidString)
        }
        guard persist(next) else { return false }
        flush()
        return true
    }

    func connect() {
        guard running, let collection else { return }
        listener?.remove()
        ready = false
        online = false
        listener = collection.addSnapshotListener(includeMetadataChanges: true) { [weak self] value, error in
            Task { @MainActor in
                guard let self, self.running else { return }
                if error != nil {
                    self.error = "Couldn’t sync saved teams."
                    return
                }
                guard let value else { return }
                self.online = !value.metadata.isFromCache
                guard self.online else { return }
                var next = self.snapshot
                next.teams = [:]
                for doc in value.documents where !doc.metadata.hasPendingWrites {
                    guard let number = Int(doc.documentID) else { continue }
                    if let change = next.pending[number], doc.get("operation") as? String == change.id {
                        next.pending[number] = nil
                    }
                    if doc.get("active") as? Bool == true, let name = doc.get("name") as? String {
                        next.teams[number] = SavedTeam(number: number, name: name, region: doc.get("region") as? String)
                    }
                }
                if self.persist(next) {
                    self.ready = true
                    self.flush()
                }
            }
        }
    }

    func stop() {
        running = false
        listener?.remove()
        listener = nil
    }

    func resumePendingWrites() { flush() }

    private func persist(_ value: Snapshot) -> Bool {
        do {
            if let url {
                try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            snapshot = value
            error = nil
            return true
        } catch {
            self.error = "Couldn’t save the watchlist on this device."
            return false
        }
    }

    private func flush() {
        guard let collection, running, ready, online, !flushing else { return }
        flushing = true
        Task {
            defer { flushing = false }
            while running, online, let change = snapshot.pending.values.first {
                var data: [String: Any] = [
                    "name": String(change.team.name.prefix(160)), "active": change.active,
                    "operation": change.id, "updatedAt": FieldValue.serverTimestamp()
                ]
                if let region = change.team.region { data["region"] = String(region.prefix(160)) }
                do {
                    try await collection.document(String(change.team.number)).setData(data)
                    guard running else { return }
                    var next = snapshot
                    if next.pending[change.team.number]?.id == change.id {
                        next.pending[change.team.number] = nil
                        next.teams[change.team.number] = change.active ? change.team : nil
                        guard persist(next) else { return }
                    }
                } catch {
                    guard running else { return }
                    self.error = "Saved here. Reopen Teams to retry sync."
                    return
                }
            }
        }
    }
}

private enum SavedTeamsKey: EnvironmentKey {
    static let defaultValue: SavedTeamsStore? = nil
}

extension EnvironmentValues {
    var savedTeams: SavedTeamsStore? {
        get { self[SavedTeamsKey.self] }
        set { self[SavedTeamsKey.self] = newValue }
    }
}
