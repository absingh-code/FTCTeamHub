import SwiftUI

struct MessageReportsView: View {
    let workspace: SharedWorkspace
    @State private var reports: [WorkspaceMessageReport] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        List {
            if loading { ProgressView("Loading open reports") }
            if reports.isEmpty, !loading, error == nil { Text("No open reports").foregroundStyle(.secondary) }
            FormSaveError(message: error)
            ForEach(reports) { report in
                NavigationLink {
                    MessageReportReview(report: report, workspace: workspace) {
                        reports.removeAll { $0.id == report.id }
                    }
                } label: {
                    LabeledContent(report.reason, value: report.date.formatted(date: .abbreviated, time: .shortened))
                }
            }
        }
        .navigationTitle("Message Reports")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        do { reports = try await workspace.pendingMessageReports() }
        catch { self.error = "Couldn’t load reports. Connect and try again." }
    }
}

private struct MessageReportReview: View {
    let report: WorkspaceMessageReport
    let workspace: SharedWorkspace
    let markReviewed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var message: String?
    @State private var note = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            Section(report.reason) {
                Text(message ?? "Message unavailable")
            }
            Section {
                TextField("Review action taken", text: $note, axis: .vertical).lineLimit(2...5)
                Button("Mark Reviewed", action: review).disabled(note.trimmed.isEmpty || working)
                if working { ProgressView() }
                FormSaveError(message: error)
            } footer: {
                Text("The action is recorded for team leads with your identity and the review time.")
            }
        }
        .navigationTitle("Review Message")
        .task {
            do { message = try await workspace.reportedMessage(report) }
            catch { self.error = "Couldn’t load the reported message." }
        }
    }

    private func review() {
        working = true
        Task {
            defer { working = false }
            do {
                try await workspace.completeReview(report, note: note)
                markReviewed()
                dismiss()
            } catch { self.error = "Couldn’t save this review. Refresh the report and try again." }
        }
    }
}
