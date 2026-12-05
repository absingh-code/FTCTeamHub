import AVFoundation
import Foundation
import Observation

struct FilmClip: Codable, Identifiable {
    struct Marker: Codable, Identifiable {
        let id: UUID
        let time: Double
        let note: String
    }

    let id: UUID
    let title: String
    let importedAt: Date
    let duration: Double
    let bytes: Int
    let fileExtension: String
    let matchKey: String?
    let contextLabel: String?
    var markers: [Marker]

    var fileName: String { id.uuidString + "." + fileExtension }

    static func timecode(_ seconds: Double) -> String {
        let rounded = Int(min(31_536_000, max(0, seconds.isFinite ? seconds : 0)))
        return "\(rounded / 60):" + String(format: "%02d", rounded % 60)
    }
}

@MainActor
@Observable
final class FilmLibrary {
    static let maximumClipBytes = 250_000_000
    static let maximumLibraryBytes = 1_000_000_000
    private static let formats = ["mov", "mp4", "m4v"]

    private let folder: URL
    private var indexURL: URL { folder.appendingPathComponent("clips.json") }
    private(set) var clips: [FilmClip] = []
    private(set) var loadingError: String?
    private(set) var importing = false
    private var active = true

    var usedBytes: Int { clips.reduce(0) { $0 + $1.bytes } }

    init(privateFolder: URL) {
        folder = privateFolder.appendingPathComponent("MatchFilm", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            if FileManager.default.fileExists(atPath: indexURL.path) {
                clips = try JSONDecoder().decode([FilmClip].self, from: Data(contentsOf: indexURL))
            }
        } catch {
            loadingError = "Couldn’t open the clips saved on this device."
        }
    }

    func close() { active = false }

    func fileURL(_ clip: FilmClip) -> URL {
        folder.appendingPathComponent(clip.fileName)
    }

    func importClip(from source: URL, matchKey: String?, contextLabel: String?) async throws {
        guard active, !importing, loadingError == nil else { throw CancellationError() }
        importing = true
        defer { importing = false }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let ext = source.pathExtension.lowercased()
        let resource = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard Self.formats.contains(ext), resource.isRegularFile == true, let size = resource.fileSize, size > 0 else {
            throw WorkspaceError.message("Choose an MP4, MOV or M4V video from Files.")
        }
        guard size <= Self.maximumClipBytes, usedBytes + size <= Self.maximumLibraryBytes else {
            throw WorkspaceError.message("This clip exceeds 250 MB or the 1 GB library limit. Choose a smaller clip or remove an old one.")
        }
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        let playable = try await asset.load(.isPlayable)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard playable, !tracks.isEmpty, duration.isFinite, duration > 0 else {
            throw WorkspaceError.message("This file doesn’t contain a supported video track.")
        }
        guard active else { throw CancellationError() }
        let name = String(source.deletingPathExtension().lastPathComponent.trimmed.prefix(120))
        let clip = FilmClip(id: UUID(), title: name.isEmpty ? "Match clip" : name, importedAt: .now,
                           duration: duration, bytes: size, fileExtension: ext, matchKey: matchKey,
                           contextLabel: contextLabel, markers: [])
        let destination = fileURL(clip)
        let copy = Task.detached(priority: .userInitiated) {
            try FileManager.default.copyItem(at: source, to: destination)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                                  ofItemAtPath: destination.path)
        }
        do {
            try await copy.value
            try Task.checkCancellation()
            guard active else { throw CancellationError() }
            try save([clip] + clips)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    func addMarker(clipID: UUID, time: Double, note: String) throws {
        let text = note.trimmed
        guard active, let index = clips.firstIndex(where: { $0.id == clipID }),
              time.isFinite, (0...clips[index].duration).contains(time), !text.isEmpty else { return }
        var next = clips
        next[index].markers.append(.init(id: UUID(), time: time, note: String(text.prefix(500))))
        next[index].markers.sort { $0.time < $1.time }
        try save(next)
    }

    func remove(_ clip: FilmClip) throws {
        guard active else { throw CancellationError() }
        let source = fileURL(clip)
        let staged = source.appendingPathExtension("removing")
        let hasFile = FileManager.default.fileExists(atPath: source.path)
        if hasFile { try FileManager.default.moveItem(at: source, to: staged) }
        do {
            try save(clips.filter { $0.id != clip.id })
        } catch {
            if hasFile { try? FileManager.default.moveItem(at: staged, to: source) }
            throw error
        }
        if hasFile { try FileManager.default.removeItem(at: staged) }
    }

    private func save(_ next: [FilmClip]) throws {
        try JSONEncoder().encode(next).write(to: indexURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        clips = next
    }
}
