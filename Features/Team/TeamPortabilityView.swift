import SwiftUI
import UniformTypeIdentifiers

struct TeamPortabilityView: View {
    let workspace: SharedWorkspace
    @State private var history: [SeasonChange] = []
    @State private var export: LegacyArchive?
    @State private var exporting = false
    @State private var confirmingSeason = false
    @State private var working = false
    @State private var error: String?

    private var active: Int { workspace.activeSeason ?? 2026 }

    var body: some View {
        List {
            Section("Season Handoff") {
                LabeledContent("Active season", value: String(active))
                LabeledContent("Next season", value: String(active + 1))
                Text("Members, roles and checklist templates stay with the team. Past event reports, practice sessions and clip links keep their original season or event.")
                Button("Start the Next Season", action: { confirmingSeason = true })
                    .disabled(workspace.activeSeason == nil || working || !workspace.online || active >= 2100)
                ForEach(history) { change in
                    LabeledContent("\(String(change.previous)) → \(String(change.active))",
                                   value: change.date.formatted(date: .abbreviated, time: .shortened))
                }
            }
            Section("Team Data") {
                Text("The JSON export includes confirmed team records. It contains internal notes and assignments. Share it only with the team leads responsible for the handoff.")
                Button("Export Workspace Records", systemImage: "square.and.arrow.up") { prepareExport() }
                    .disabled(working || !workspace.online)
            }
            if working { ProgressView() }
            FormSaveError(message: error)
        }
        .navigationTitle("Team Handoff")
        .task(id: workspace.online) { if workspace.online { await loadHistory() } }
        .confirmationDialog("Set \(String(active + 1)) as the active season?", isPresented: $confirmingSeason,
                            titleVisibility: .visible) {
            Button("Confirm Season Handoff") { advance() }
        }
        .fileExporter(isPresented: $exporting, document: export, contentType: .json, defaultFilename: "Wild-Circuits-Team-Records") { result in
            if case .failure = result { error = "Couldn’t save the workspace export." }
            export = nil
        }
    }

    private func loadHistory() async {
        do { history = try await workspace.seasonHistory() }
        catch { self.error = "Couldn’t refresh the season history." }
    }

    private func advance() {
        let previous = active
        run {
            try await workspace.advanceSeason(from: previous)
            await loadHistory()
        }
    }

    private func prepareExport() {
        run {
            export = try await workspace.exportConfirmedWorkspace()
            exporting = true
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        working = true
        error = nil
        Task {
            defer { working = false }
            do { try await operation() }
            catch { self.error = (error as? WorkspaceError)?.localizedDescription ?? "The team workspace couldn’t confirm the change. Try again." }
        }
    }
}
