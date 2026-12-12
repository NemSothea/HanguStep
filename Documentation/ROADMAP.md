# HanguStep Roadmap

One phase at a time. A phase is done only when reviewed and approved.

| # | Phase | Deliverable | Status |
|---|-------|-------------|--------|
| 0 | Product discovery | PRD | Approved |
| 1 | Technical architecture | ADRs, project skeleton that builds | Approved |
| 2 | UI/UX design system | Design tokens, components, screen specs | Approved |
| 3 | Database and domain models | Core Data schema, repositories, tests | Approved |
| 4 | Core learning features | Offline MVP: vocab, grammar, quiz, mistakes | Approved |
| 5 | Progress and spaced repetition | Dashboard, SM-2 review queue | Approved |
| 6 | CloudKit synchronization | Cross-device sync verified on devices | In review (device verification pending) |
| 7 | TOPIK content system | JSON import, validated content library | Approved |
| 8 | AI learning assistant | Mock provider, then real provider | Approved |
| 9 | Quality assurance | QA report, release candidate | Approved (device checks open, see QA_REPORT.md §5) |
| 10 | Security and optimization | Production-readiness report | Approved (device launch check open, see PRODUCTION_READINESS.md §6) |
| 11 | Release and maintenance | Personal release 1.0 (iPhone + Mac, free signing); App Store deferred (ADR-013) | Approved (v1.0.0, 2026-11-14) |

## Release milestones

- **M1 Offline MVP** — Phases 0 to 5. Usable daily on one device.
- **M2 Sync** — Phase 6 plus 7. Multi-device, full TOPIK I/II content.
- **M3 Assistant** — Phase 8.
- **M4 Store** — Phases 9 to 11. TestFlight, then App Store. **Deferred** (ADR-013): needs a paid Apple Developer account. Personal release 1.0 shipped instead.

## After 1.0 (outside the original 12 phases, approved 2026-11-14)

- TOPIK II content batches 1-5 (ADR-010): 1,500 exam-frequency words, grammar to 140 patterns.
- Listening practice with bundled recordings (ADR-011).
- Writing practice with model answers and optional AI feedback (ADR-012).
- Speaking practice with random level 3-4 topics, on-device transcription and optional AI feedback (ADR-014). Plan approved 2026-12-03. Steps 1-3 of 5 (content and offline checks; model v3 and attempt storage; recording, on-device transcription and screens) in review, device checks open; step 4 (paid Claude review) dropped 2026-12-03; step 5 (free Apple on-device provider, rewrite only, see the ADR's second amendment) in review. Unclear-part marking from recogniser confidence (amendment 3) and the practice score (amendment 4) in review.
- TOPIK levels 5 and 6 for grammar, vocabulary and speaking (ADR-015). Plan approved 2026-12-04. Batch 1 of 8 (40 level 5 grammar patterns, 80 questions) approved 2026-12-04. Batch 2 (30 level 6 grammar patterns, 60 questions) approved 2026-12-04. Batch 3 (150 level 5 words) approved 2026-12-04. Batch 4 (150 more level 5 words) approved 2026-12-04. Batch 5 (150 level 6 words) approved 2026-12-04. Batch 6 (150 more level 6 words) approved 2026-12-04. Batch 7 (15 level 5 speaking tasks, level picker) approved 2026-12-04. Batch 8 (15 level 6 speaking tasks, final docs) approved 2026-12-04.
- Practice games: Speed Round and Word Match (ADR-016). Plan approved 2026-12-07 (D1 yes, D2 option A, D3 agreed). Step 1 of 2 (Speed Round) approved 2026-12-07. Step 2 (Word Match) approved 2026-12-07.
- Past-paper listening with the real TOPIK recordings, as a private pack that never enters git or a release (ADR-017). Plan approved 2026-12-12 (D1, D2, D3). Pilot with the 83rd paper approved 2026-12-12; the other eight papers need their official listening answer keys.
