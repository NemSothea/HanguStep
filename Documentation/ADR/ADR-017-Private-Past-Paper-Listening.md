# ADR-017: Private past-paper listening pack

Status: Accepted (2026-12-12). Plan approved by the product owner: D1, D2 and D3 below. Delivered as a pilot with one paper first.

## Context

The 100 listening questions (ADR-011) play recordings rendered with MeloTTS. On the learner's iPhone 13 they sound "terrible", and the learner's view is that any TTS still sounds like a robot. The learner owns the official TOPIK listening recordings for 19 past papers (one MP3 per paper, 23 to 57 minutes, kept outside the repo) and the transcripts of the TOPIK II papers 35, 36, 37, 41, 47, 52, 60, 64 and 83 (git-ignored `ContentSources/topik/`).

Constraints:

- ADR-010: past papers are for personal study. The repository is public, and so are its GitHub Releases. No exam text or audio may enter git or a release.
- Everything works offline, with no paid service (ADR-009, ADR-013).
- Our own 100 listening questions stay as they are.

## Decisions (approved 2026-12-12)

- **D1. Private pack, never in git or a release.** Changes ADR-010 from "past papers: personal study only, not in the app" to "in the app only through a private pack built on the developer's Mac". The pack lives in `PrivatePack/PastPapers/` (git-ignored). A build phase copies it into the app bundle only when the folder exists. CI, `git clone` and GitHub Releases never have it, and the app then hides the feature.
- **D2. Questions 1 to 3 are skipped.** Their options are pictures that are not in the files.
- **D3. Pilot with the 83rd paper** before the other eight.

## Design

1. **Source of truth (private).** `ContentSources/past-papers/<paper>.json`: per question the instruction, prompt, four options, official answer and script, and per clip its start and end time in the paper's MP3. Answers come from the official 정답 및 배점표, not from the transcript (the transcript PDFs carry no answer marks).
2. **Cutting.** `Tools/past-papers/build-pack.py` (public, contains no exam content) cuts each clip with ffmpeg from the learner's MP3 into mono AAC 64 kbps `.m4a` and writes `PrivatePack/PastPapers/<paper>.json` plus `audio/<paper>-<NN>.m4a`. Clip boundaries are found from the long answer pauses in the recording and checked against an on-device Whisper transcript of the paper (developer tool in a scratch venv, not shipped). A paired item (for example 21-22) is one clip, played twice as in the exam.
3. **App.** Not imported into Core Data. Like writing and speaking tasks, the pack is small, read-only and decoded on demand (`BundledPastPapers`, Persistence). A new **Past papers** card on the Quiz screen appears only when the pack has at least one paper. Paper list, then one question at a time: play or replay the clip, choose an option, see right or wrong, the official answer and the script. Paired questions share the clip. Results screen with the score. Answers are not recorded as attempts (no streak, goal, mistakes or SM-2): exam questions have no learning target in the content store, and this keeps Core Data and CloudKit untouched.
4. **Size.** About 20 MB per paper at 64 kbps.

## Acceptance criteria

1. Build without `PrivatePack/`: the app builds, tests pass, no Past papers card.
2. Build with the 83rd pack: the card shows "제83회 TOPIK II 듣기", 47 questions (4 to 50).
3. Each clip is the real exam recording of exactly its question (checked against the transcript), and plays with the ring switch on silent.
4. The official answer is marked correct for every question.
5. Nothing under `PrivatePack/` or `ContentSources/` is tracked by git.

## Affected modules

Domain (`PastPaper` models, repository protocol), Persistence (`BundledPastPapers`), Features (`PastPapers` screens and view model, Quiz screen card), App (composition root), `project.yml` (copy phase), `Tools/past-papers`, `.gitignore`.

## Risks

| Risk | Mitigation |
|------|------------|
| Exam content leaks into the public repo | `PrivatePack/` and `ContentSources/` git-ignored; the build phase copies at build time only; checked before each commit. |
| A clip cut at the wrong place | Boundaries checked against the transcript; the pilot is heard on the device before the other papers. |
| A wrong answer key | Official key per paper; spot checks against the script. |
