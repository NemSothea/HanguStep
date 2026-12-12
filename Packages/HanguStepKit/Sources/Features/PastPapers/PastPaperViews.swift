import DesignSystem
import Domain
import SwiftUI

/// Papers in the private pack (ADR-017).
struct PastPaperListView: View {
    let dependencies: AppDependencies
    let papers: [PastPaper]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("Real TOPIK listening recordings from your private pack. Answers are not added to your review.")
                    .font(Typography.caption)
                    .foregroundStyle(HSColor.textSecondary)
                ForEach(papers) { paper in
                    NavigationLink {
                        PastPaperSessionView(paper: paper, pronouncer: dependencies.pronouncer)
                    } label: {
                        HSCard {
                            HStack(spacing: Spacing.sm) {
                                Image(systemName: "waveform").foregroundStyle(HSColor.accent).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    HangulText(paper.title, style: .body)
                                    Text("\(paper.questionCount) questions").font(Typography.caption).foregroundStyle(HSColor.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(HSColor.textSecondary).accessibilityHidden(true)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("pastPaper.\(paper.id)")
                }
            }
            .padding(Spacing.md)
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .background(HSColor.background)
        .navigationTitle("Past papers")
    }
}

struct PastPaperSessionView: View {
    @State private var viewModel: PastPaperSessionViewModel
    @State private var showScript = false

    init(paper: PastPaper, pronouncer: any Pronouncer) {
        _viewModel = State(initialValue: PastPaperSessionViewModel(paper: paper, pronouncer: pronouncer))
    }

    var body: some View {
        VStack(spacing: 0) {
            ProgressView(value: viewModel.progress)
                .tint(HSColor.accent)
                .padding(.horizontal, Spacing.md)
                .accessibilityHidden(true)
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    if viewModel.isFinished {
                        results
                    } else if let item = viewModel.item, let question = viewModel.question {
                        audioCard(item)
                        HangulText("\(question.number). \(question.instruction)", style: .title)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(spacing: Spacing.sm) {
                            ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                                OptionRow(index: index, text: option, state: viewModel.optionState(index)) {
                                    viewModel.choose(index)
                                }
                                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [])
                            }
                        }
                        if viewModel.isAnswered {
                            Label(viewModel.isCorrect ? "Correct" : "Incorrect. The answer is \(CircledNumber.label(for: question.answer)).",
                                  systemImage: viewModel.isCorrect ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .font(Typography.headline)
                                .foregroundStyle(viewModel.isCorrect ? HSColor.success : HSColor.danger)
                        }
                    }
                }
                .padding(Spacing.md)
                .frame(maxWidth: Layout.readableWidth)
                .frame(maxWidth: .infinity)
            }
            if !viewModel.isFinished {
                HSButton(viewModel.isAnswered ? "Next" : "Choose an answer", systemImage: "arrow.right") {
                    showScript = false
                    viewModel.next()
                }
                .disabled(!viewModel.isAnswered)
                .padding(Spacing.md)
                .frame(maxWidth: Layout.readableWidth)
                .frame(maxWidth: .infinity)
                .background(.bar)
                .accessibilityIdentifier("pastPaper.next")
            }
        }
        .background(HSColor.background)
        .navigationTitle(viewModel.isFinished ? "Results" : viewModel.progressText)
        .task { viewModel.start() }
        .onDisappear { viewModel.stop() }
    }

    private func audioCard(_ item: PastPaperItem) -> some View {
        HSCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "headphones").foregroundStyle(HSColor.accent).accessibilityHidden(true)
                    Text(viewModel.isSecondOfPair ? "Same recording as the previous question" : "Exam recording")
                        .font(Typography.headline)
                }
                if item.audio == nil {
                    Text("Recording missing from the pack.").font(Typography.caption).foregroundStyle(HSColor.danger)
                } else {
                    HSButton("Play again", systemImage: "play.fill", variant: .secondary) { viewModel.play() }
                        .accessibilityIdentifier("pastPaper.play")
                }
                if viewModel.isAnswered {
                    Button(showScript ? "Hide script" : "Show script") { showScript.toggle() }
                        .font(Typography.caption)
                    if showScript {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            ForEach(Array(item.script.split(separator: "\n").enumerated()), id: \.offset) { _, line in
                                HangulText(String(line), style: .body)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
        }
    }

    private var results: some View {
        let run = viewModel.run
        return VStack(alignment: .leading, spacing: Spacing.md) {
            HSCard {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HangulText(run.paper.title, style: .body)
                    Text("\(run.correctCount) of \(run.steps.count) correct")
                        .font(Typography.headline)
                    Text("TOPIK II listening gives 2 points per question: \(run.correctCount * 2) of \(run.steps.count * 2) for these questions.")
                        .font(Typography.caption)
                        .foregroundStyle(HSColor.textSecondary)
                }
            }
            if !run.missed.isEmpty {
                SectionHeader("Missed")
                ForEach(run.missed, id: \.number) { question in
                    HSCard {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            HangulText("\(question.number). \(question.instruction)", style: .body)
                            HangulText("\(CircledNumber.label(for: question.answer)) \(question.options[question.answer])", style: .body)
                                .foregroundStyle(HSColor.success)
                        }
                    }
                }
            }
        }
    }
}
