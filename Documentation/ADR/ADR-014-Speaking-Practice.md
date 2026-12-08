# ADR-014: Speaking practice with on-device transcription and optional AI feedback

Status: Accepted (2026-12-03). Plan approved by the product owner; no code, schema or content has changed yet. Implementation follows the order in Decision 13, one reviewed step at a time.

Items marked **[verify]** could not be confirmed from the repository or from documentation available while writing this plan. Each must be checked against the official source before the code that depends on it is merged.

## Context

The learner targets TOPIK II level 3-4 (PRD Q1). The app now trains reading, listening (ADR-011) and writing (ADR-012), but nothing asks the learner to produce spoken Korean. There is no microphone, recording or speech-recognition code in the project; `SpeechPronouncer` only plays audio.

TOPIK Speaking (말하기) is a separate computer-based test **[verify all figures in this paragraph against topik.go.kr]**: six questions, 200 points, reported as levels 1 to 6. The question types are answer a question, role-play from a picture, tell a story from pictures, complete a conversation, interpret data, and give an opinion. Raters score three areas: content and task performance, language use, and delivery (pronunciation, intonation, speed).

Constraints that shape the design:

- Offline first, no backend, learner's own key (ADR-008, ADR-009). The built-in provider never invents a score (ADR-012).
- Privacy label is "Data Not Collected" (SECURITY.md §6). Audio must not leave the device.
- Deployment targets stay iOS 17 / macOS 14. Free signing (ADR-013) means iCloud may be off.
- ADR-011 records that the learner's phone is an iPhone 13. That matters for option C below.

## Options considered

### Feedback provider

| | A. Built-in (offline rules) | B. Claude | C. Apple on-device model (Foundation Models) |
|---|---|---|---|
| Cost | Free | Learner pays per request with their own key | Free |
| Privacy | Nothing leaves the device | Transcript and task text go to Anthropic, on tap only | Nothing leaves the device |
| Offline | Yes | No | Yes, once the model is downloaded |
| OS and device | iOS 17 / macOS 14, every device | iOS 17 / macOS 14, every device | iOS 26 / macOS 26 and an Apple Intelligence device **[verify exact versions]**. An iPhone 13 is not eligible **[verify]** |
| Korean quality | Exact for what it checks; cannot judge meaning | Proven on writing review (ADR-012) | Unproven. Korean is an Apple Intelligence language **[verify for this framework]**; Khmer is not **[verify]** |
| Level estimate | Never | Yes, labelled "Estimated" | Not until it passes the evaluation in Decision 9 |

Chosen: all three, behind `AssistantProvider`. A is always there, B and C are optional.

### Other choices

- **Transcription**: `SFSpeechRecognizer` on-device (chosen, works from iOS 17) vs the newer `SpeechAnalyzer` API (iOS 26 only **[verify]**; can be added behind the same protocol later) vs a cloud speech service (rejected: sends audio off the device).
- **Live transcription vs transcribe the file after recording**: after recording (chosen). One code path, no partial-result UI, and the recogniser sees the whole answer.
- **Pronunciation scoring**: rejected. It needs a speech-assessment service that receives the audio. Recogniser confidence is not a pronunciation score and will not be shown as one.
- **Picture tasks** (role-play and story from pictures): left out of the first version. They need original artwork.

## Decision

1. **Tasks are read-only content** in `Content/speaking/*.json`, decoded on demand by a new `BundledSpeakingTasks` and validated by `content-lint`, exactly like writing tasks. Not imported into Core Data, never synced. First batch: 30 original tasks, 15 at level 3 and 15 at level 4. Three task types, modelled on the exam's non-picture questions:

   | `type` | Modelled on | Prep / answer time **[verify]** | Levels |
   |---|---|---|---|
   | `answerQuestion` | Answer a question | 20 s / 30 s | 3 |
   | `completeConversation` | Complete a conversation | 40 s / 60 s | 3, 4 |
   | `giveOpinion` | Give an opinion | 70 s / 80 s | 4 |

   Each task carries the Korean prompt, an English and Khmer translation, optional conversation `material`, the two times, 2-3 hint words, one target grammar pattern, a model answer and tips. Format and six samples are in Appendix A.

2. **Random topic.** New use case `PickSpeakingTask(level:type:)`: filter by level and optional type, drop the task ids of the learner's five most recent attempts plus any skipped in the current session, pick at random. If the filter leaves nothing, the exclusion is ignored. The random generator is injected so tests are deterministic.

3. **Flow.** Topic card (prompt, translation toggle, hints, target grammar) → prep timer → record timer → transcript → offline checks → optional "Get feedback" → retry or next topic. The learner may skip prep and may stop early. The model answer is hidden until after the first recording.

