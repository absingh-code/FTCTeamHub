import SwiftUI
import SwiftData

enum OperationsProjection {
    static let areas = ["Drivetrain", "Intake", "Outtake", "Control Hub"]
    static let sprintCategories = ["Mechanical fabrication", "Autonomous path tuning", "Engineering Portfolio"]
    static func subsystemTag(_ area: String) -> String { "Subsystem: " + area }
    static func matches(_ tags: [String], category: String) -> Bool {
        tags.contains { $0.trimmed.caseInsensitiveCompare(category.trimmed) == .orderedSame }
    }
    static func batteryValue(_ text: String) -> Double? {
        guard let value = Double(text.trimmed.replacingOccurrences(of: ",", with: ".")),
              value.isFinite, value > 0, value <= 30 else { return nil }
        return value
    }
}

struct RobotSystemsView: View {
    @Query(sort: \TaskItem.dateCreated, order: .reverse) private var tasks: [TaskItem]
    @Environment(\.teamWorkspace) private var shared
    @State private var creatingArea: String?
    @State private var add = false

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Robot readiness").font(.title2.weight(.semibold))
                    Text("Shared, manually confirmed subsystem status. CAD revision links and firmware notes come from your team, not live robot telemetry.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }.modifier(HubSurface(raised: true))
            }.listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            ForEach(OperationsProjection.areas, id: \.self) { area in
                Section(area) {
                    let rows = tasks.filter { OperationsProjection.matches($0.tags, category: OperationsProjection.subsystemTag(area)) }
                    if let current = rows.first {
                        HStack {
                            Text("Readiness")
                            Spacer()
                            StatusLabel(title: status(current.status), icon: current.status == "done" ? "checkmark.circle" : "clock",
                                        color: current.status == "done" ? .green : .secondary)
                        }
                        NavigationLink { TaskEditor(task: current) } label: { Label("Update status & revision", systemImage: "slider.horizontal.3") }
                        ForEach(WorkspaceLinks.links(in: current.notes ?? "").filter { $0.host == "cad.onshape.com" }, id: \.self) { url in
                            Link("Open Onshape CAD", destination: url)
                        }
                        if let notes = current.notes, !notes.trimmed.isEmpty { Text(notes).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled) }
                        if rows.count > 1 {
                            NavigationLink("Previous readiness records") {
                                List(rows.dropFirst()) { row in
                                    NavigationLink { TaskEditor(task: row) } label: { TaskRow(task: row) }
                                }.navigationTitle("History")
                            }
                        }
                    } else {
                        Text("Not recorded").foregroundStyle(.secondary)
                        Button("Add readiness record", systemImage: "plus") { creatingArea = area; add = true }
                            .disabled(shared?.team.canEdit == false)
                    }
                }
            }
            Section {
                NavigationLink { ChecklistHub() } label: { Label("Readiness Checklists", systemImage: "checklist") }
                NavigationLink { RobotIssuesView() } label: { Label("Robot Issues", systemImage: "wrench.and.screwdriver") }
            }
        }
        .scrollContentBackground(.hidden).background(DS.Color.background)
        .navigationTitle("Robot & CAD")
        .sheet(isPresented: $add) {
            if let creatingArea {
                NavigationStack { TaskEditor(initialCategory: OperationsProjection.subsystemTag(creatingArea), initialTitle: creatingArea + " readiness") }
            }
        }
    }

    private func status(_ value: String) -> String {
        switch value {
        case "done": "Confirmed ready"
        case "inProgress": "In progress"
        case "blocked": "Blocked"
        default: "Needs check"
        }
    }
}

struct EngineeringSprintView: View {
    @Query(sort: \TaskItem.dateCreated, order: .reverse) private var tasks: [TaskItem]
    @Environment(\.teamWorkspace) private var shared
    @State private var category = "All"
    @State private var adding = false

