import DesignSystem
import Domain
import SwiftUI

/// Device-local preference (ADR-016): off removes every game clock. Not synced,
/// so it needs no change to the CloudKit-backed settings.
enum GameSettings {
    static let timedKey = "games.timed"
}

/// Pool, levels and personal best. Pushed from the Play section of the Quiz screen.
struct SpeedRoundSetupView: View {
    let dependencies: AppDependencies
    @AppStorage(GameSettings.timedKey) private var timed = true
    @State private var pool: QuizPool = .mixed
    @State private var levels: Set<TOPIKLevel> = []
    @State private var best: Int?
    @State private var launch: SpeedRoundLaunch?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                HSCard {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Label(timed ? "60 seconds" : "20 questions, no timer", systemImage: timed ? "timer" : "list.number")
                            .font(Typography.headline)
                        Text("Tap an answer to lock it in. Correct answers in a row raise the points: ×2 from 5, ×3 from 10. Every answer counts towards your streak, goal and reviews.")
                            .font(Typography.caption)
                            .foregroundStyle(HSColor.textSecondary)
                        if !timed {
                            Text("Turn the timer on in Settings > Timed games.")
                                .font(Typography.caption)
                                .foregroundStyle(HSColor.textSecondary)
                        }
                    }
                }

                if let best {
                    StatTile(title: "Personal best", value: best.formatted(), systemImage: "trophy", tint: HSColor.warning)
                        .accessibilityIdentifier("speedRound.best")
                }

                SectionHeader("Pool")
                Picker("Pool", selection: $pool) {
                    Text("Mixed").tag(QuizPool.mixed)
                    Text("Vocabulary").tag(QuizPool.vocabulary)
                    Text("Grammar").tag(QuizPool.grammar)
                }
                .pickerStyle(.segmented)

                SectionHeader("Levels")
                HStack(spacing: Spacing.sm) {
                    ForEach(TOPIKLevel.allCases, id: \.self) { level in
                        FilterChip(title: "L\(level.rawValue)", isOn: levels.contains(level), tint: HSColor.level(level.rawValue)) {
                            if levels.contains(level) { levels.remove(level) } else { levels.insert(level) }
                        }
                    }
                }
                Text(levels.isEmpty ? "All levels" : "Selected levels only").font(Typography.caption).foregroundStyle(HSColor.textSecondary)

                HSButton("Start", systemImage: "bolt.fill") {
                    launch = SpeedRoundLaunch(setup: SpeedRoundSetup(pool: pool, levels: levels, timed: timed))
                }
                .accessibilityIdentifier("speedRound.start")
                .padding(.top, Spacing.md)
            }
            .padding(Spacing.md)
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .background(HSColor.background)
        .navigationTitle("Speed Round")
        .sheet(item: $launch, onDismiss: { Task { await loadBest() } }) { launch in
            SpeedRoundView(viewModel: SpeedRoundViewModel(setup: launch.setup, dependencies: dependencies))
                .interactiveDismissDisabled()
                #if os(macOS)
                .frame(minWidth: 560, minHeight: 640)
                #endif
        }
        .task { await loadBest() }
    }

    private func loadBest() async {
        best = try? await dependencies.speedRoundBest.execute()
    }
}

struct SpeedRoundLaunch: Identifiable {
    let id = UUID()
    let setup: SpeedRoundSetup
}

struct SpeedRoundView: View {
    @State private var viewModel: SpeedRoundViewModel
    @State private var showEndConfirmation = false
    @Environment(\.dismiss) private var dismiss

