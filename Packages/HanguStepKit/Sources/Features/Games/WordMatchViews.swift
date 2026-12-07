import DesignSystem
import Domain
import SwiftUI

/// Levels and meaning language. Pushed from the Play section of the Quiz screen.
struct WordMatchSetupView: View {
    let dependencies: AppDependencies
    @Environment(LearnerPreferences.self) private var preferences
    @AppStorage(GameSettings.timedKey) private var timed = true
    @State private var levels: Set<TOPIKLevel> = []
    @State private var meaning: WordMatchMeaning?
    @State private var launch: WordMatchLaunch?

    /// Defaults to the learner's gloss language until they pick.
    private var chosenMeaning: WordMatchMeaning {
        meaning ?? (preferences.glossLanguage == .khmer ? .khmer : .english)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                HSCard {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Label(timed ? "90 seconds" : "No timer", systemImage: timed ? "timer" : "clock")
                            .font(Typography.headline)
                        Text("Tap a Korean word, then its meaning. Words due for review come first, then words you have missed. Practice only: games here do not change your streak, goal or reviews.")
                            .font(Typography.caption)
                            .foregroundStyle(HSColor.textSecondary)
                        if !timed {
                            Text("Turn the timer on in Settings > Timed games.")
                                .font(Typography.caption)
                                .foregroundStyle(HSColor.textSecondary)
                        }
                    }
                }

                SectionHeader("Meanings in")
                Picker("Meanings in", selection: Binding(get: { chosenMeaning }, set: { meaning = $0 })) {
                    Text("Khmer").tag(WordMatchMeaning.khmer)
                    Text("English").tag(WordMatchMeaning.english)
                    Text("Both").tag(WordMatchMeaning.both)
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

                HSButton("Start", systemImage: "square.grid.2x2.fill") {
                    launch = WordMatchLaunch(setup: WordMatchSetup(levels: levels, meaning: chosenMeaning, timed: timed))
                }
                .accessibilityIdentifier("wordMatch.start")
                .padding(.top, Spacing.md)
            }
            .padding(Spacing.md)
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .background(HSColor.background)
        .navigationTitle("Word Match")
        .sheet(item: $launch) { launch in
            WordMatchView(viewModel: WordMatchViewModel(setup: launch.setup, dependencies: dependencies))
                .interactiveDismissDisabled()
                #if os(macOS)
                .frame(minWidth: 560, minHeight: 640)
                #endif
        }
    }
}

struct WordMatchLaunch: Identifiable {
    let id = UUID()
    let setup: WordMatchSetup
}

struct WordMatchView: View {
    @State private var viewModel: WordMatchViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(viewModel: WordMatchViewModel) {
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
                        // Nothing is recorded, so ending needs no confirmation.
                        Button(viewModel.isPlaying ? "End" : "Close") {
                            if viewModel.isPlaying { viewModel.end() } else { dismiss() }
                        }
                    }
                    ToolbarItem(placement: .principal) {
                        if viewModel.isPlaying { clockLabel }
                    }
                }
        }
        .task { await viewModel.load() }
        .task(id: viewModel.isPlaying) {
            while !Task.isCancelled, viewModel.isPlaying {
                try? await Task.sleep(for: .milliseconds(250))
                viewModel.tick()
            }
        }
        .sensoryFeedback(.success, trigger: viewModel.game.pairsMatched)
        .sensoryFeedback(.error, trigger: viewModel.game.misses)
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .playing:
            boardScreen
        case let .finished(result):
            WordMatchResultsView(result: result) { dismiss() }
        case let .failed(message):
            ErrorStateView(message: message, retry: nil)
        }
    }

    private var clockLabel: some View {
        let seconds = Int(viewModel.setup.timed ? viewModel.clockSeconds.rounded(.up) : viewModel.clockSeconds.rounded(.down))
        let text = "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
        return Label(text, systemImage: viewModel.setup.timed ? "timer" : "clock")
            .font(Typography.headline)
            .monospacedDigit()
            .foregroundStyle(viewModel.setup.timed && seconds <= 10 ? HSColor.danger : HSColor.textPrimary)
            .accessibilityLabel(viewModel.setup.timed ? "\(seconds) seconds left" : "\(seconds) seconds")
            .accessibilityIdentifier("wordMatch.clock")
    }

    private var boardScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack {
                    Label("\(viewModel.game.pairsMatched) matched", systemImage: "checkmark.circle")
                    Spacer()
                    Text("Board \(viewModel.game.boardsCleared + 1)")
                }
                .font(Typography.caption)
                .foregroundStyle(HSColor.textSecondary)
                .accessibilityElement(children: .combine)

                if let board = viewModel.board {
                    // Side by side normally; stacked at accessibility sizes so long
                    // Khmer meanings keep a readable width.
                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: Spacing.lg))
                        : AnyLayout(HStackLayout(alignment: .top, spacing: Spacing.md))
                    layout {
                        VStack(spacing: Spacing.sm) {
                            if dynamicTypeSize.isAccessibilitySize { SectionHeader("Korean") }
                            ForEach(board.pairs) { pair in
                                MatchTile(text: pair.hangul, isKorean: true, state: viewModel.wordState(pair.id), misses: viewModel.game.misses) {
                                    viewModel.tapWord(pair.id)
                                }
                                .accessibilityLabel("Korean word \(pair.hangul)")
                            }
                        }
                        VStack(spacing: Spacing.sm) {
                            if dynamicTypeSize.isAccessibilitySize { SectionHeader("Meanings") }
                            ForEach(board.meanings) { pair in
                                MatchTile(text: viewModel.meaningText(pair), isKorean: false, state: viewModel.meaningState(pair.id), misses: viewModel.game.misses) {
                                    viewModel.tapMeaning(pair.id)
                                }
                                .accessibilityLabel("Meaning: \(viewModel.meaningText(pair))")
                            }
                        }
                    }
                    .id(viewModel.game.boardsCleared)
                }
            }
            .padding(Spacing.md)
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
        }
    }
}