    private var selected: [TaskItem] {
        if category == "All" { return tasks }
        return tasks.filter { OperationsProjection.matches($0.tags, category: category) }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Sprint progress").font(.headline)
                    let completed = selected.filter { $0.status == "done" }.count
                    Text("\(completed) / \(selected.count)").font(.largeTitle.weight(.semibold).monospacedDigit())
                    ProgressView(value: Double(completed), total: Double(max(selected.count, 1)))
                    Text("Completed tasks · \(selected.filter { $0.status == "blocked" }.count) blocked")
                        .font(.footnote).foregroundStyle(.secondary)
                }.modifier(HubSurface(raised: true))
            }.listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)).listRowBackground(Color.clear)
            Section {
                Picker("Engineering track", selection: $category) {
                    ForEach(["All"] + OperationsProjection.sprintCategories, id: \.self) { Text($0).tag($0) }
                }
            }
            if selected.isEmpty {
                ContentUnavailableView("No tasks in this track", systemImage: "rectangle.3.group",
                                       description: Text("Add a milestone or select another engineering track."))
            }
            ForEach(TaskEditor.statuses, id: \.rawValue) { status in
                let rows = selected.filter { $0.status == status.rawValue }
                Section("\(status.name) · \(rows.count)") {
                    ForEach(rows) { row in
                        NavigationLink { TaskEditor(task: row) } label: { TaskRow(task: row) }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).background(DS.Color.background)
        .navigationTitle("Engineering Sprint")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add Milestone", systemImage: "plus") { adding = true }.disabled(shared?.team.canEdit == false)
            }
        }
        .sheet(isPresented: $adding) {
            NavigationStack { TaskEditor(initialCategory: category == "All" ? "" : category) }
        }
    }
}

struct PitBatteryLogView: View {
    @Query(sort: \NotebookEntry.timestamp, order: .reverse) private var entries: [NotebookEntry]
    @Environment(\.modelContext) private var context
    @Environment(\.teamWorkspace) private var shared
    @Environment(AuthenticationViewModel.self) private var auth
    @State private var batteryNumber = 1
    @State private var status = "Ready"
    @State private var matchCount = 0
    @State private var voltage = ""
    @State private var error: String?
    private var readings: [NotebookEntry] { entries.filter { $0.tags.contains("Pit battery reading") } }
    private var label: String { String(format: "Bat %02d", batteryNumber) }
    private var latest: [NotebookEntry] {
        var seen = Set<String>()
        return readings.filter { row in
            guard let tag = row.tags.first(where: { $0.hasPrefix("Battery:") }) else { return false }
            return seen.insert(tag).inserted
        }.sorted { $0.content < $1.content }
    }

    var body: some View {
        Form {
            Section("Battery status") {
                if latest.isEmpty { Text("No numbered batteries recorded.").foregroundStyle(.secondary) }
                ForEach(latest) { entry in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.content).font(.headline.monospacedDigit())
                        HStack {
                            let state = entry.tags.first(where: { $0.hasPrefix("Status:") }).map { String($0.dropFirst(7)) } ?? "Unknown"
                            StatusLabel(title: state, icon: state == "Ready" ? "checkmark.circle" : "battery.50percent",
                                        color: state == "Ready" ? DS.Color.ready : .secondary)
                            Spacer()
                            Text(entry.tags.first(where: { $0.hasPrefix("Matches:") }).map { String($0.dropFirst(8)) + " matches" } ?? "Match count unknown")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                Stepper(label, value: $batteryNumber, in: 1...99)
                Picker("Status", selection: $status) {
                    ForEach(["Ready", "Charging", "In Bot", "Needs check"], id: \.self) { Text($0).tag($0) }
                }
                Stepper("Match count: \(matchCount)", value: $matchCount, in: 0...999)
                TextField("Resting voltage (V)", text: $voltage).keyboardType(.decimalPad)
                Button("Save Reading", systemImage: "checkmark.circle", action: save)
                    .disabled(OperationsProjection.batteryValue(voltage) == nil || shared?.team.canEdit == false)
                FormSaveError(message: error)
            } header: {
                Text("Record an existing reading")
            } footer: {
                Text("Log measurements confirmed by your team’s mentor. These are manual records, not automatic battery diagnostics or inspection approval.")
            }
            Section("Reading history") {
                if readings.isEmpty { Text("No readings recorded.").foregroundStyle(.secondary) }
                ForEach(readings) { entry in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.content).font(.headline.monospacedDigit())
                        Text("\(entry.timestamp.formatted(date: .abbreviated, time: .shortened)) · \(entry.authorName)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).background(DS.Color.background)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Battery Log")
    }

    private func save() {
        guard let user = auth.currentUser, shared?.team.canEdit != false,
              let number = OperationsProjection.batteryValue(voltage) else { return }
        let content = label.trimmed + " · " + number.formatted(.number.precision(.fractionLength(0...2))) + " V"
        context.insert(NotebookEntry(authorID: user.id, authorName: user.name, content: content, tags: ["Pit battery reading", "Battery:" + label, "Status:" + status, "Matches:" + String(matchCount)]))
        do { try saveWorkspace(context, in: shared); voltage = ""; error = nil }
        catch { context.rollback(); self.error = "Couldn’t save this reading. Try again." }
    }
}