4. **Capture.** Two protocols in Domain, implemented in Features/Services, so view models and tests never touch AVFoundation or Speech:
   - `SpeechRecorder`: `AVAudioRecorder`, mono AAC, about 32 kbps, hard stop at the task's answer time. On iOS the audio session is `.playAndRecord` only while recording and is released afterwards.
   - `SpeechTranscriber`: `SFSpeechRecognizer(locale: ko-KR)` with `SFSpeechURLRecognitionRequest` and `requiresOnDeviceRecognition = true`.
   - Permissions are asked on the first tap of Record, not at launch. Denied microphone: the screen explains and links to Settings; nothing else in the app changes. Denied speech recognition, or `supportsOnDeviceRecognition == false` for Korean: the learner can still record, play back and compare with the model answer, and the screen says feedback is unavailable and why. **There is no fallback to server recognition.**
   - Interruptions (phone call, app to background) stop the recording and keep what was captured.

5. **Transcript.** Shown as recognised. The learner may correct misheard words before asking for feedback; the attempt stores a `transcriptEdited` flag and the feedback screen shows "edited". Reason: otherwise the reviewer "corrects" recogniser mistakes as if they were grammar mistakes.

6. **Provider API.** `AssistantProvider` gains `reviewSpeaking(SpeakingReviewRequest) -> SpeakingFeedback` with a default that throws `unavailable`, the same pattern as `reviewWriting`. `ReviewSpeaking` (use case) resolves the provider per call through `AssistantProviderSource` and saves the feedback on the attempt. `SpeakingFeedback` (Codable, stored as JSON):
   - `providerName`, `language`
   - `checks`: name, passed, comment (offline rule results; always present)
   - `criteria`: name, rating (`below`, `meets`, `exceeds` the target level), comment
   - `verdict`: `belowTarget`, `atTarget`, `aboveTarget`, or nil when the provider may not estimate a level
   - `corrections`: original, suggestion, reason (at most 8)
   - `improvedAnswer`: the learner's own answer rewritten at the target level
   - `summary`

   No points are produced. The exam's point scale depends on delivery, which the app cannot hear.

7. **Layer a: built-in offline checks** (`MockAssistantProvider.reviewSpeaking`, Domain, pure functions). Always run automatically after transcription, whatever provider is selected:
   - Time used: spoke for at least half of the answer time.
   - Pace: Hangul syllables (U+AC00 to U+D7A3) per minute, shown as information, not pass or fail.
   - Hint words: how many of the task's hints appear.
   - Target grammar: found or not found.
   - Matching rule for hints and grammar: remove whitespace, compare in Unicode NFD so a stem still matches when the next ending merges into its syllable (쉬 matches 쉽니다). Each hint and pattern lists its `match` fragments, including irregular forms.
   - `verdict` is nil, `criteria` is empty. Summary points to the model answer.

8. **Layer b: Claude** (`ClaudeAssistantProvider.reviewSpeaking`, Assistant target). Only on an explicit "Get feedback" tap with the learner's key. Sends the task, target level, level descriptor, transcript, speaking time and the `transcriptEdited` flag. Never audio. Structured output (`json_schema`), medium effort, comments in the learner's gloss language. The system prompt says the text is a speech-recognition transcript, that likely recognition errors must not be counted as learner errors, and that pronunciation and intonation cannot be judged. Ratings are decoded into the enum, corrections cut to 8. The result is labelled "Estimated", with a fixed line: "Pronunciation is not graded."

9. **Layer c: Apple on-device model.** New `AssistantProviderKind.appleOnDevice` ("Apple Intelligence (on-device)") and a new SwiftPM target `OnDeviceAssistant` (depends on Domain; Features never imports it, the composition root passes a factory, as for Claude).
   - Compiled under `#if canImport(FoundationModels)` and `@available(iOS 26, macOS 26, *)` **[verify]**. No deployment-target change.
   - Runtime gate: the model's availability value (available, device not eligible, Apple Intelligence turned off, model not ready) **[verify API names]** is mapped to a Domain enum `OnDeviceModelStatus` behind a small protocol so it can be tested without the framework.
   - Settings reuses the existing provider picker. `AssistantModel` exposes `availableProviders` instead of the view iterating `allCases`: on an OS without the framework the option is not listed; on a supported OS where the model is unavailable it is listed, disabled, with the reason. If the saved choice becomes unavailable, requests fall back to the built-in provider. The offline checks never depend on it.
   - Same request, same `SpeakingFeedback` shape, produced with guided generation **[verify]**. Transcript plus task must fit the model's context window (about 4,096 tokens **[verify]**); the provider throws `unavailable` rather than truncating silently.
   - Language: Korean in, corrections in Korean. Comments in English. If the gloss language is Khmer and Khmer output is not supported **[verify]**, comments stay English and the screen says so.
   - For `explain`, `generate` and `reviewWriting` this provider delegates to the built-in provider in the first version. It is a speaking reviewer only.
   - **Quality gate.** Its `verdict` is always nil (corrections and improved answer only) until this evaluation passes and is recorded as an amendment to this ADR: six fixed transcripts (for each level one weak, one on-target, one strong answer) are reviewed by Claude and by the Apple model. Pass means the Apple verdict matches Claude's on at least 5 of 6, and none of its corrections changes correct Korean into incorrect Korean, checked by hand.

