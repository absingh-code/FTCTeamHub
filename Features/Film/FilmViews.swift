import AVKit
import SwiftUI
import UniformTypeIdentifiers

struct FilmLibraryView: View {
    let library: FilmLibrary
    var matchKey: String?
    var contextLabel: String?

    @State private var search = ""
    @State private var chooseFile = false
    @State private var showImportPrivacy = false
    @State private var deletion: FilmClip?
    @State private var error: String?
    @State private var importTask: Task<Void, Never>?

    var body: some View {
        filmList
        .navigationTitle("Match Film")
        .searchable(text: $search, prompt: "Search clips and notes")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Import Video", systemImage: "plus") { showImportPrivacy = true }
                    .disabled(library.importing || library.loadingError != nil)
            }
        }
        .confirmationDialog("Import an approved video?", isPresented: $showImportPrivacy, titleVisibility: .visible) {
            Button("Choose from Files") { chooseFile = true }
        } message: {
            Text("Choose footage you’re allowed to record and review. The video and markers stay in this account’s workspace on this device. Each clip can be up to 250 MB.")
        }
        .fileImporter(isPresented: $chooseFile, allowedContentTypes: [.movie], onCompletion: importSelection)
        .confirmationDialog("Remove this clip?", isPresented: confirmingRemoval, titleVisibility: .visible) {
            Button("Remove from Device", role: .destructive, action: removeSelection)
        } message: {
            Text("Removes the imported copy and its markers from the library.")
        }
        .onDisappear { importTask?.cancel() }
    }

    private var filmList: some View {
        List {
            storageSummary
            if matches.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No clips saved" : "No matching clips", systemImage: "film")
            }
            ForEach(matches) { clip in clipRow(clip) }
        }
    }

    private var storageSummary: some View {
        Section {
            let size = ByteCountFormatter.string(fromByteCount: Int64(library.usedBytes), countStyle: .file)
            LabeledContent("On this device", value: size)
            if let contextLabel { Text(contextLabel).foregroundStyle(.secondary) }
            if library.importing { ProgressView("Saving video on this device") }
            FormSaveError(message: error ?? library.loadingError)
        }
    }

    private var confirmingRemoval: Binding<Bool> {
        Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } })
    }

    private func importSelection(_ result: Result<URL, Error>) {
        error = nil
        importTask = Task {
            do {
                let url = try result.get()
                try await library.importClip(from: url, matchKey: matchKey, contextLabel: contextLabel)
            } catch is CancellationError { return }
            catch let issue as WorkspaceError { error = issue.localizedDescription }
            catch { self.error = "Couldn’t open or save this video. Check its format and available storage." }
        }
    }

    private func removeSelection() {
        guard let deletion else { return }
        do { try library.remove(deletion) }
        catch { self.error = "Couldn’t remove the local video. Try again." }
    }

    private func clipRow(_ clip: FilmClip) -> some View {
        NavigationLink {
            FilmPlayerView(library: library, clip: clip)
        } label: {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text(clip.title).font(.headline)
                if let label = clip.contextLabel { Text(label).font(.subheadline) }
                let date = clip.importedAt.formatted(date: .abbreviated, time: .omitted)
                Text("\(FilmClip.timecode(clip.duration)) · \(date)").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .swipeActions { Button("Remove", role: .destructive) { deletion = clip } }
    }

    private var matches: [FilmClip] {
        let term = search.trimmed
        return library.clips.filter { clip in
            (matchKey == nil || clip.matchKey == matchKey) && (term.isEmpty || clip.title.localizedCaseInsensitiveContains(term) ||
                clip.contextLabel?.localizedCaseInsensitiveContains(term) == true ||
                clip.markers.contains { $0.note.localizedCaseInsensitiveContains(term) })
        }
    }
}

private struct FilmPlayerView: View {
    let library: FilmLibrary
    let clip: FilmClip
    @State private var player: AVPlayer?
    @State private var markerTime: Double?
    @State private var note = ""
    @State private var markerError: String?
    @State private var reviewing = false
    @AppStorage("localAssistantEnabled") private var localAssistantEnabled = true

    var body: some View {
        List {
            Section {
                if let player {
                    VideoPlayer(player: player)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .accessibilityLabel("Video player")
                    Menu("Playback Speed", systemImage: "speedometer") {
                        Button("½×") { player.rate = 0.5 }
                        Button("1×") { player.rate = 1 }
                        Button("1½×") { player.rate = 1.5 }
                    }
                    Button("Add Marker", systemImage: "mappin") {
                        player.pause()
                        let seconds = player.currentTime().seconds
                        markerTime = seconds.isFinite ? min(max(0, seconds), clip.duration) : 0
                        note = ""
                    }
                    if localAssistantEnabled {
                        Button("Review with Local Assistant", systemImage: "film") { reviewing = true; player.pause() }
                    }
                } else {
                    Text("The saved video isn’t available on this device.").foregroundStyle(.secondary)
                }
            }
            Section("Markers") {
                let markers = library.clips.first { $0.id == clip.id }?.markers ?? []
                if markers.isEmpty { Text("No markers yet").foregroundStyle(.secondary) }
                ForEach(markers) { marker in
                    Button { seek(marker.time) } label: {
                        LabeledContent(marker.note, value: FilmClip.timecode(marker.time))
                    }
                    .disabled(player == nil)
                }
                FormSaveError(message: markerError)
            }
        }
        .navigationTitle(clip.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            let url = library.fileURL(clip)
            if player == nil, FileManager.default.fileExists(atPath: url.path) { player = AVPlayer(url: url) }
        }
        .onDisappear { player?.pause() }
        .sheet(isPresented: $reviewing) {
            FilmReviewView(clip: clip, file: library.fileURL(clip)) { time in
                reviewing = false
                seek(time)
            }
        }
        .alert("Add a Time Marker", isPresented: Binding(get: { markerTime != nil }, set: { if !$0 { markerTime = nil } })) {
            TextField("What should you review?", text: $note)
            Button("Save") {
                guard let markerTime else { return }
                do { try library.addMarker(clipID: clip.id, time: markerTime, note: note); markerError = nil }
                catch { markerError = "Couldn’t save the marker on this device." }
            }
            .disabled(note.trimmed.isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            if let markerTime { Text(FilmClip.timecode(markerTime)) }
        }
    }

    private func seek(_ seconds: Double) {
        player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
}