    init(viewModel: SpeedRoundViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        NavigationStack {
            content
                .background(HSColor.background)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(viewModel.isPlaying ? "End" : "Close") {
                            if viewModel.isPlaying { showEndConfirmation = true } else { dismiss() }
                        }
                    }
                    ToolbarItem(placement: .principal) {
                        if viewModel.isPlaying { clockLabel }
                    }
                }
                .confirmationDialog("End this round?", isPresented: $showEndConfirmation, titleVisibility: .visible) {
                    Button("End round", role: .destructive) { Task { await viewModel.end() } }
                    Button("Keep going", role: .cancel) {}
                } message: {
                    Text("Your answers so far are saved.")
                }
        }
        .task { await viewModel.load() }
        // Drives the countdown while playing; cancelled when the round ends.
        .task(id: viewModel.isPlaying) {
            guard viewModel.isPlaying, viewModel.setup.timed else { return }
            while !Task.isCancelled, viewModel.isPlaying {
                try? await Task.sleep(for: .milliseconds(250))
                await viewModel.tick()
            }
        }
        .sensoryFeedback(trigger: viewModel.flash) { _, flash in
            guard let flash else { return nil }
            return flash.isCorrect ? .success : .error
        }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .playing:
            playScreen
        case let .finished(result):
            SpeedRoundResultsView(result: result) { dismiss() }
        case let .failed(message):
            ErrorStateView(message: message, retry: nil)
        }
    }

    @ViewBuilder
    private var clockLabel: some View {
        if let remaining = viewModel.remaining {
            let seconds = Int(remaining.rounded(.up))
            Label("0:\(String(format: "%02d", seconds))", systemImage: "timer")
                .font(Typography.headline)
                .monospacedDigit()
                .foregroundStyle(seconds <= 10 ? HSColor.danger : HSColor.textPrimary)
                .accessibilityLabel("\(seconds) seconds left")
                .accessibilityIdentifier("speedRound.clock")
        } else {
            Text(viewModel.progressText).font(Typography.caption).monospacedDigit()
        }
    }

    private var playScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                scoreBar
                if let question = viewModel.currentQuestion {
                    if let passage = question.passage {
                        HSCard { HangulText(passage, style: .body) }
                    }
                    HangulText(question.prompt, style: QuizFlowView.promptStyle(for: question))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(spacing: Spacing.sm) {
                        ForEach(Array(question.options.enumerated()), id: \.element.id) { index, option in
                            OptionRow(index: index, text: option.text, state: viewModel.optionState(for: option)) {
                                Task { await viewModel.answer(option.id) }
                            }
                            .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [])
                        }
                    }
                    .id(question.id)
                }
            }
            .padding(Spacing.md)
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
        }
    }

    private var scoreBar: some View {
        HStack(spacing: Spacing.md) {
            Label(viewModel.score.points.formatted(), systemImage: "star.fill")
                .font(Typography.headline)
                .monospacedDigit()
                .accessibilityLabel("\(viewModel.score.points) points")
            Spacer()
            if viewModel.score.streak > 0 {
                Label("\(viewModel.score.streak) in a row", systemImage: "flame.fill")
                    .font(Typography.caption)
                    .foregroundStyle(HSColor.warning)
            }
            if viewModel.score.nextMultiplier > 1 {
                Text("×\(viewModel.score.nextMultiplier)")
                    .font(Typography.headline)
                    .foregroundStyle(HSColor.accent)
                    .accessibilityLabel("Next correct answer scores times \(viewModel.score.nextMultiplier)")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("speedRound.score")
    }
}

struct SpeedRoundResultsView: View {
    let result: SpeedRoundResult
    let done: () -> Void
    @Environment(LearnerPreferences.self) private var preferences
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.lg) {
                VStack(spacing: Spacing.xs) {
                    Text(result.score.points.formatted())
                        .font(.system(size: 56, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("points").font(Typography.caption).foregroundStyle(HSColor.textSecondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("speedRound.finalScore")
                .padding(.top, Spacing.lg)

                if result.isNewBest {
                    Label("New personal best", systemImage: "trophy.fill")
                        .font(Typography.headline)
                        .foregroundStyle(HSColor.success)
                } else if result.timed, let best = result.previousBest {
                    Text("Personal best: \(best.formatted())").font(Typography.caption).foregroundStyle(HSColor.textSecondary)
                }

                LazyVGrid(columns: Layout.tileColumns(for: dynamicTypeSize, minimum: 120), spacing: Spacing.md) {
                    StatTile(title: "Answered", value: result.score.answered.formatted(), systemImage: "bolt")
                    StatTile(title: "Correct", value: result.score.correct.formatted(), systemImage: "checkmark.circle", tint: HSColor.success)
                    StatTile(title: "Best run", value: result.score.bestStreak.formatted(), systemImage: "flame", tint: HSColor.warning)
                }

                if !result.quiz.incorrect.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        SectionHeader("Review these")
                        ForEach(result.quiz.incorrect) { answer in
                            IncorrectAnswerRow(answer: answer, glossLanguage: preferences.glossLanguage)
                        }
                    }
                }

                HSButton("Done", systemImage: "checkmark", action: done)
            }
            .padding(Spacing.md)
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Results")
    }
}
