# ADR-016: Practice games (Word Match and Speed Round)

Status: Accepted (2026-12-07). Plan approved by the product owner with D1 yes, D2 option A, D3 agreed. Delivered in two reviewed steps (see Delivery).

## Context

The learner asked for games in the app. With levels 1 to 6 the library has 2,330 words and their generated meaning questions, plus grammar, listening and authored questions. All study today goes through the quiz flow: one multiple-choice question at a time, with an explanation after each answer.

Limits from earlier decisions:

- Leaderboards and social features are out of scope (PRD §7). Games are single-player.
- Everything works offline, with no paid service (PRD NFR, ADR-009, ADR-013).
- A Core Data model change, or a change to anything synced with CloudKit, needs approval before work starts.

What the code already offers:

- `SubmitAnswer` records an append-only `Attempt` and moves the target's SM-2 schedule. Mistakes, streak, daily goal and the progress dashboard are all derived from attempts.
- Each word `vocab.N` has two generated questions: `q.vm.vocab.N` (word → meaning) and `q.mw.vocab.N` (meaning → word), with four options each (`MeaningQuestionGenerator`).
- `StudySession.mode` is stored as text. The repository reads an unknown value as `.quiz` (`CoreDataLearnerRepositories.swift:270`).
- `ReviewQuality.forAnswer` rates a correct answer within 4 s as "perfect" and a slower one as "hesitant".

## Proposal

Two games, reached from a new **Play** section at the top of the Quiz screen. No new tab, no new content, no new dependency.

### Game 1: Speed Round

Answer as many quiz questions as possible in 60 seconds.

- **Setup:** the same pool (vocabulary, grammar, mixed) and level chips as the quiz. Listening is excluded, because audio and a countdown don't mix.
- **Play:** one question at a time with the four options. After each answer the correct option flashes green, or the selected one red, for 0.4 s, then the next question appears. The per-answer explanation is not shown during play.
- **Score:** 10 points per correct answer. A streak of correct answers raises the multiplier: ×2 from 5 in a row, ×3 from 10 in a row. A wrong answer resets it. Points are shown during play and on the results screen only.
- **End:** when the timer reaches zero the session finishes. The question on screen at that moment is dropped and not recorded. The results screen shows score, answered, correct, best combo, and the missed questions with their explanations, reusing `QuizResultsView`'s missed list.
- **Recording:** a normal session through `StartQuizSession`, `SubmitAnswer` and `FinishQuizSession`. Every answer is a real attempt, so it counts towards streak, daily goal, mistakes and SM-2. The session is created with up to 60 questions, more than anyone can answer in 60 s. History shows answered and correct, which it already does.
- **Personal best:** derived from finished Speed Round sessions (score recomputed from their attempts in order), not stored. This needs Speed Round sessions to be identifiable; see decision D1.

### Game 2: Word Match

Match 5 Korean words with their meanings, as many boards as possible.

- **Setup:** level chips, and the meaning language: Khmer, English, or both (default from the gloss setting).
- **Play:** two columns of 5 tiles, Korean words on the left and shuffled meanings on the right. Tap one of each. A correct pair fades out. A wrong pair shakes and stays. When all 5 are matched, the next board appears. Optional 90-second timer, with an elapsed-time clock when it's off.
- **Word choice:** due words first (from the review queue, limited to the chosen levels), then words the learner has missed, then random words. No two words on a board share a meaning, using the same rule as the generator's distractors.
- **Score:** pairs matched, first-try accuracy, time.
- **Recording:** none (D2 option A). Matching is not a multiple-choice answer, so it does not map one-to-one onto `Attempt`. Word Match does not count towards streak, daily goal or SM-2.

### Shared

- **Accessibility:** the timer can be turned off in both games (Settings, "Timed games", this device only). With it off, Speed Round runs 20 questions without a clock and is stored as an ordinary quiz session (see Implementation notes). Tiles are buttons with VoiceOver labels ("Korean word 계약, not matched"). Reduce Motion replaces the shake and fade with a colour change. Dynamic Type up to accessibility sizes; at those sizes Word Match stacks the columns.
- **Sound and haptics:** a light haptic on correct and wrong answers on iPhone, off when the system setting is off. No audio.
- **Platforms:** iPhone, iPad and Mac. On Mac, keys 1 to 4 answer in Speed Round.
- **Architecture:** game rules (timer, scoring, combo, board building) are pure Domain types with injected `DateProvider` and `Shuffler`, tested without SwiftUI. Two small ViewModels in `Features/Games`. Views hold no rules.

## Decisions (approved 2026-12-07)

**D1. Mark Speed Round sessions.** Add `StudyMode.speedRound`.

- This changes no Core Data schema: the attribute is already a string. But the value syncs, so it's on the stop-and-ask list.
- Effect on an older build (for example the Mac not yet updated): it reads the value as `.quiz`, so the session shows as a normal quiz. Nothing breaks.
- Without it, there's no personal best, and history can't label Speed Round sessions.
- **Approved: add it.**

**D2. What Word Match records.**

