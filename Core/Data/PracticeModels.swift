import Foundation
import SwiftData

@Model
final class PracticeSession {
    @Attribute(.unique) var id: UUID
    var season: Int
    var title: String
    var robotRevision: String
    var conditions: String
    var targetPercent: Int
    var created: Date
    var readyBy: String?
    var readyAt: Date?

    init(id: UUID = UUID(), season: Int, title: String, robotRevision: String, conditions: String,
         targetPercent: Int, created: Date = .now) {
        self.id = id
        self.season = season
        self.title = title
        self.robotRevision = robotRevision
        self.conditions = conditions
        self.targetPercent = targetPercent
        self.created = created
    }
}

enum PracticeOutcome: String, CaseIterable, Identifiable {
    case success = "Success", miss = "Miss", incomplete = "Incomplete"
    var id: Self { self }
}

@Model
final class PracticeTrial {
    @Attribute(.unique) var id: UUID
    var sessionID: UUID
    var outcome: String
    var duration: Double?
    var note: String
    var author: String
    var created: Date

    init(id: UUID = UUID(), sessionID: UUID, outcome: String, duration: Double? = nil, note: String,
         author: String, created: Date = .now) {
        self.id = id
        self.sessionID = sessionID
        self.outcome = outcome
        self.duration = duration
        self.note = note
        self.author = author
        self.created = created
    }
}

struct PracticeResults {
    let completed: Int
    let successes: Int
    let medianSeconds: Double?

    @MainActor init(trials: [PracticeTrial]) {
        let finished = trials.filter { $0.outcome != PracticeOutcome.incomplete.rawValue }
        completed = finished.count
        successes = finished.filter { $0.outcome == PracticeOutcome.success.rawValue }.count
        let times = finished.compactMap(\.duration).sorted()
        if times.isEmpty { medianSeconds = nil }
        else { medianSeconds = (times[(times.count - 1) / 2] + times[times.count / 2]) / 2 }
    }
}

@Model
final class AllianceShortlist {
    @Attribute(.unique) var eventID: String
    var teams: [Int]
    var previous: [Int]
    var updated: Date
    var editor: String

    init(eventID: String, teams: [Int], previous: [Int], updated: Date = .now, editor: String) {
        self.eventID = eventID
        self.teams = teams
        self.previous = previous
        self.updated = updated
        self.editor = editor
    }
}
