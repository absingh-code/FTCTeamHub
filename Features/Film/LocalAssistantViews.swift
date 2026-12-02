import SwiftUI
import SwiftData

struct LocalAssistantView: View {
    @Environment(CompetitionWorkspace.self) private var competition
    @Environment(\.scenePhase) private var scenePhase
    @State private var question = ""
    @Query private var inventory: [InventoryItem]
    @Query private var tasks: [TaskItem]
    @Query(sort: \TeamEventRecord.date) private var teamEvents: [TeamEventRecord]
    @State private var useEvent = true
    @State private var directLookup = false
    @State private var mlx = MLXQuestionEngine()
    @AppStorage("assistantPrefersMLX") private var prefersMLX = true
    @State private var useMLX = false
    @State private var answer: String?
    @State private var usedContext: LocalAssistant.Context?
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var availability: String?

    var body: some View {
        Form {
            Section {
                TextField("Ask an FTC or robotics question", text: $question, axis: .vertical)
                    .lineLimit(2...4)
                if let event = competition.selected, competition.detail?.matches != nil {
                    Toggle("Include \(event.name) schedule", isOn: $useEvent)
                }
                if MLXQuestionEngine.supported {
                    Toggle("Use local MLX model", isOn: $useMLX).disabled(task != nil)
                    if useMLX {
                        Text("Qwen2.5 0.5B · 4-bit. First setup downloads about 290 MB. Questions are processed on your device.").font(.footnote).foregroundStyle(.secondary)
                        Link("Model information", destination: URL(string: "https://huggingface.co/mlx-community/Qwen2.5-0.5B-Instruct-4bit")!)
                        if !mlx.ready {
                            Button("Download / Retry Model") { prepareMLX() }.disabled(task != nil)
                        } else {
                            Button("Unload model") { mlx.unload() }.disabled(task != nil)
                        }
                        LabeledContent("Model status", value: mlx.stage)
                        if let progress = mlx.progress {
                            ProgressView(value: progress)
                            Text("Progress by completed files").font(.caption).foregroundStyle(.secondary)
                        }
                        Button("Clear model cache", role: .destructive) {
                            do { try mlx.clearCache(); error = nil }
                            catch { self.error = "Could not clear the model cache." }
                        }.disabled(task != nil)
                        Button("Use Apple Intelligence instead") { useMLX = false; error = nil; mlx.unload() }.disabled(task != nil)
                    }
                }
                if !useMLX, let availability { Text(availability + " Team data lookups still work.").foregroundStyle(.secondary) }
                ForEach(["Upcoming events", "Low stock parts", "Open tasks", "Next match"], id: \.self) { suggestion in
                    Button(suggestion) { question = suggestion; ask() }.disabled(task != nil)
                }
                if task != nil {
                    ProgressView(mlx.progress != nil ? "Preparing local model" : "Working on this device")
                    Button("Cancel", action: cancel)
                } else {
                    Button("Ask", action: ask).disabled(question.trimmed.isEmpty)
                }
                FormSaveError(message: error)
            } footer: {
                Text("Questions and replies stay on this device. Confirm official rules and results with their source.")
            }
            if let answer {
                Section(directLookup ? "Team Data Lookup" : (usedContext == nil ? "General Answer" : "Answer with Event Context")) {
                    Text(answer).textSelection(.enabled)
                    if let usedContext {
                        if let source = usedContext.source { Link(usedContext.title, destination: source) }
                        else { Text(usedContext.title).foregroundStyle(.secondary) }
                    }
                    Button("Clear Answer") { self.answer = nil; usedContext = nil; question = "" }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DS.Color.background)
        .navigationTitle("Local Assistant")
        .scrollDismissesKeyboard(.interactively)
        .onAppear { useMLX = MLXQuestionEngine.supported && prefersMLX; updateAvailability() }
        .onChange(of: useMLX) { _, value in if MLXQuestionEngine.supported { prefersMLX = value } }
        .onDisappear(perform: cancel)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { updateAvailability() }
            if phase == .background { cancel() }
        }
    }

    private func updateAvailability() { availability = LocalAssistant.availabilityMessage(for: .questions) }

    private func ask() {
        guard task == nil else { return }
        error = nil
        answer = nil
        usedContext = nil
        let input = question.trimmed
        directLookup = false
        if let result = teamAnswer(input) {
            directLookup = true
            answer = result
            return
        }
        if useMLX && !mlx.ready { error = "Load the local model first."; return }
        if !useMLX, let availability { error = availability; return }
        let selection = useEvent ? selectedContext : nil
        task = Task {
            defer { task = nil }
            do {
                let value: String
                if useMLX { value = try await mlx.answer(input, facts: selection?.facts) }
                else { value = try await LocalAssistant.ask(input, context: selection) }
                try Task.checkCancellation()
                usedContext = selection
                answer = value
            } catch is CancellationError { return }
            catch { self.error = (error as? WorkspaceError)?.localizedDescription ?? "The on-device model couldn’t answer. Try a shorter question." }
        }
    }

    private func prepareMLX() {
        guard task == nil else { return }
        error = nil
        task = Task {
            defer { task = nil }
            do { try await mlx.prepare() }
            catch is CancellationError { return }
            catch {
                let e = error as NSError
                self.error = "\(mlx.stage): \(error.localizedDescription) [\(e.domain), \(e.code)]. Retry or clear the model cache."
            }
        }
    }

    private func cancel() { task?.cancel() }

    private func teamAnswer(_ input: String) -> String? {
        let text = input.lowercased()
        if text.contains("next match") {
            guard let match = competition.upcomingMatch, let event = competition.selected else {
                return "No upcoming match is available for the selected competition. Check Events for other competitions."
            }
            var format = Date.FormatStyle(date: .abbreviated, time: .shortened)
            format.timeZone = event.zone
            return "\(event.name) · \(match.label)\n\(match.scheduledDate?.formatted(format) ?? "Time pending") (\(event.zone.identifier))\nSource: loaded FTCScout schedule; check Events for freshness."
        }
        if text == "upcoming events" || text.contains("next competition") || text.contains("events coming up") || text.contains("events are coming up") || text.contains("team calendar") {
            var rows = teamEvents.filter { $0.date >= Calendar.current.startOfDay(for: .now) }.prefix(12).map {
                "\($0.name) — \($0.date.formatted(date: .abbreviated, time: .shortened))" + ($0.location.isEmpty ? "" : " · \($0.location)")
            }
            let competitions = (competition.events?.value ?? []).sorted { ($0.firstDay ?? "9999") < ($1.firstDay ?? "9999") }
            rows += competitions.filter { ($0.lastDay ?? $0.firstDay ?? "") >= Date.now.formatted(.iso8601.year().month().day()) }.prefix(12).map { "\($0.name) — \($0.dateLabel ?? "Dates pending") · FTCScout" }
            return rows.isEmpty ? "No upcoming events are available in the loaded team calendar or FTCScout feed. Open Events to refresh or add a team event." : rows.joined(separator: "\n")
        }
        if text.contains("low stock") || text.contains("low on stock") || text == "inventory" || text == "parts inventory" {
            let low = text.contains("low")
            let matches = inventory.filter { !low || $0.quantity <= $0.lowStockThreshold }.sorted { $0.name < $1.name }
            return matches.isEmpty ? (low ? "No low-stock parts in the loaded inventory." : "No parts in the loaded inventory.") :
                matches.prefix(20).map { "\($0.name): \($0.quantity) in stock" + ($0.location.isEmpty ? "" : " · \($0.location)") }.joined(separator: "\n")
        }
        if text.hasPrefix("where") || text.hasPrefix("how many") {
            let found = inventory.filter { !$0.name.isEmpty && text.contains($0.name.lowercased()) }
            if !found.isEmpty {
                return found.prefix(12).map { "\($0.name): \($0.quantity) in stock · \($0.location.isEmpty ? "Location not set" : $0.location)" }.joined(separator: "\n")
            }
        }
        if text == "open tasks" || text.contains("tasks are open") || text.contains("tasks still need") {
            let open = tasks.filter { $0.status != "done" }
            return open.isEmpty ? "No open tasks in the loaded workspace." : open.prefix(20).map { "\($0.title) — \($0.status)" }.joined(separator: "\n")
        }
        return nil
    }

    private var selectedContext: LocalAssistant.Context? {
        guard let event = competition.selected, let feed = competition.detail?.matches else { return nil }
        var format = Date.FormatStyle(date: .abbreviated, time: .shortened)
        format.timeZone = event.zone
        var facts = [event.name, "FTCScout schedule retrieved \(feed.fetchedAt.formatted(format)) \(event.zone.identifier)."]
        if feed.isStale { facts.append("This snapshot might be out of date.") }
        if let next = competition.upcomingMatch {
            let time = next.scheduledDate?.formatted(format) ?? "time pending"
            facts.append("Next match for FTC #\(competition.teamNumber): \(next.label), \(time), teams \(next.teamNumbers).")
        }
        for match in feed.value.filter({ $0.isPlayed }).suffix(6) {
            if let red = match.scores?.red?.totalPoints, let blue = match.scores?.blue?.totalPoints {
                facts.append("\(match.label): red \(red), blue \(blue), teams \(match.teamNumbers).")
            }
        }
        return .init(title: "FTCScout · \(feed.fetchedAt.formatted(format))", facts: facts.joined(separator: "\n"),
                     source: URL(string: "https://ftcscout.org/events/\(event.season)/\(event.code)"))
    }
}

struct FilmReviewView: View {
    let clip: FilmClip
    let file: URL
    let jump: (Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var start = 0.0
    @State private var length = 1.0
    @State private var focus = ""
    @State private var observations: [LocalAssistant.FrameObservation] = []
    @State private var task: Task<Void, Never>?
    @State private var error: String?
    @State private var availability: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Segment") {
                    Text(clip.title).font(.headline)
                    if clip.duration >= 1 {
                        let upperStart = max(0, clip.duration - 1)
                        if upperStart > 0 {
                            Slider(value: $start, in: 0...upperStart) { Text("Start time") }
                                .accessibilityValue(FilmClip.timecode(start))
                        }
                        LabeledContent("Start", value: FilmClip.timecode(start))
                        let upperLength = max(1, min(12, clip.duration - start))
                        if upperLength > 1 {
                            Slider(value: $length, in: 1...upperLength) { Text("Duration") }
                                .accessibilityValue("\(Int(length)) seconds")
                        }
                        LabeledContent("End", value: FilmClip.timecode(start + min(length, upperLength)))
                        TextField("What should you look for?", text: $focus, axis: .vertical)
                        if task != nil {
                            ProgressView("Reviewing frames on this device")
                            Button("Cancel Review") { task?.cancel() }
                        } else {
                            Button("Analyze Three Frames", action: analyze).disabled(availability != nil)
                        }
                    } else {
                        Text("Choose a clip at least one second long.").foregroundStyle(.secondary)
                    }
                    if let availability { Text(availability).foregroundStyle(.secondary) }
                    FormSaveError(message: error)
                }
                if !observations.isEmpty {
                    Section("Sampled Frames") {
                        ForEach(observations) { observation in
                            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                                Button("Jump to \(FilmClip.timecode(observation.seconds))") { jump(observation.seconds) }
                                Text(observation.text)
                            }
                        }
                        Text("Review the original clip to confirm each observation. Frames show individual moments.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Local Film Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        .onChange(of: start) { _, value in length = min(length, max(1, clip.duration - value)) }
        .onAppear { availability = LocalAssistant.availabilityMessage(for: .film) }
        .onDisappear { task?.cancel() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { availability = LocalAssistant.availabilityMessage(for: .film) }
            if phase == .background { task?.cancel() }
        }
    }

    private func analyze() {
        guard task == nil else { return }
        error = nil
        observations = []
        let lower = start
        let upper = min(clip.duration, lower + length)
        let subject = focus.trimmed
        task = Task {
            defer { task = nil }
            do { observations = try await LocalAssistant.review(file: file, start: lower, end: upper, focus: subject) }
            catch is CancellationError { return }
            catch { self.error = (error as? WorkspaceError)?.localizedDescription ?? "Couldn’t review these frames. Try a different segment." }
        }
    }
}
