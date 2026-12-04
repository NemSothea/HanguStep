# ADR-015: Content for TOPIK levels 5 and 6

Status: Accepted (2026-12-04). Plan approved by the product owner; delivered in reviewed batches (Decision 6).

## Context

The library stops at level 4 (ADR-010): 1,730 words, 140 grammar patterns, 30 speaking tasks at levels 3-4. The learner no longer wants to study only up to level 4 and asked for levels 5 and 6 in grammar, vocabulary and speaking.

The code is already level-agnostic: `TOPIKLevel` has six cases, the loader accepts levels 1 to 6, and the vocabulary filter, quiz setup and grammar list show whatever levels exist. Only the speaking level picker is fixed to levels 3 and 4. So this is content work plus a small speaking change. No Core Data model change.

Two facts limit how the content can be chosen:

- TOPIK publishes no per-level word or grammar list (ADR-010).
- The past papers and the Wiktionary extract that ADR-010's frequency pipeline reads live in git-ignored `ContentSources/`. On 2026-12-04 that folder was not on the development Mac.

## Decision

1. **Scope.** 70 grammar patterns (40 at level 5, 30 at level 6) with two fill-in questions each; 600 words (300 per level) with generated meaning questions; 30 speaking tasks (15 per level). Listening, reading and writing content for levels 5-6 is out of scope.

2. **Grammar is curated, not frequency-ranked.** Advanced patterns are rare in any one paper, so exam frequency is a weak guide. Patterns are chosen from the forms that upper-level Korean teaching treats as advanced: formal connectives, concessive endings, fixed expressions and emphatic particles. Each is checked against the existing library so that no pattern is taught twice. This amends ADR-010 Decision 1 for grammar at levels 5-6 only.

3. **Vocabulary continues ADR-010's ranking** past the 1,500 words already used, when `ContentSources/` has been restored. Level 5 takes the rest of the 3-exam group and the 2-exam group. Level 6 takes the 1-exam group, weighted towards formal Sino-Korean words, idioms and four-character expressions. If the sources cannot be restored, the product owner decides before the first vocabulary batch whether words are curated instead; that change would be recorded here as an amendment.

4. **Level labels remain a judgement** (ADR-010 Decision 5). "Level 5" means more formal, more abstract and rarer than level 4; "level 6" means more so. They are not official labels.

5. **Ids.** Grammar: level 5 from `grammar.0501`, level 6 from `grammar.0601`. Vocabulary: level 4 already uses `vocab.4001` to `vocab.5021`, so level 5 starts at `vocab.6001` and level 6 at `vocab.8001`. Speaking: `s.5.NNN`, `s.6.NNN`. Fill-in questions continue `q.gf.NNNN` from `q.gf.0601`.

6. **Batches, each reviewed before the next:** grammar level 5; grammar level 6; vocabulary level 5 (two batches of 150); vocabulary level 6 (two batches of 150); speaking level 5 with the picker change; speaking level 6.

7. **Every example, question and task is written by us.** Nothing is copied from exam papers or textbooks. Khmer is drafted by AI and ships `review: pending` (ADR-010 Decision 6). Speaking stays on-device and free (ADR-014 amendments 1 and 2).

## Consequences

- Grammar at levels 5-6 reflects teaching practice rather than a count of what the exam used. The selection is recorded per batch below so it can be revised.
- Abstract terms are where an AI-drafted Khmer gloss is most likely to be wrong. The pending-review count grows by three per pattern (the pattern and its two questions) and by one per word and task.
- The bundle and first import grow: about 1,200 generated questions at the full vocabulary scope. Launch time is checked against `LaunchPerformanceTests` in the first vocabulary batch.

## Batches

- Batch 1 (2026-12-04): 40 level 5 grammar patterns (`grammar.0501` to `grammar.0540`) in `grammar/level5.json`, 80 fill-in questions (`q.gf.0601` to `q.gf.0680`) in `questions/authored-level5.json`. Content version 9.
- Batch 2 (2026-12-04): 30 level 6 grammar patterns (`grammar.0601` to `grammar.0630`) in `grammar/level6.json`, 60 fill-in questions (`q.gf.0681` to `q.gf.0740`) in `questions/authored-level6.json`. Content version 10.
