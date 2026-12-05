import SwiftUI
import SwiftData

struct TeamCalendarView: View {
    @Query(sort: \TeamEventRecord.date) private var events: [TeamEventRecord]
    @Environment(\.teamWorkspace) private var workspace
    @State private var adding = false
    var body: some View {
        List {
            Section {
                Link("Wild Circuits Website", destination: URL(string: "https://wildcircuitsftc.dpdns.org/")!)
                Text("Track competitions, outreach, practices and meetings here. Team events are shared across devices.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Upcoming") {
                let upcoming = events.filter { $0.date >= Calendar.current.startOfDay(for: .now) }
                if upcoming.isEmpty { Text("No upcoming team events entered yet.").foregroundStyle(.secondary) }
                ForEach(upcoming) { event in NavigationLink { TeamCalendarEditor(event: event) } label: { row(event) } }
            }
            Section("Past events") {
                ForEach(events.filter { $0.date < Calendar.current.startOfDay(for: .now) }.reversed()) { event in
                    NavigationLink { TeamCalendarEditor(event: event) } label: { row(event) }
                }
            }
        }
        .navigationTitle("Team Calendar")
        .toolbar {
            if workspace?.team.canEdit != false {
                ToolbarItem(placement: .primaryAction) { Button("Add Event", systemImage: "plus") { adding = true } }
            }
        }
        .sheet(isPresented: $adding) { NavigationStack { TeamCalendarEditor() } }
    }
    private func row(_ event: TeamEventRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(event.name).font(.headline)
            Text(event.date.formatted(date: .abbreviated, time: .shortened)).font(.subheadline)
            if !event.location.isEmpty { Text(event.location).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

private struct TeamCalendarEditor: View {
    var event: TeamEventRecord?
    @Environment(\.modelContext) private var context
    @Environment(\.teamWorkspace) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var date = Date.now
    @State private var location = ""
    @State private var notes = ""
    @State private var error: String?
    var body: some View {
        Form {
            Section("Event details") {
                TextField("Event name", text: $name)
                DatePicker("Date & time", selection: $date)
                TextField("Location", text: $location)
                TextField("Notes", text: $notes, axis: .vertical)
            }.disabled(workspace?.team.canEdit == false)
            FormSaveError(message: error)
        }
        .navigationTitle(event == nil ? "Add Event" : "Event Details")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }.disabled(name.trimmed.isEmpty || workspace?.team.canEdit == false)
            }
            if event == nil {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .onAppear {
            if let event { name = event.name; date = event.date; location = event.location; notes = event.notes }
        }
    }
    private func save() {
        let row = event ?? TeamEventRecord(name: name.trimmed, date: date)
        if event == nil { context.insert(row) }
        row.name = name.trimmed; row.date = date; row.location = location.trimmed; row.notes = notes.trimmed
        do { try saveWorkspace(context, in: workspace); dismiss() }
        catch { context.rollback(); self.error = "Couldn’t save the event. Try again." }
    }
}
