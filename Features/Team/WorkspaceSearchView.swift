import SwiftUI
import SwiftData

struct WorkspaceSearchView: View {
    @Query(sort: \InventoryItem.name) private var parts: [InventoryItem]
    @Query(sort: \TaskItem.title) private var tasks: [TaskItem]
    @Query(sort: \TeamEventRecord.date) private var events: [TeamEventRecord]
    @State private var query = ""
    private func matches(_ value: String) -> Bool {
        query.trimmed.isEmpty || value.localizedCaseInsensitiveContains(query.trimmed)
    }
    var body: some View {
        List {
            Section("Inventory") {
                ForEach(parts.filter { matches($0.name + " " + $0.location) }.prefix(50)) { item in
                    NavigationLink { InventoryEditor(item: item) } label: {
                        LabeledContent(item.name, value: "\(item.quantity) in stock")
                    }
                }
            }
            Section("Tasks") {
                ForEach(tasks.filter { matches($0.title + " " + $0.tags.joined(separator: " ")) }.prefix(50)) { task in
                    NavigationLink { TaskEditor(task: task) } label: { TaskRow(task: task) }
                }
            }
            Section("Team events") {
                ForEach(events.filter { matches($0.name + " " + $0.location) }.prefix(50)) { event in
                    VStack(alignment: .leading) {
                        Text(event.name)
                        Text(event.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        if !event.location.isEmpty { Text(event.location).font(.caption) }
                    }
                }
            }
        }.navigationTitle("Workspace Search").searchable(text: $query, prompt: "Parts, tasks, events")
    }
}

struct InventoryInsightsView: View {
    @Query(sort: \InventoryItem.name) private var parts: [InventoryItem]
    private var low: [InventoryItem] { parts.filter { $0.quantity <= $0.lowStockThreshold } }
    var body: some View {
        List {
            Section("Stock overview") {
                LabeledContent("Tracked part types", value: String(parts.count))
                LabeledContent("Out of stock", value: String(parts.filter { $0.quantity == 0 }.count))
                LabeledContent("At or below threshold", value: String(low.count))
                LabeledContent("Under maintenance", value: String(parts.filter { $0.status == "maintenance" }.count))
            }
            Section("Restock list") {
                if low.isEmpty { Text("No parts at or below their threshold.").foregroundStyle(.secondary) }
                ForEach(low) { item in
                    NavigationLink { InventoryEditor(item: item) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name)
                            Text("\(item.quantity) available · threshold \(item.lowStockThreshold)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }.navigationTitle("Inventory Insights")
    }
}