10. **Level descriptors** (working definitions used in prompts and on the topic card; wording to be aligned with the published TOPIK Speaking level descriptions **[verify]**):

    | | Level 3 | Level 4 |
    |---|---|---|
    | Topics | Familiar and personal: routines, experiences, plans | Social and somewhat abstract: work, technology, education, lifestyle choices |
    | Content | Answers every part of the question with one or two details | Takes a position and supports it with two reasons or an example |
    | Organisation | Connected sentences in a sensible order (-고, -아서/어서, -는데, 그래서) | Clear opening, body and closing; contrast and addition (-는 반면에, -(으)ㄹ 뿐만 아니라, 따라서) |
    | Language | Intermediate grammar mostly accurate; errors do not block meaning | Wider vocabulary including some abstract nouns; consistent polite formal register (-습니다); errors are occasional |
    | Length | About 30-60 s, 4-6 sentences | About 60-80 s, 6-9 sentences |

    The criteria reviewed are content and task, organisation, and language use. The exam's third area, delivery, is not reviewed, and the UI says so.

11. **Persistence.** A new `CDSpeakingAttempt` in the Learner configuration: `id`, `taskID`, `transcript`, `transcriptEdited`, `speakingSeconds`, `createdAt`, `feedbackJSON`. All optional or defaulted, no relationships, no unique constraints, so it is CloudKit-compatible. This needs model version **v3**: additive, lightweight migration, new fixture `Learner-v3.sqlite`, and `MigrationTests` opens the v1 and v2 fixtures with v3. Justification: attempts are learner history and must sync and survive reinstall like writing attempts; `UserDefaults` is wrong for both. The CloudKit schema gains one record type, to be deployed before any production use (CLOUDKIT_SYNC.md).

    **Audio files are not learner data.** One file per task, the latest recording only, in `Application Support/Speaking/<task id>.m4a`, replaced on retry. Not in Core Data, not in CloudKit, excluded from backup. About 0.3 MB for an 80-second answer, so 30 tasks stay under 10 MB. Settings gets "Delete speaking recordings". Attempts stay readable without the file.

12. **Entry point.** Quiz tab, "Speaking practice", below "Writing practice".

13. **Implementation order** (each step builds, is tested and is reviewed before the next):
    1. Domain models, task format, `BundledSpeakingTasks`, `content-lint` rules, `PickSpeakingTask`, offline checks, 30 tasks.
    2. Model v3, repository, migration test and fixture.
    3. Recorder, transcriber, permissions, the practice screens with the built-in provider.
    4. Claude review.
    5. Apple on-device provider, Settings gating, then the evaluation.

## Affected modules

| Module | Change |
|---|---|
| Domain | `Speaking/` models, repositories, use cases (`PickSpeakingTask`, `SaveSpeakingAttempt`, `ReviewSpeaking`), `SpeechRecorder` and `SpeechTranscriber` protocols, `AssistantProvider.reviewSpeaking`, `AssistantProviderKind.appleOnDevice`, `MockSpeakingReview` |
| Persistence | `BundledSpeakingTasks`, `Content/speaking/tasks.json`, model v3, `CDSpeakingAttempt`, Core Data and in-memory repositories |
| Assistant | `ClaudeAssistantProvider.reviewSpeaking`, prompt and schema |
| OnDeviceAssistant (new target) | Foundation Models provider and availability check |
| Features | `Speaking/` views and view models, `Services/` recorder and transcriber, `AssistantModel.availableProviders`, Settings picker and delete-recordings row, Quiz entry point, `AppDependencies` |
| ContentLint | Speaking task validation |
| App | `Info.plist`: `NSMicrophoneUsageDescription`, `NSSpeechRecognitionUsageDescription`. macOS entitlements: `com.apple.security.device.audio-input`. `AppContainer` wiring |
| Docs | PRD (out-of-scope list, Q4), DATABASE_SCHEMA, CONTENT_FORMAT, SECURITY §3 and §6, TESTING_STRATEGY, CLOUDKIT_SYNC |

No third-party dependency.

## Risks