| Option | Counts for streak, goal, mistakes, SM-2 | Data honesty | Work |
|---|---|---|---|
| A. Nothing: practice only | No | Clean | Lowest |
| B. One attempt per word on `q.vm.<word>`, correct only if matched first try. For a wrong first try, record the option whose text matches the meaning tapped, if that meaning is one of the question's options; otherwise record no attempt. | Partly | Honest, but misses are under-counted | Medium |
| C. Build each board from one word's `q.vm` options (the word and its three distractors' meanings, 4 tiles), so every tap is a real answer to that question | Yes | Clean | Medium; boards of 4, all distractors related |

**Approved: A for the first version.** It ships quickly with no risk to statistics. Move to C if Word Match gets used and should count as study.

**D3. Points stay in-game.** No points total, levels or badges are stored. Storing them is a model change with its own ADR, if wanted later. **Approved.**

## Acceptance criteria

1. Play section on the Quiz screen opens Speed Round and Word Match on iPhone, iPad and Mac.
2. Speed Round ends at 60 s (tested with an injected clock). The question on screen at timeout is not recorded.
3. Each Speed Round answer creates exactly one attempt and one SM-2 update, the same as a quiz answer (unit test against `SubmitAnswer`).
4. Score, combo and multiplier rules hold for scripted answer sequences (unit tests).
5. Personal best is shown and equals the highest score recomputed from stored sessions (if D1 is approved).
6. Word Match boards have 5 distinct words with distinct meanings, due words first (unit tests with a fake review queue).
7. Word Match records nothing: no session, attempt or schedule change (D2 option A; test).
8. With "Timed games" off, neither game shows a clock. VoiceOver can complete a board and a round. Reduce Motion is respected.
9. Works with no network.
10. Package tests, content lint and the macOS and iOS Simulator CI builds pass. Launch time is unchanged (`LaunchPerformanceTests`).

## Affected modules

- `Domain`: new `UseCases/Games/` (SpeedRound rules, WordMatch board builder and rules); `StudyMode.speedRound` if D1 is approved.
- `Features`: new `Games/` (views and two ViewModels); `Quiz/QuizSetupView` gains the Play section; Settings gains "Timed games".
- `Persistence`: no change. With D2 option C, also none.
- Docs: PRD (feature list), ARCHITECTURE (Games module), DESIGN_SYSTEM (tile component), TESTING_STRATEGY, ROADMAP.

## Risks

| Risk | Mitigation |
|---|---|
| Fast guessing inflates SM-2 "perfect" ratings in Speed Round | Wrong answers still reset the schedule. If needed later, cap Speed Round answers at "hesitant". |
| Timed play excludes some learners | Timer off option; untimed mode covered by acceptance criterion 8. |
| Many 60-question sessions with few answers clutter history | History already shows answered, not total; the label comes from D1. |
| Scope creep: points, badges, more games | D3 keeps points in-game. Further games need their own proposal. |
| Khmer meanings in Word Match are still `review: pending` | Same text the quiz shows today; corrections from the Khmer review flow through. |

## Implementation notes (step 1, 2026-12-07)

Two details changed while building Speed Round. Neither changes the approved decisions.

- **Only timed rounds are stored as `.speedRound`.** The plan told timed and untimed rounds apart by question count (60 against 20). A small pool breaks that: level 1 grammar alone has fewer than 60 questions. So an untimed round is stored as an ordinary `.quiz` session. It shows as "Quiz" in history, may be resumed like a quiz, and never competes for the personal best. An unfinished `.speedRound` session cannot resume, because its clock has run on: `ResumeQuizSession` closes it with the answers it has and offers the next unfinished session instead.
- **"Timed games" is a device setting** (`@AppStorage("games.timed")`, default on), not a field of the synced `LearnerSettings`. Adding a field there would be a Core Data model change. It sits in Settings > Learning.

Rules live in `Domain/UseCases/Games/SpeedRound.swift` (`SpeedRoundRules`, `SpeedRoundScore`, `SpeedRoundClock`, `LoadSpeedRoundBest`). Screens and `SpeedRoundViewModel` live in `Features/Games/`. The Play section is at the top of the Quiz screen.

## Implementation notes (step 2, 2026-12-07)

- **Boards.** `WordMatchDeck` orders the words (due, then missed, then the rest shuffled; each word once) and fills boards greedily. A word whose hangul, English meaning or Khmer meaning (trimmed, case ignored) is already on the board waits for a later board. A last partial board is dropped. A game prepares at most 40 boards (200 words); an untimed game ends after them.
- **First try.** A word counts as matched on the first try unless its Korean tile was in a wrong pair before it was matched.
- **Meaning language** defaults to the learner's gloss language; "Both" shows English above Khmer.
- **No confirmation on End.** Nothing is recorded, so ending loses nothing.
- **The tile is private to `Features/Games`**, not a Design System component: only Word Match uses it. It moves to the Design System if a second screen needs it.
- **Recording: none.** `StartWordMatch` only reads vocabulary, the review queue and attempts. A test checks that schedules and attempts are unchanged after a game is built.

## Delivery

Two steps, each reviewed before the next:

1. Speed Round: domain rules and tests, screens, `StudyMode.speedRound`. Approved 2026-12-07.
2. Word Match: board builder and tests, screens, no recording (D2 option A), docs. Approved 2026-12-07.
