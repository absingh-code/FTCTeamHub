import Foundation
import SwiftData

@Model
final class Scrimmage {
    @Attribute(.unique) var id: UUID
    var season: Int
    var name: String
    var venue: String
    var starts: Date

    init(id: UUID = UUID(), season: Int, name: String, venue: String, starts: Date) {
        self.id = id
        self.season = season
        self.name = name
        self.venue = venue
        self.starts = starts
    }
}

enum ScrimmageRoundStatus: String, CaseIterable, Identifiable {
    case planned = "Planned", onDeck = "On deck", complete = "Complete"
    var id: Self { self }
}

@Model
final class ScrimmageRound {
    @Attribute(.unique) var id: UUID
    var scrimmageID: UUID
    var number: Int
    var scheduled: Date
    var red: [Int]
    var blue: [Int]
    var scoutID: String?
    var driveLeadID: String?
    var status: String
    var redScore: Int?
    var blueScore: Int?

    init(id: UUID = UUID(), scrimmageID: UUID, number: Int, scheduled: Date) {
        self.id = id
        self.scrimmageID = scrimmageID
        self.number = number
        self.scheduled = scheduled
        red = []
        blue = []
        status = ScrimmageRoundStatus.planned.rawValue
    }
}

struct ScrimmagePayload: Codable {
    let id: UUID
    let season: Int
    let name: String
    let venue: String
    let starts: Date

    init(_ row: Scrimmage) {
        id = row.id
        season = row.season
        name = row.name
        venue = row.venue
        starts = row.starts
    }

    @MainActor func apply(in context: ModelContext, deleted: Bool) throws {
        let key = id
        let previous = try context.fetch(FetchDescriptor<Scrimmage>(predicate: #Predicate { $0.id == key })).first
        if deleted {
            if let previous { context.delete(previous) }
            return
        }
        let row = previous ?? Scrimmage(id: id, season: season, name: name, venue: venue, starts: starts)
        row.name = name
        row.venue = venue
        row.starts = starts
        if previous == nil { context.insert(row) }
    }
}

struct ScrimmageRoundPayload: Codable {
    let id: UUID
    let scrimmageID: UUID
    let number: Int
    let scheduled: Date
    let red: [Int]
    let blue: [Int]
    let scoutID: String?
    let driveLeadID: String?
    let status: String
    let redScore: Int?
    let blueScore: Int?

    init(_ row: ScrimmageRound) {
        id = row.id
        scrimmageID = row.scrimmageID
        number = row.number
        scheduled = row.scheduled
        red = row.red
        blue = row.blue
        scoutID = row.scoutID
        driveLeadID = row.driveLeadID
        status = row.status
        redScore = row.redScore
        blueScore = row.blueScore
    }

    @MainActor func apply(in context: ModelContext, deleted: Bool) throws {
        let key = id
        let previous = try context.fetch(FetchDescriptor<ScrimmageRound>(predicate: #Predicate { $0.id == key })).first
        if deleted {
            if let previous { context.delete(previous) }
            return
        }
        let row = previous ?? ScrimmageRound(id: id, scrimmageID: scrimmageID, number: number, scheduled: scheduled)
        row.number = number
        row.scheduled = scheduled
        row.red = red
        row.blue = blue
        row.scoutID = scoutID
        row.driveLeadID = driveLeadID
        row.status = status
        row.redScore = redScore
        row.blueScore = blueScore
        if previous == nil { context.insert(row) }
    }
}
