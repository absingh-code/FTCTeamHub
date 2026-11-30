import SwiftUI

struct LocalAssistantView: View {
    @Environment(CompetitionWorkspace.self) private var competition
    @Environment(\.scenePhase) private var scenePhase
    @State private var question = ""
    @State private var useEvent = false
    @State private var answer: String?
    @State private var usedContext: LocalAssistant.Context?
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var availability: String?

    var body: some View {
        Form {
            Section {
                TextField("Ask an FTC question", text: $question, axis: .vertical)
                    .lineLimit(2...4)
                if let event = competition.selected, competition.detail?.matches != nil {
                    Toggle("Include \(event.name) schedule", isOn: $useEvent)
                }
                if let availability { Text(availability).foregroundStyle(.secondary) }
                if task != nil {
                    ProgressView("Answering on this device")
                    Button("Cancel", action: cancel)
                } else {
                    Button("Ask", action: ask).disabled(question.trimmed.isEmpty || availability != nil)
                }
                FormSaveError(message: error)
            } footer: {
                Text("Questions and replies stay on this device. Confirm official rules and results with their source.")
            }
            if let answer {
                Section(usedContext == nil ? "General Answer" : "Answer with Event Context") {
                    Text(answer).textSelection(.enabled)
                    if let usedContext {
                        if let source = usedContext.source { Link(usedContext.title, destination: source) }
                        else { Text(usedContext.title).foregroundStyle(.secondary) }
                    }
                    Button("Clear Answer") { self.answer = nil; usedContext = nil; question = "" }
                }
            }
        }
        .navigationTitle("Local Assistant")
        .onAppear { updateAvailability() }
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
        let selection = useEvent ? selectedContext : nil
        task = Task {
            defer { task = nil }
            do {
                let value = try await LocalAssistant.ask(input, context: selection)
                try Task.checkCancellation()
                usedContext = selection
                answer = value
            } catch is CancellationError { return }
            catch { self.error = (error as? WorkspaceError)?.localizedDescription ?? "The on-device model couldn’t answer. Try a shorter question." }
        }
    }

    private func cancel() { task?.cancel() }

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