/// One tile. A matched tile keeps its place but fades out; a wrong one shakes,
/// or only turns red when Reduce Motion is on.
private struct MatchTile: View {
    let text: String
    let isKorean: Bool
    let state: WordMatchViewModel.TileState
    let misses: Int
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Group {
                if isKorean {
                    HangulText(text, style: .title)
                } else {
                    Text(text)
                        .font(Typography.body)
                        .scriptSpacing(text.unicodeScalars.contains { (0x1780...0x17FF).contains($0.value) } ? .khmer : .latin)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: Layout.optionRowHeight)
            .padding(.horizontal, Spacing.sm)
            .background(background, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(border, lineWidth: state == .idle ? 1 : 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(state == .matched)
        .opacity(state == .matched ? 0 : 1)
        .modifier(Shake(amount: reduceMotion || state != .wrong ? 0 : 6, shakes: CGFloat(misses)))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: state)
        .accessibilityHidden(state == .matched)
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(state == .selected ? .isSelected : [])
    }

    private var background: Color {
        switch state {
        case .selected: return HSColor.accent.opacity(0.15)
        case .wrong: return HSColor.danger.opacity(0.15)
        default: return HSColor.surface
        }
    }

    private var border: Color {
        switch state {
        case .selected: return HSColor.accent
        case .wrong: return HSColor.danger
        default: return HSColor.separator
        }
    }

    private var accessibilityValue: String {
        switch state {
        case .selected: return String(localized: "selected")
        case .wrong: return String(localized: "not a match")
        default: return String(localized: "not matched")
        }
    }
}

private struct Shake: GeometryEffect {
    var amount: CGFloat
    var shakes: CGFloat
    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: amount * sin(shakes * .pi * 4), y: 0))
    }
}

struct WordMatchResultsView: View {
    let result: WordMatchResult
    let done: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.lg) {
                VStack(spacing: Spacing.xs) {
                    Text(result.pairsMatched.formatted())
                        .font(.system(size: 56, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("pairs matched").font(Typography.caption).foregroundStyle(HSColor.textSecondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("wordMatch.finalScore")
                .padding(.top, Spacing.lg)

                LazyVGrid(columns: Layout.tileColumns(for: dynamicTypeSize, minimum: 120), spacing: Spacing.md) {
                    StatTile(title: "First try", value: result.firstTryAccuracy.formatted(.percent.precision(.fractionLength(0))), systemImage: "target", tint: HSColor.success)
                    StatTile(title: "Boards", value: result.boardsCleared.formatted(), systemImage: "square.grid.2x2")
                    StatTile(title: "Time", value: Duration.seconds(result.duration.rounded()).formatted(.time(pattern: .minuteSecond)), systemImage: "clock")
                }

                Text("Practice only: this game is not saved.")
                    .font(Typography.caption)
                    .foregroundStyle(HSColor.textSecondary)

                HSButton("Done", systemImage: "checkmark", action: done)
            }
            .padding(Spacing.md)
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Results")
    }
}
