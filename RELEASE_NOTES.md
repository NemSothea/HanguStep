# HanguStep release notes

## 1.3.0 (2026-12-12)

**Past-paper listening** (ADR-017)
- Practise with real TOPIK II listening recordings: choose a paper, hear the exam audio, answer, then see the official answer and script. Results screen with score and missed questions. Answers are not added to review, streak or mistakes.
- The papers come from a private pack built on the developer's Mac from the learner's own copies (`Tools/past-papers`). The pack is never in git or a release: builds without it, including this release's source, hide the feature.
## 1.2.0 (2026-12-12)

**TOPIK levels 5 and 6** (ADR-015)
- 600 new words (300 level 5, 300 level 6) and 70 new grammar patterns (40 level 5, 30 level 6), with English and Khmer meanings, examples and questions.
- 30 new speaking topics (15 level 5, 15 level 6) and a level picker in speaking practice.
- Library now: 2,330 words, 210 grammar patterns, 60 speaking topics, 5,170 questions (content version 16).
- Khmer meanings checked against the Chuon Nath dictionary; seven corrections.

**Practice games** (ADR-016), in a new Play section on the Quiz screen
- Speed Round: as many questions as possible in 60 seconds, with combo multipliers and a personal best. Answers count towards streak, daily goal, mistakes and review.
- Word Match: match 5 Korean words with their meanings per board, in Khmer, English or both, with an optional 90-second timer. Not recorded.

**Tools**
- `Tools/install-iphone.sh` installs on a reachable iPhone, preferring a cable, and picks the right device when only one is reachable.

## 1.1.0 (2026-12-03)

- Speaking practice (ADR-014): 30 level 3-4 topics picked at random, with preparation and answer timers. Recording and Korean speech recognition run on the device; audio is never sent anywhere.
- Offline feedback: time used, pace, hint words, target grammar, the parts the recogniser was unsure about, and a practice score out of 100 (not a TOPIK score).
- Optional suggested corrections with Apple Intelligence on devices that have it (iOS 26 / macOS 26 or later). Free, on-device.
- Learner data moves to model v3. After this update, version 1.0.1 can no longer open the data.

## 1.0.1 (2026-11-15)

- App icon: white 한 over three ascending steps on the teal accent, on iPhone, iPad and Mac (`Tools/app-icon`).

## 1.0.0 (2026-11-14), personal release

Korean study app for TOPIK, offline, English and Khmer. Installed with free signing (ADR-013): iPhone via `Tools/install-iphone.sh` (renew weekly), Mac via `Tools/install-mac.sh`.

**Learn**
- 1,730 words (levels 1-4), including 1,500 TOPIK II words chosen by frequency in past exams, English and Khmer meanings, examples.
- 140 grammar patterns with explanations and examples.

**Practise**
- Quizzes by pool (mixed, vocabulary, grammar, listening, mistakes) and level; 3,830 questions.
- Listening: 100 TOPIK II-style questions with bundled recordings; script shown after answering.
- Writing: 30 tasks for questions 51-54 with TOPIK-style character count, drafts, model answers, offline checks and optional Claude feedback (own API key).

**Remember**
- SM-2 spaced repetition, daily review queue, mistakes list, bookmarks and notes.
- Progress dashboard, streak and daily goal.

**Known limits**
- No iCloud sync in free builds; each device keeps its own progress.
- Khmer translations are AI-drafted and not yet reviewed.
- Recordings are synthetic (MeloTTS); practise with official past-paper audio too.
