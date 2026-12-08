import DesignSystem
import Domain
import SwiftUI

/// Speaking practice (ADR-014): choose a level, get a random topic, see past answers.
struct SpeakingHomeView: View {
    let dependencies: AppDependencies
    @State private var viewModel: SpeakingHomeViewModel
    @AppStorage("speaking.level") private var levelRaw = TOPIKLevel.level3.rawValue
    @State private var type: SpeakingTaskType?

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        _viewModel = State(initialValue: SpeakingHomeViewModel(dependencies: dependencies))
    }

    /// The saved level when topics exist for it, otherwise the lowest level that has topics.
    private var level: TOPIKLevel {
        let saved = TOPIKLevel(rawValue: levelRaw) ?? .level3
        return viewModel.levels.isEmpty || viewModel.levels.contains(saved) ? saved : viewModel.levels[0]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                SectionHeader("Target level")
                Picker("Target level", selection: $levelRaw) {
                    ForEach(viewModel.levels, id: \.self) { Text("Level \($0.rawValue)").tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("speaking.level")

                SectionHeader("Task type")
                Picker("Task type", selection: $type) {
                    Text("Any").tag(SpeakingTaskType?.none)
                    ForEach(SpeakingTaskType.allCases, id: \.self) { Text($0.title).tag(SpeakingTaskType?.some($0)) }
                }
                .pickerStyle(.menu)

                NavigationLink {
                    SpeakingPracticeView(level: level, type: type, task: nil, dependencies: dependencies)
                } label: {
                    Label("Get a random topic", systemImage: "shuffle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HSButtonStyle(.primary))
                .accessibilityIdentifier("speaking.start")

                Text("You record your answer and it is turned into text on this device. The audio never leaves it. Pronunciation is not graded.")
                    .font(Typography.caption)
                    .foregroundStyle(HSColor.textSecondary)

                if let message = viewModel.errorMessage {
                    Text(message).font(Typography.caption).foregroundStyle(HSColor.danger)
                }
                if !viewModel.history.isEmpty {
                    SectionHeader("Your answers")
                    ForEach(viewModel.history) { item in
                        NavigationLink {
                            SpeakingPracticeView(level: item.task.level, type: nil, task: item.task, dependencies: dependencies)
                        } label: {
                            SpeakingHistoryRow(item: item)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(Spacing.md)
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .background(HSColor.background)
        .navigationTitle("Speaking")
        .task { await viewModel.load() }
    }
}

struct SpeakingHistoryRow: View {
    let item: SpeakingHistoryItem

    var body: some View {
        HSCard {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HangulText(item.task.prompt, style: .body).lineLimit(2)
                HStack(spacing: Spacing.sm) {
                    LevelBadge(level: item.task.level.rawValue)
                    Text(item.attempt.createdAt.formatted(date: .abbreviated, time: .shortened))
                    Text("\(Int(item.attempt.speakingSeconds.rounded())) s")
                    if let verdict = item.attempt.feedback?.verdict { Text(verdict.title) }
                    Spacer()
                    Text("\(item.score.total) / 100")
                        .fontWeight(.semibold)
                        .foregroundStyle(HSColor.textPrimary)
                        .accessibilityLabel("Practice score \(item.score.total) out of 100")
                }
                .font(Typography.caption)
                .foregroundStyle(HSColor.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension SpeakingFeedback.Verdict {
    var title: String {
        switch self {
        case .belowTarget: return "Below target level"
        case .atTarget: return "At target level"
        case .aboveTarget: return "Above target level"
        }
    }
}

extension SpeakingFeedback.Rating {
    var title: String {
        switch self {
        case .below: return "Below"
        case .meets: return "Meets"
        case .exceeds: return "Exceeds"
        }
    }
}

/// One topic: prepare, record, read the transcript, check and review.
struct SpeakingPracticeView: View {
    @State private var viewModel: SpeakingPracticeViewModel
    @Environment(LearnerPreferences.self) private var preferences
    @Environment(AssistantModel.self) private var assistant
    @Environment(\.scenePhase) private var scenePhase
    @State private var showModelAnswer = false

    init(level: TOPIKLevel, type: SpeakingTaskType?, task: SpeakingTask?, dependencies: AppDependencies) {
        _viewModel = State(initialValue: SpeakingPracticeViewModel(level: level, type: type, task: task, dependencies: dependencies))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                switch viewModel.phase {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity)
                case .empty:
                    ContentUnavailableView("No topics", systemImage: "mic.slash", description: Text("No speaking topic matches this level and task type."))
                case .ready, .preparing, .recording, .transcribing, .finished:
                    if let task = viewModel.task { content(task) }
                }
            }
            .padding(Spacing.md)
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(HSColor.background)
        .navigationTitle(viewModel.task?.type.title ?? "Speaking")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Another topic", systemImage: "shuffle") {
                    showModelAnswer = false
                    Task { await viewModel.nextTopic() }
                }
                .disabled(viewModel.phase == .loading || viewModel.phase == .transcribing)
                .accessibilityIdentifier("speaking.next")
            }
        }
        .task {
            viewModel.language = preferences.glossLanguage
            await viewModel.load()
        }
        .onChange(of: preferences.glossLanguage) { _, language in viewModel.language = language }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { Task { await viewModel.interrupt() } }
        }
        .onDisappear { Task { await viewModel.abandonCapture() } }
    }

    @ViewBuilder
    private func content(_ task: SpeakingTask) -> some View {
        SpeakingTopicCard(task: task)
        controls(task)
        if viewModel.microphoneDenied {
            SpeakingNotice(
                systemImage: "mic.slash",
                text: "HanguStep cannot use the microphone. Allow it in Settings to record your answer.",
                showsSettingsLink: true
            )
            .accessibilityIdentifier("speaking.microphoneDenied")
        }
        if let message = viewModel.errorMessage {
            Text(message).font(Typography.caption).foregroundStyle(HSColor.danger)
        }
        if viewModel.phase == .finished {
            result
        }
        if viewModel.canShowModelAnswer {
            DisclosureGroup("Model answer", isExpanded: $showModelAnswer) {
                HangulText(task.modelAnswer, style: .body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("speaking.modelAnswer")
            }
        }
        if !viewModel.attempts.isEmpty {
            history
        }
    }

    // MARK: Controls

    @ViewBuilder
    private func controls(_ task: SpeakingTask) -> some View {
        switch viewModel.phase {
        case .ready, .finished:
            let again = viewModel.phase == .finished || viewModel.canShowModelAnswer
            VStack(spacing: Spacing.sm) {
                HSButton(again ? "Prepare and record again" : "Start preparing", systemImage: "timer") { viewModel.startPreparing() }
                    .accessibilityIdentifier("speaking.prepare")
                HSButton("Record now", systemImage: "mic.fill", variant: .secondary) { Task { await viewModel.startRecording() } }
                    .accessibilityIdentifier("speaking.record")
                Text("\(task.prepSeconds) s to prepare, then up to \(task.answerSeconds) s to answer.")
                    .font(Typography.caption)
                    .foregroundStyle(HSColor.textSecondary)
            }
        case let .preparing(remaining):
            SpeakingCountdown(title: "Prepare your answer", remaining: remaining, total: task.prepSeconds, tint: HSColor.accent)
            HSButton("Record now", systemImage: "mic.fill") { Task { await viewModel.startRecording() } }
                .accessibilityIdentifier("speaking.record")
        case let .recording(remaining):
            SpeakingCountdown(title: "Recording", remaining: remaining, total: task.answerSeconds, tint: HSColor.danger)
            HSButton("Stop", systemImage: "stop.fill", variant: .destructive) { Task { await viewModel.stopRecording() } }
                .accessibilityIdentifier("speaking.stop")
        case .transcribing:
            HStack(spacing: Spacing.sm) {
                ProgressView().controlSize(.small)
                Text("Turning your recording into text on this device…").font(Typography.caption).foregroundStyle(HSColor.textSecondary)
            }
        case .loading, .empty:
            EmptyView()
        }
    }

    // MARK: Result

    @ViewBuilder
    private var result: some View {
        if viewModel.hasRecording {
            Button {
                Task { await viewModel.playRecording() }
            } label: {
                Label("Play my latest recording", systemImage: "play.circle")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("speaking.play")
        }
        if let problem = viewModel.transcriptProblem {
            switch problem {
            case .recognitionDenied:
                SpeakingNotice(
                    systemImage: "waveform.slash",
                    text: "Speech recognition is not allowed for HanguStep, so there is no transcript and no feedback. You can still listen to your recording and compare it with the model answer.",
                    showsSettingsLink: true
                )
            case .recognitionUnsupported:
                SpeakingNotice(
                    systemImage: "waveform.slash",
                    text: "This device cannot recognise Korean speech offline, so there is no transcript and no feedback. HanguStep never sends your audio to a server. You can still listen to your recording and compare it with the model answer.",
                    showsSettingsLink: false
                )
            case let .failed(message):
                SpeakingNotice(systemImage: "exclamationmark.triangle", text: message, showsSettingsLink: false)
            }
        }
        if let attempt = viewModel.current {
            attemptPanel(attempt)
        }
    }

    private func attemptPanel(_ attempt: SpeakingAttempt) -> some View {
        HSCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Label(
                    "\(attempt.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(Int(attempt.speakingSeconds.rounded())) s\(attempt.transcriptEdited ? " · edited" : "")",
                    systemImage: "text.quote"
                )
                .font(Typography.caption)
                .foregroundStyle(HSColor.textSecondary)
                if viewModel.isEditing {
                    TextEditor(text: $viewModel.draft)
                        .accessibilityLabel("Transcript")
                        .accessibilityIdentifier("speaking.editor")
                        .font(Typography.hangulBody)
                        .frame(minHeight: 140)
                        .padding(Spacing.xs)
                        .scrollContentBackground(.hidden)
                        .background(HSColor.surface, in: RoundedRectangle(cornerRadius: Radius.md))
                        .overlay(RoundedRectangle(cornerRadius: Radius.md).stroke(HSColor.separator))
                    HStack(spacing: Spacing.sm) {
                        Button("Save correction") { Task { await viewModel.saveEdit() } }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("speaking.saveEdit")
                        Button("Cancel") { viewModel.cancelEditing() }
                    }
                    .font(Typography.caption)
                } else {
                    HangulText(attempt.transcript, style: .body, highlighting: attempt.feedback?.unclearPhrases ?? [])
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("speaking.transcript")
                    Button("Fix misheard words") { viewModel.beginEditing() }
                        .font(Typography.caption)
                        .accessibilityIdentifier("speaking.edit")
                }
                Text("This is what the recogniser heard, which may differ from what you said.")
                    .font(Typography.caption)
                    .foregroundStyle(HSColor.textSecondary)
                if let score = viewModel.score(for: attempt) {
                    SpeakingScoreView(score: score)
                }
                if let feedback = attempt.feedback {
                    SpeakingFeedbackView(feedback: feedback)
                }
                reviewControls
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("speaking.attempt")
    }

    @ViewBuilder
    private var reviewControls: some View {
        if viewModel.isReviewing {
            HStack(spacing: Spacing.sm) {
                ProgressView().controlSize(.small)
                Text("Reviewing your answer…").font(Typography.caption).foregroundStyle(HSColor.textSecondary)
            }
        } else if assistant.canReviewSpeaking {
            Button {
                Task { await viewModel.requestFeedback() }
            } label: {
                Label("Suggest corrections (on-device)", systemImage: "sparkles")
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.isEditing)
            .accessibilityIdentifier("speaking.feedback")
            if let message = viewModel.reviewError {
                Text(message).font(Typography.caption).foregroundStyle(HSColor.danger)
            }
        } else {
            Text(assistant.availableProviders.contains(.appleOnDevice)
                 ? "These checks work offline and are free. For suggested corrections, choose Apple Intelligence (on-device) as the assistant in Settings."
                 : "These checks work offline and are free. Compare your answer with the model answer below.")
                .font(Typography.caption)
                .foregroundStyle(HSColor.textSecondary)
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Your answers on this topic")
            ForEach(viewModel.attempts) { attempt in
                Button {
                    viewModel.select(attempt)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(attempt.createdAt.formatted(date: .abbreviated, time: .shortened))
                            Text("\(Int(attempt.speakingSeconds.rounded())) s · \(SpeakingText.syllableCount(attempt.transcript)) syllables")
                                .foregroundStyle(HSColor.textSecondary)
                        }
                        Spacer()
                        if let verdict = attempt.feedback?.verdict { Text(verdict.title) }
                        if let score = viewModel.score(for: attempt) {
                            Text("\(score.total) / 100")
                                .fontWeight(.semibold)
                                .accessibilityLabel("Practice score \(score.total) out of 100")
                        }
                    }
                    .font(Typography.caption)
                    .padding(.vertical, Spacing.xs)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isBusy)
            }
        }
    }
}

struct SpeakingTopicCard: View {
    let task: SpeakingTask
    @Environment(LearnerPreferences.self) private var preferences
    @State private var showTranslation = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                LevelBadge(level: task.level.rawValue)
                Text(task.type.title).font(Typography.caption).foregroundStyle(HSColor.textSecondary)
            }
            HangulText(task.prompt, style: .body)
                .font(Typography.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("speaking.prompt")
            if let material = task.material {
                HSCard {
                    HangulText(material, style: .body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
            DisclosureGroup("Translation", isExpanded: $showTranslation) {
                PreferredGlossText(gloss: task.translation, showSecondary: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HSCard {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("Try to use").font(.caption.weight(.semibold)).foregroundStyle(HSColor.textSecondary)
                    ForEach(task.hints, id: \.self) { hint in
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                            HangulText(hint.korean, style: .body)
                            Text(hint.meaning.text(in: preferences.glossLanguage))
                                .font(Typography.caption)
                                .foregroundStyle(HSColor.textSecondary)
                                .scriptSpacing(preferences.glossLanguage == .khmer ? .khmer : .latin)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                        Text("Grammar").font(Typography.caption).foregroundStyle(HSColor.textSecondary)
                        HangulText(task.grammar.pattern, style: .body)
                    }
                    .accessibilityElement(children: .combine)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            DisclosureGroup("Tips") {
                PreferredGlossText(gloss: task.tips, showSecondary: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct SpeakingCountdown: View {
    let title: LocalizedStringKey
    let remaining: Int
    let total: Int
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                Text(title).font(Typography.headline)
                Spacer()
                Text("\(remaining) s").font(Typography.headline.monospacedDigit())
            }
            ProgressView(value: Double(max(total - remaining, 0)), total: Double(max(total, 1)))
                .tint(tint)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(remaining) seconds left")
        .accessibilityIdentifier("speaking.countdown")
    }
}

struct SpeakingNotice: View {
    let systemImage: String
    let text: String
    let showsSettingsLink: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        HSCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Label(text, systemImage: systemImage)
                    .font(Typography.caption)
                    .foregroundStyle(HSColor.textPrimary)
                if showsSettingsLink, let url = Self.settingsURL {
                    Button("Open Settings") { openURL(url) }
                        .font(Typography.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The app's own page in Settings on iOS; the Privacy pane on macOS.
    static var settingsURL: URL? {
        #if os(iOS)
        return URL(string: UIApplication.openSettingsURLString)
        #else
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        #endif
    }
}

/// The practice score with its four parts. Always says it is not a TOPIK score.
struct SpeakingScoreView: View {
    let score: SpeakingPracticeScore

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text("Practice score").font(.caption.weight(.semibold)).foregroundStyle(HSColor.textSecondary)
                Spacer()
                Text("\(score.total) / 100")
                    .font(Typography.headline)
                    .accessibilityIdentifier("speaking.score")
            }
            .accessibilityElement(children: .combine)
            ForEach(score.parts, id: \.kind) { part in
                HStack {
                    Text(part.kind.title)
                    Spacer()
                    Text(part.points.map { "\($0) / \(SpeakingPracticeScore.Part.outOf)" } ?? "not measured")
                }
                .font(Typography.caption)
                .foregroundStyle(HSColor.textSecondary)
                .accessibilityElement(children: .combine)
            }
            Text("Not a TOPIK score. It counts time, hint words, the target grammar and how sure the recogniser was. It cannot tell whether your Korean is correct.")
                .font(Typography.caption)
                .foregroundStyle(HSColor.textSecondary)
        }
        .padding(.vertical, Spacing.xs)
    }
}

struct SpeakingFeedbackView: View {
    let feedback: SpeakingFeedback

    private var spacing: Script { feedback.language == .khmer ? .khmer : .latin }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Label(feedback.providerName, systemImage: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(HSColor.accent)
            if let verdict = feedback.verdict {
                Text("Estimated: \(verdict.title)")
                    .font(Typography.headline)
                    .accessibilityIdentifier("speaking.verdict")
            }
            ForEach(Array(feedback.checks.enumerated()), id: \.offset) { _, check in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(check.name).font(.caption.weight(.semibold))
                        Spacer()
                        switch check.passed {
                        case true?:
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(HSColor.success).accessibilityLabel("Passed")
                        case false?:
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(HSColor.warning).accessibilityLabel("Needs work")
                        case nil:
                            Image(systemName: "info.circle").foregroundStyle(HSColor.textSecondary).accessibilityLabel("Information")
                        }
                    }
                    Text(check.comment).font(Typography.caption).scriptSpacing(spacing)
                }
            }
            ForEach(Array(feedback.criteria.enumerated()), id: \.offset) { _, criterion in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(criterion.name).font(.caption.weight(.semibold))
                        Spacer()
                        Text(criterion.rating.title).font(Typography.caption)
                    }
                    Text(criterion.comment).font(Typography.caption).scriptSpacing(spacing)
                }
            }
            if !feedback.corrections.isEmpty {
                Text("Suggested changes").font(.caption.weight(.semibold)).padding(.top, Spacing.xs)
                ForEach(Array(feedback.corrections.enumerated()), id: \.offset) { _, correction in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(correction.original).strikethrough().foregroundStyle(HSColor.danger)
                        Text(correction.suggestion).foregroundStyle(HSColor.success)
                        if !correction.reason.isEmpty {
                            Text(correction.reason).font(Typography.caption).foregroundStyle(HSColor.textSecondary)
                        }
                    }
                    .font(Typography.hangulBody)
                    .accessibilityElement(children: .combine)
                }
            }
            if let improved = feedback.improvedAnswer, !improved.isEmpty {
                Text("Suggested version of your answer").font(.caption.weight(.semibold)).padding(.top, Spacing.xs)
                HangulText(improved, style: .body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            Text(feedback.summary)
                .font(Typography.body)
                .scriptSpacing(spacing)
                .textSelection(.enabled)
            Text("Pronunciation is not graded.")
                .font(Typography.caption)
                .foregroundStyle(HSColor.textSecondary)
        }
        .padding(Spacing.sm)
        .background(HSColor.background, in: RoundedRectangle(cornerRadius: Radius.md))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("speaking.feedbackPanel")
    }
}
