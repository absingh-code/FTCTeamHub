import SwiftUI
import SwiftData

struct TodayTabView: View {
    let openTab: (MainTabView.Tab) -> Void

    @Environment(CompetitionWorkspace.self) private var competition
    @Environment(AuthenticationViewModel.self) private var auth
    @Environment(\.teamWorkspace) private var shared
    @Query private var inventory: [InventoryItem]
    @Query private var tasks: [TaskItem]
    @Query(sort: \TeamEventRecord.date) private var localEvents: [TeamEventRecord]
    @Query(sort: \RobotIssue.updated, order: .reverse) private var issues: [RobotIssue]
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var addingIssue = false
    @State private var addingTask = false

    private var critical: [RobotIssue] {
        issues.filter { $0.isOpen && $0.severity == IssueSeverity.critical.rawValue }
    }

    private var dueTasks: [TaskItem] {
        tasks.filter {
            $0.status != "done" && ($0.assignedToID == nil || $0.assignedToID == auth.currentUser?.id)
        }.sorted { ($0.deadline ?? .distantFuture) < ($1.deadline ?? .distantFuture) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    homeHeader
                    nextMatch
                    shortcuts
                    operationsOverview
                }
                .listRowInsets(EdgeInsets(top: 5, leading: DS.Spacing.xl, bottom: 5, trailing: DS.Spacing.xl))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                if let shared, let announcement = shared.announcements.first(where: { $0.eventID != nil && $0.eventID == competition.selected?.id })
                    ?? shared.announcements.first(where: { $0.eventID == nil }) {
                    Section("Team Announcement") { AnnouncementRow(announcement: announcement, workspace: shared) }
                }
                if !critical.isEmpty {
                    Section("Critical Robot Issues") {
                        ForEach(critical.prefix(3)) { issue in
                            NavigationLink {
                                RobotIssueEditor(issue: issue)
                            } label: {
                                Label(issue.title, systemImage: "exclamationmark.octagon")
                                    .symbolRenderingMode(.hierarchical)
                            }
                        }
                    }
                }
                Section("Due Tasks") {
                    if dueTasks.isEmpty {
                        Text("No open tasks assigned to you or left unassigned.").foregroundStyle(.secondary)
                    }
                    ForEach(dueTasks.prefix(4)) { task in
                        NavigationLink {
                            TaskEditor(task: task)
                        } label: { TaskRow(task: task) }
                    }
                    Button("See Team Tasks", systemImage: "arrow.right") { openTab(.work) }
                }
                Section("Upcoming Competitions") {
                    let upcoming = (competition.events?.value ?? []).filter {
                        ($0.lastDay ?? $0.firstDay ?? "") >= Date.now.formatted(.iso8601.year().month().day())
                    }.sorted { ($0.firstDay ?? "9999") < ($1.firstDay ?? "9999") }
                    if upcoming.isEmpty { Text("No upcoming competitions in the loaded season.").foregroundStyle(.secondary) }
                    ForEach(upcoming.prefix(4)) { event in
                        Button {
                            competition.choose(event)
                            openTab(.competition)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(event.name).foregroundStyle(.primary)
                                Text(event.dateLabel ?? "Dates pending").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    NavigationLink { TeamCalendarView() } label: { Label("Full Team Calendar", systemImage: "calendar") }
                }
                Section("Quick Actions") {
                    NavigationLink { WorkspaceSearchView() } label: { Label("Search Workspace", systemImage: "magnifyingglass") }
                    NavigationLink { InventoryInsightsView() } label: { Label("Inventory Insights", systemImage: "chart.bar") }
                    if shared?.team.canEdit != false {
                        Button("Scout a Match", systemImage: "binoculars") { openTab(.scout) }
                        Button("Report a Robot Issue", systemImage: "wrench.and.screwdriver") { addingIssue = true }
                        Button("Add a Task", systemImage: "plus") { addingTask = true }
                    }
                    NavigationLink {
                        ChecklistHub(match: competition.upcomingMatch, event: competition.selected)
                    } label: {
                        Label("Run a Readiness Check", systemImage: "checklist")
                    }
                }
                let upcoming = localEvents.filter { $0.date >= Calendar.current.startOfDay(for: .now) }
                if !upcoming.isEmpty {
                    Section("Team Events") {
                        ForEach(upcoming.prefix(4)) { event in
                            NavigationLink {
                                List {
                                    LabeledContent("Date", value: event.date.formatted(date: .abbreviated, time: .omitted))
                                    if !event.location.trimmed.isEmpty { LabeledContent("Location", value: event.location) }
                                    if !event.notes.trimmed.isEmpty { Text(event.notes) }
                                    ForEach(event.readinessChecklist.indices, id: \.self) { Text(event.readinessChecklist[$0]) }
                                }
                                .navigationTitle(event.name)
                            } label: {
                                LabeledContent(event.name, value: event.date.formatted(date: .abbreviated, time: .omitted))
                            }
                        }
                    }
                }
                let low = inventory.filter { $0.quantity <= $0.lowStockThreshold }
                if !low.isEmpty {
                    Section("Inventory Alerts") {
                        ForEach(low.prefix(4)) { item in
                            NavigationLink {
                                InventoryEditor(item: item)
                            } label: {
                                LabeledContent(item.name, value: "\(item.quantity) left")
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DS.Color.background)
            .navigationTitle("Home")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        AccountSettingsView()
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $addingIssue) { RobotIssueFormSheet() }
            .sheet(isPresented: $addingTask) { NavigationStack { TaskEditor() } }
        }
    }

    private var operationsOverview: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            Text("Team readiness").font(.headline).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Spacing.lg) { readinessMetrics }
                VStack(alignment: .leading, spacing: DS.Spacing.sm) { readinessMetrics }
            }
            NavigationLink { RobotSystemsView() } label: {
                Label("Robot & CAD", systemImage: "cpu")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.borderless)
            NavigationLink { EngineeringSprintView() } label: {
                Label("Engineering Sprint", systemImage: "rectangle.3.group")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.borderless)
        }.modifier(HubSurface())
    }

    @ViewBuilder private var readinessMetrics: some View {
        metric("Critical issues", value: critical.count, icon: "exclamationmark.triangle")
        metric("Low stock", value: inventory.filter { $0.quantity <= $0.lowStockThreshold }.count, icon: "shippingbox")
        metric("Open tasks", value: tasks.filter { $0.status != "done" }.count, icon: "checklist")
    }

    private func metric(_ label: String, value: Int, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: icon).font(.caption).foregroundStyle(.secondary)
            Text(value.formatted()).font(.title2.weight(.semibold).monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }

    private var homeHeader: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            if let team = auth.team {
                Button { openTab(.hub) } label: {
                    TeamIdentity(name: team.name, number: team.number)
                        .frame(maxWidth: .infinity, minHeight: DS.Control.minimum, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Open Team Hub")
            }
            if let shared, !shared.online || !shared.pending.isEmpty {
                NavigationLink {
                    SyncStatusView(workspace: shared)
                } label: {
                    Label(shared.online ? "\(shared.pending.count) waiting to sync" : "Working offline",
                          systemImage: shared.online ? "arrow.clockwise" : "wifi.slash")
                        .font(.footnote).foregroundStyle(DS.Color.detail)
                }
            }
        }
        .padding(.vertical, DS.Spacing.xs)
    }

    private var nextMatch: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            Label("Next Match", systemImage: "flag.checkered")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DS.Color.accent)
                .accessibilityAddTraits(.isHeader)
            if let event = competition.selected, let match = competition.upcomingMatch, let detail = competition.detail {
                Text(match.label).font(DS.Font.display).monospacedDigit()
                Text(event.name).font(.subheadline).foregroundStyle(DS.Color.detail)
                MatchTime(match: match)
                    .environment(\.timeZone, event.zone)
                    .font(.subheadline.monospacedDigit())
                if let entry = match.competitors.first(where: { $0.teamNumber == competition.teamNumber }) {
                    Label([entry.alliance.capitalized + " alliance", entry.station].compactMap { $0 }.joined(separator: " · "),
                          systemImage: "location")
                        .font(.footnote).foregroundStyle(DS.Color.detail)
                }
                if detail.hasCachedData || competition.connection == .offline {
                    Label("Cached schedule", systemImage: "clock.arrow.circlepath").font(.footnote)
                }
                NavigationLink {
                    MatchDayBrief(event: event, match: match, directory: detail.directory)
                } label: { Label("Open Match", systemImage: "arrow.right") }
                    .buttonStyle(HubPrimaryAction())
            } else {
                Text(competition.loadingEvents || competition.loadingDetail ? "Loading schedule" : "No upcoming match")
                    .font(DS.Font.title)
                if let event = competition.selected { Text(event.name).foregroundStyle(DS.Color.detail) }
                Button("Open Event Schedule", systemImage: "calendar") { openTab(.competition) }
                    .buttonStyle(HubPrimaryAction())
            }
        }
        .modifier(HubSurface(raised: true))
    }

    private var shortcuts: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: DS.Spacing.md), count: textSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: DS.Spacing.md) {
            shortcut("Start Scouting", icon: "binoculars", tab: .scout)
            shortcut("Saved Teams", icon: "bookmark", tab: .savedTeams)
            shortcut("Assignments", icon: "person.crop.rectangle", tab: .assignments)
            shortcut("Event Schedule", icon: "calendar", tab: .competition)
        }
    }

    private func shortcut(_ title: String, icon: String, tab: MainTabView.Tab) -> some View {
        Button { openTab(tab) } label: {
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                Image(systemName: icon).foregroundStyle(DS.Color.accent)
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(HubSurface())
        }
        .buttonStyle(.plain)
    }

}

struct TaskRow: View {
    let task: TaskItem

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Text(task.title).font(.headline)
            if !task.tags.isEmpty {
                Text(task.tags.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Text("\(task.priority.capitalized) priority")
                if let deadline = task.deadline {
                    Text(deadline, format: .dateTime.month(.abbreviated).day())
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, DS.Spacing.xs)
        .accessibilityElement(children: .combine)
    }
}