| Risk | Mitigation |
|---|---|
| Recognition errors on learner speech turn into false "mistakes" | Editable transcript with an "edited" mark; prompt tells the reviewer to ignore likely recognition errors; feedback is labelled as based on the recognised text |
| On-device Korean recognition missing on a device or on macOS **[verify on the learner's iPhone 13 and Mac]** | Runtime check; record, playback and model answer still work; no server fallback |
| Learner reads feedback as a pronunciation grade | Fixed "Pronunciation is not graded" line; no points; no confidence shown as a score |
| Apple model unavailable on the learner's devices, weak at Korean, or no Khmer | Optional, hidden or disabled with a reason; no verdict until the evaluation passes; English comments as fallback |
| macOS sandbox blocks the microphone | Audio-input entitlement plus usage string; manual check on the Mac build is an acceptance criterion |
| CloudKit record size | Only text is synced (a transcript is under 2 KB); audio never enters the store |
| Audio session conflicts with listening playback | Session category set only while recording and restored after; covered by a manual test |
| Privacy label drift | Audio stays local; the transcript is sent only on tap with the learner's key, the same basis as writing. SECURITY.md §3 gets one new row; the label stays "Data Not Collected" |
| Free signing | Microphone and speech recognition need no paid capability **[verify on a free-signed device build]** |
| CI builds with an Xcode that lacks the iOS 26 SDK | `canImport` guard; the target compiles to nothing there |

## Acceptance criteria

1. With the network off, a learner can pick level 3 or 4, get a random topic, prepare, record, see a transcript and see the offline checks.
2. Twenty consecutive picks from a pool of more than five tasks never repeat any of the previous five; a pool of five or fewer still returns a task.
3. Level 3 selected never yields a level 4 task, and the reverse.
4. Recording stops by itself at the task's answer time.
5. Denying the microphone or speech recognition shows an explanation and a Settings link, with no crash and no effect on other features.
6. Where on-device Korean recognition is unavailable, no recognition request is made at all, and the screen says why feedback is unavailable.
7. The built-in provider returns no verdict and no criteria ratings.
8. No request to Anthropic is made without a "Get feedback" tap, and its body contains the transcript and task but no audio and no learner identifier.
9. Claude feedback shows ratings for three criteria, a verdict against the chosen level, at most 8 corrections, an improved answer, the "Estimated" label and the pronunciation line.
10. On iOS 17-18 and macOS 14-15 the Apple option does not appear. On a supported OS with the model unavailable it appears disabled with the reason. Selecting it never blocks the offline checks.
11. The Apple provider returns `verdict == nil` until the evaluation amendment is recorded.
12. An attempt survives relaunch; the v1 and v2 learner fixtures migrate to v3 with data intact; no audio is stored in Core Data.
13. "Delete speaking recordings" removes the files and leaves attempts readable.
14. `content-lint` fails on a speaking task with a missing translation, a missing time, no hints, or a `match` fragment that does not occur in its own model answer.
15. `swift test`, the iOS and macOS builds and the UI tests pass; the feature is checked by hand on one iPhone and one Mac.

## Test plan

- **Domain (unit)**: syllable count and pace; NFD matching including merged endings and irregular forms listed in `match`; time-used check; `PickSpeakingTask` level and type filter, recent-exclusion and exhausted pool with a seeded generator; `SaveSpeakingAttempt` rejects an empty transcript; `ReviewSpeaking` stores feedback and surfaces `disabled` and `notConfigured`.
- **Persistence**: `BundledSpeakingTasks` loads and validates the shipped file and rejects each broken shape; repository round trip; migration v1→v3 and v2→v3; new fixture.
- **Assistant**: request body contains transcript, level and the transcript-edited flag and never a key or audio; schema shape; decoding and clamping (corrections cut to 8, unknown rating rejected), using the existing `HTTPTransport` seam.
- **OnDeviceAssistant**: availability mapping for every status through the protocol seam; verdict forced to nil; over-long input throws. The model itself is exercised only by the manual evaluation.
- **Features**: view-model state machine (idle, preparing, recording, transcribing, checked, reviewing, failed) with fake recorder, transcriber and provider; permission-denied paths; `availableProviders` for each OS and status combination.
- **UI test**: the full flow with a fake recorder and transcriber injected under `--ui-testing` and the built-in provider.
- **Manual, on devices**: real microphone and recognition on iPhone and Mac, interruption by a call, silent switch, playback after listening practice, free-signed build.

## Consequences

- Speaking feedback is feedback on words, structure and grammar. Delivery, one of the exam's three scoring areas, is outside what the app can judge; learners still need a person or the official test for that.
- A third provider kind exists, and the Settings picker becomes availability-aware. ADR-008's claim that a new provider needs no use-case or view change holds except for that picker.
- Model v3 and one new CloudKit record type.
- Two new permission prompts and one new macOS entitlement. Privacy label unchanged.
- The learner's iPhone 13 will probably not offer the Apple option **[verify]**; it would be usable on a supported Mac only.
- With iCloud off, attempts stay on the device (as with writing).

## Product owner decisions (2026-12-03)

All proposals in this ADR were accepted as written:

1. "Level 3 / level 4" means the TOPIK Speaking level.
2. First batch is 30 tasks, 15 per level. Picture tasks wait for artwork.
3. The transcript is editable before review and the attempt is marked "edited".
4. The Apple provider is speaking-only at first; explanations, question generation and writing review delegate to the built-in provider.
5. The latest recording per task is kept on the device, with a delete option in Settings.

Still open: which device the Apple on-device option is verified on. It needs an Apple Intelligence device on iOS 26 or macOS 26 **[verify]**, and this only has to be answered before step 5.

## Amendment (2026-12-03): no paid review

The product owner will not pay per-request API fees for this feature. Layer b (Decision 8, Claude review of the transcript) is **not built**. Step 4 of Decision 13 is dropped; acceptance criteria 8 and 9 no longer apply.

- Speaking practice ships with the free, offline layer a: recording, on-device transcript, rule checks, model answer and history.
- `AssistantProvider.reviewSpeaking` stays in the protocol with its default "cannot review speaking", and the "Get feedback" button is hidden while no provider supports it. `ClaudeAssistantProvider` is unchanged.
- The only remaining route to a level verdict and corrections is the free Apple on-device model (Decision 9). Its quality gate compared it with Claude; with Claude out, the six transcripts are judged by hand against the level descriptors in Decision 10 instead.
- Nothing about speaking is sent to any network destination, so SECURITY.md §3 gets no new row.

## Amendment 2 (2026-12-03): on-device feedback is a rewrite only

Step 5 was built after measuring Apple's on-device model (FoundationModels) on an Apple M4 Mac, macOS 27.2.

What was measured:

- The model was available. It supports Korean. It does not support Khmer. Its context is 8192 tokens. One request took about 3 seconds.
- Asked to rewrite a transcript (Korean instructions, temperature 0), it never damaged correct Korean in 10 cases, but it missed about half of the mistakes.
- Its own list of corrections was unreliable: some entries changed nothing and some were invented.
- Its reasons for a correction were wrong in 2 of 2 cases.
- Its level estimate was right in 7 of 10 cases and leaned towards "at level". It could not tell level 3 from level 4.

Decision:

- The on-device provider only asks the model for a corrected version of the answer. The app compares that version with the transcript sentence by sentence and shows the sentences that changed. It shows no reasons, no ratings and no level verdict.
- A reply that is empty, has no Korean, or is much shorter or longer than the transcript (outside 0.6 to 1.5 times its syllables) is refused.
- When the sentence counts differ, the app shows the whole rewrite and no sentence pairs.
- The summary text comes from the app, in English or Khmer, and always says the model can miss mistakes or be wrong.
- The offline checks (time, pace, hint words, target grammar) are still shown with the result.
- The option appears in Settings only where the OS has the framework (iOS 26, macOS 26 or later). Deployment targets stay iOS 17 and macOS 14. If the model is turned off, not downloaded, or the device is not eligible, Settings says why and the built-in provider is used.
- The code is a new package target `OnDeviceAssistant` that depends on Domain only. No dependency was added. Nothing leaves the device and there is no fee.

Effect on the acceptance criteria: the criteria that asked for a level verdict and per-criterion ratings from an AI reviewer do not apply. The learner judges their level against the model answer and the offline checks.

Not verified: an iPhone or iPad with Apple Intelligence, and the quality on real recognised speech (the measurements used typed text).

## Amendment 3 (2026-12-03): unclear parts from the recogniser's confidence

The product owner asked how the app can tell whether speech was clear. The recogniser reports a confidence for each recognised part, so this was measured on an iPhone 13 (iOS 27.2, on-device ko-KR) with one real recording and six synthetic ones (system Korean voices at normal and fast speed, an English voice reading romanised Korean, and clear speech with added noise).

What was measured:

- Correctly recognised words scored 0.43 to 0.86.
- Badly misheard parts scored 0.01 to 0.25. One correct word ("저는") scored 0.22.
- Two misheard parts scored 0.43 and 0.50, so a high value does not prove a word was clear.
- A part is not always one word: a doubtful stretch comes back as one phrase of several words.
- Korean on-device recognition is not installed on the development Mac, so none of this could be measured there.

Decision:

- A part with a confidence above 0 and below 0.3 is "unclear". A confidence of 0 means "not reported" and marks nothing.
- Unclear parts are underlined and tinted in the transcript, and listed in an offline check named "Unclear parts". The check is information only: it never passes or fails and does not change the pass count. Its text says the check can also miss unclear words.
- The parts are stored inside the attempt's existing feedback JSON (`unclearPhrases`; nil means clarity was not measured, empty means nothing was unclear), so the Core Data model does not change. They are kept when the learner corrects the transcript (parts no longer in the text are dropped) and when another provider writes the feedback.
- It is not a pronunciation score. It says only where the recogniser itself was unsure, which is where the learner should listen again.

Not verified: the threshold on a real learner's voice beyond one recording, and on iPad or Mac.

## Amendment 4 (2026-12-03): practice score

The product owner asked for a score. No free source can judge correctness or level (amendments 1 and 2), so the score counts only what the app measures offline.

- Four parts of 25 points: time (full marks from half of the answer time, proportional below), hint words (share used), target grammar (heard or not), clarity (share of syllables not in an unclear part).
- The total is out of 100 over the parts that were measured. When the recogniser reported no confidence, clarity shows "not measured" and the total is scaled from the other three. For this, `unclearPhrases` now distinguishes nil (not measured) from empty (nothing unclear).
- It is labelled "Practice score" and the screen always says it is not a TOPIK score and cannot tell whether the Korean is correct.
- It is computed from the saved attempt and its topic (`SpeakingPracticeScore`, Domain) and never stored, so the weights can change without a migration. It is shown on the attempt, in the topic's answer list and in the speaking history.
- The equal weights are a first guess, not measured.

## Amendment 5 (2026-12-04): levels 5 and 6

ADR-015 adds speaking topics at levels 5 and 6. Approved by the product owner with that ADR's plan.

- **Picker.** The speaking screen offers every level that has at least one topic, lowest first, instead of a fixed level 3 and level 4. A saved level with no topics falls back to the lowest level offered. Picking stays strictly within the chosen level.
- **Task types.** Levels 5 and 6 use `completeConversation` and `giveOpinion` only. Short personal questions (`answerQuestion`) stay at level 3.
- **What the levels mean here.** Level 5: a social or workplace issue; weigh both sides, take a position and support it, with a level 5 connective or expression as the target grammar. Model answers run about 155 to 175 syllables for an opinion and 135 to 160 for a conversation reply. Level 6: an abstract or public-policy issue; concede the other side, give grounds, answer an objection and conclude, with a level 6 pattern as the target. Model answers run about 200 to 225 syllables for an opinion and 150 to 195 for a conversation reply. These are our descriptors, not the TOPIK office's (ADR-015 Decision 4).
- **Timing** stays as at level 4: 40 seconds to prepare and 60 to answer for a conversation, 70 and 80 for an opinion.
- **Organisations** named in a topic are fictional (for example 한빛시, 푸른숲 봉사회, 새솔출판사).
- **Matching.** Grammar match fragments are whole syllables (`할바에`, `른나머지`), because the offline check compares decomposed text and a fragment that starts with a bare consonant letter never matches a syllable-final consonant.
- The offline checks and practice score are unchanged; they do not judge level.

## Appendix A: task format and samples

`speaking/*.json` holds `{"tasks": [...]}`. Ids are `s.<level>.NNN` and are never reused. `match` fragments are compared without whitespace, in NFD. Rules for `content-lint`: non-empty `prompt`, `translation.en`, `translation.km`, `modelAnswer`, `tips.en`; `prepSeconds` and `answerSeconds` above zero; 2 or 3 hints; every hint and the grammar pattern has at least one `match` fragment that occurs in the task's own `modelAnswer`; `grammar.id`, when present, exists in the library; `completeConversation` needs `material`. Khmer text ships as `review: pending` until a native reviewer confirms it (CONTENT_FORMAT §7).

```json
{ "tasks": [
  { "id": "s.3.001", "type": "answerQuestion", "level": 3,
    "prompt": "주말에 보통 무엇을 합니까? 그 활동을 왜 좋아하는지도 이야기해 보세요.",
    "translation": { "en": "What do you usually do at the weekend? Also say why you like doing it.",
                     "km": "តើអ្នកធ្វើអ្វីជាធម្មតានៅចុងសប្តាហ៍? សូមនិយាយផងដែរថាហេតុអ្វីបានជាអ្នកចូលចិត្តសកម្មភាពនោះ។" },
    "material": null, "prepSeconds": 20, "answerSeconds": 30,
    "hints": [
      { "ko": "주말", "match": ["주말"], "en": "weekend", "km": "ចុងសប្តាហ៍" },
      { "ko": "쉬다", "match": ["쉬"], "en": "to rest", "km": "សម្រាក" },
      { "ko": "스트레스를 풀다", "match": ["스트레스"], "en": "to relieve stress", "km": "បំបាត់ស្ត្រេស" } ],
    "grammar": { "pattern": "-기 때문에", "match": ["기때문에"] },
    "modelAnswer": "저는 주말에 보통 친구들과 축구를 합니다. 평일에는 회사 일이 많아서 운동할 시간이 없기 때문에 주말에 꼭 운동을 하려고 합니다. 축구를 하면 스트레스가 풀리고 기분도 좋아집니다. 운동이 끝난 후에는 집에서 푹 쉽니다.",
    "tips": { "en": "Answer both parts: what you do, then why. One reason with -기 때문에 is enough.",
              "km": "ឆ្លើយទាំងពីរផ្នែក៖ អ្នកធ្វើអ្វី រួចហេតុអ្វី។ ហេតុផលមួយដោយប្រើ -기 때문에 គឺគ្រប់គ្រាន់។" },
    "review": "pending" },

  { "id": "s.3.002", "type": "completeConversation", "level": 3,
    "prompt": "두 사람이 이야기하고 있습니다. 남자가 되어 여자의 말에 대답하십시오.",
    "translation": { "en": "Two people are talking. Answer the woman as the man. Woman: I heard a friend from your hometown is visiting Korea next month. Where will you take them?",
                     "km": "មនុស្សពីរនាក់កំពុងនិយាយគ្នា។ សូមឆ្លើយតបនឹងស្ត្រីក្នុងនាមជាបុរស។ ស្ត្រី៖ ខ្ញុំឮថាមិត្តភក្តិពីស្រុកកំណើតរបស់អ្នកនឹងមកលេងកូរ៉េខែក្រោយ។ តើអ្នកនឹងនាំគាត់ទៅណា?" },
    "material": "여자: 다음 달에 고향 친구가 한국에 놀러 온다면서요? 어디에 데려갈 거예요?\n남자: (          )",
    "prepSeconds": 40, "answerSeconds": 60,
    "hints": [
      { "ko": "구경하다", "match": ["구경"], "en": "to sightsee", "km": "ដើរទស្សនា" },
      { "ko": "유명하다", "match": ["유명"], "en": "to be famous", "km": "ល្បីល្បាញ" },
      { "ko": "맛집", "match": ["맛집"], "en": "a good restaurant", "km": "ភោជនីយដ្ឋានឆ្ងាញ់" } ],
    "grammar": { "pattern": "-(으)려고 하다", "match": ["려고"] },
    "modelAnswer": "네, 다음 달에 친구가 일주일 동안 옵니다. 먼저 경복궁에 데려가려고 합니다. 친구가 한국 역사에 관심이 많아서 좋아할 것 같습니다. 그리고 저녁에는 유명한 맛집에 가서 불고기를 먹고, 주말에는 같이 부산도 구경할 계획입니다.",
    "tips": { "en": "Give a plan with an order (먼저, 그리고) and one reason for a place you chose.",
              "km": "ប្រាប់ផែនការតាមលំដាប់ (먼저, 그리고) និងហេតុផលមួយសម្រាប់កន្លែងដែលអ្នកជ្រើសរើស។" },
    "review": "pending" },

  { "id": "s.3.003", "type": "answerQuestion", "level": 3,
    "prompt": "기억에 남는 여행에 대해 이야기해 보세요. 어디에 갔고 무엇이 좋았습니까?",
    "translation": { "en": "Talk about a trip you remember well. Where did you go and what was good about it?",
                     "km": "សូមនិយាយអំពីដំណើរកម្សាន្តដែលគួរឱ្យចងចាំ។ តើអ្នកបានទៅណា ហើយអ្វីខ្លះដែលល្អ?" },
    "material": null, "prepSeconds": 20, "answerSeconds": 30,
    "hints": [
      { "ko": "기억에 남다", "match": ["기억에남"], "en": "to be memorable", "km": "គួរឱ្យចងចាំ" },
      { "ko": "경치", "match": ["경치"], "en": "scenery", "km": "ទេសភាព" },
      { "ko": "다시", "match": ["다시"], "en": "again", "km": "ម្តងទៀត" } ],
    "grammar": { "pattern": "-(으)ㄴ 적이 있다", "match": ["적이있"] },
    "modelAnswer": "저는 작년 여름에 가족과 함께 제주도에 간 적이 있습니다. 그 여행이 가장 기억에 남습니다. 바다 경치가 정말 아름다웠고 음식도 맛있었습니다. 특히 한라산에 올라가서 본 풍경을 잊을 수 없습니다. 기회가 있으면 다시 가고 싶습니다.",
    "tips": { "en": "Say when, where and with whom first, then two things you liked.",
              "km": "និយាយជាមុនថា ពេលណា ទីណា និងជាមួយអ្នកណា រួចប្រាប់រឿងពីរដែលអ្នកចូលចិត្ត។" },
    "review": "pending" },

  { "id": "s.4.001", "type": "giveOpinion", "level": 4,
    "prompt": "요즘 온라인 쇼핑을 하는 사람이 많습니다. 온라인 쇼핑의 좋은 점과 문제점은 무엇이라고 생각합니까? 자신의 의견을 말하십시오.",
    "translation": { "en": "Many people shop online these days. What do you think are the good points and the problems of online shopping? Give your opinion.",
                     "km": "សព្វថ្ងៃមានមនុស្សជាច្រើនទិញទំនិញតាមអនឡាញ។ តើអ្នកគិតថាចំណុចល្អ និងបញ្ហានៃការទិញទំនិញតាមអនឡាញមានអ្វីខ្លះ? សូមនិយាយពីគំនិតរបស់អ្នក។" },
    "material": null, "prepSeconds": 70, "answerSeconds": 80,
    "hints": [
      { "ko": "편리하다", "match": ["편리"], "en": "to be convenient", "km": "ងាយស្រួល" },
      { "ko": "비교하다", "match": ["비교"], "en": "to compare", "km": "ប្រៀបធៀប" },
      { "ko": "충동구매", "match": ["충동구매"], "en": "impulse buying", "km": "ការទិញដោយមិនបានគិតទុកជាមុន" } ],
    "grammar": { "pattern": "-(으)ㄴ/는 반면에", "match": ["반면"] },
    "modelAnswer": "저는 온라인 쇼핑에 좋은 점과 문제점이 모두 있다고 생각합니다. 먼저 좋은 점은 편리하다는 것입니다. 가게에 가지 않아도 언제든지 물건을 살 수 있고 여러 가게의 가격을 쉽게 비교할 수 있습니다. 반면에 문제점도 있습니다. 물건을 직접 볼 수 없기 때문에 사진과 다른 물건을 받을 수 있고, 너무 쉽게 살 수 있어서 충동구매를 하게 됩니다. 따라서 필요한 물건인지 한 번 더 생각하고 사는 습관이 필요하다고 생각합니다.",
    "tips": { "en": "Structure: your position, good points, 반면에 problems, then a closing sentence with 따라서.",
              "km": "រចនាសម្ព័ន្ធ៖ ជំហររបស់អ្នក ចំណុចល្អ បញ្ហា (반면에) រួចប្រយោគបញ្ចប់ដោយ 따라서។" },
    "review": "pending" },

  { "id": "s.4.002", "type": "completeConversation", "level": 4,
    "prompt": "두 사람이 이야기하고 있습니다. 남자가 되어 여자의 말에 대답하십시오.",
    "translation": { "en": "Two people are talking. Answer the woman as the man. Woman: I'm wondering whether to move near the office. The rent is high, but my commute would be shorter. What do you think?",
                     "km": "មនុស្សពីរនាក់កំពុងនិយាយគ្នា។ សូមឆ្លើយតបនឹងស្ត្រីក្នុងនាមជាបុរស។ ស្ត្រី៖ ខ្ញុំកំពុងគិតថាគួរផ្លាស់ទៅនៅជិតក្រុមហ៊ុនឬអត់។ ថ្លៃឈ្នួលផ្ទះថ្លៃ ប៉ុន្តែពេលធ្វើដំណើរទៅធ្វើការនឹងខ្លីជាងមុន។ តើអ្នកគិតយ៉ាងណា?" },
    "material": "여자: 저는 회사 근처로 이사할까 고민 중이에요. 월세는 비싸지만 출퇴근 시간이 줄어들 것 같아서요. 어떻게 생각하세요?\n남자: (          )",
    "prepSeconds": 40, "answerSeconds": 60,
    "hints": [
      { "ko": "출퇴근", "match": ["출퇴근"], "en": "commuting", "km": "ការធ្វើដំណើរទៅមកកន្លែងធ្វើការ" },
      { "ko": "월세", "match": ["월세"], "en": "monthly rent", "km": "ថ្លៃឈ្នួលផ្ទះប្រចាំខែ" },
      { "ko": "여유", "match": ["여유"], "en": "spare time, breathing room", "km": "ពេលទំនេរ" } ],
    "grammar": { "pattern": "-(으)ㄹ 뿐만 아니라", "match": ["뿐만아니라"] },
    "modelAnswer": "저는 회사 근처로 이사하는 것이 좋다고 생각합니다. 출퇴근 시간이 줄어들면 아침에 여유가 생길 뿐만 아니라 저녁에 운동이나 공부를 할 시간도 생깁니다. 물론 월세가 비싼 것은 부담이 되지만 교통비가 줄어드니까 실제 차이는 크지 않을 수도 있습니다. 먼저 한 달 생활비를 계산해 보고 결정하는 것이 어떨까요?",
    "tips": { "en": "Give clear advice, support it with two benefits, admit the downside, and end with a suggestion.",
              "km": "ផ្តល់ដំបូន្មានឱ្យច្បាស់ គាំទ្រដោយអត្ថប្រយោជន៍ពីរ ទទួលស្គាល់ចំណុចអវិជ្ជមាន ហើយបញ្ចប់ដោយសំណូមពរមួយ។" },
    "review": "pending" },

  { "id": "s.4.003", "type": "giveOpinion", "level": 4,
    "prompt": "청소년의 스마트폰 사용 시간을 제한해야 한다는 의견이 있습니다. 이 의견에 대해 어떻게 생각합니까? 이유를 들어 말하십시오.",
    "translation": { "en": "Some people say teenagers' smartphone time should be limited. What do you think of this view? Give your reasons.",
                     "km": "មានមតិថាគួរកំណត់ពេលវេលាប្រើស្មាតហ្វូនរបស់យុវវ័យ។ តើអ្នកគិតយ៉ាងណាចំពោះមតិនេះ? សូមនិយាយដោយលើកហេតុផល។" },
    "material": null, "prepSeconds": 70, "answerSeconds": 80,
    "hints": [
      { "ko": "제한하다", "match": ["제한"], "en": "to limit", "km": "កំណត់" },
      { "ko": "집중하다", "match": ["집중"], "en": "to concentrate", "km": "ផ្តោតអារម្មណ៍" },
      { "ko": "스스로", "match": ["스스로"], "en": "by oneself", "km": "ដោយខ្លួនឯង" } ],
    "grammar": { "pattern": "-다고 생각하다", "match": ["다고생각"] },
    "modelAnswer": "저는 청소년의 스마트폰 사용 시간을 어느 정도 제한해야 한다고 생각합니다. 첫째, 스마트폰을 오래 사용하면 공부에 집중하기 어렵고 잠자는 시간도 줄어듭니다. 둘째, 청소년기는 친구들과 직접 만나서 관계를 배우는 중요한 시기입니다. 하지만 무조건 금지하는 것은 좋은 방법이 아닙니다. 부모와 아이가 함께 규칙을 정하고 청소년이 스스로 시간을 조절하는 힘을 기르도록 도와주어야 한다고 생각합니다.",
    "tips": { "en": "State your position in the first sentence, give two reasons with 첫째 and 둘째, then restate your view.",
              "km": "បញ្ជាក់ជំហររបស់អ្នកក្នុងប្រយោគទីមួយ ផ្តល់ហេតុផលពីរដោយប្រើ 첫째 និង 둘째 រួចបញ្ជាក់ទស្សនៈរបស់អ្នកម្តងទៀត។" },
    "review": "pending" }
] }
```
