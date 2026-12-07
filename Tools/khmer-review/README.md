# Khmer review workbook

Developer-only script that exports the level 5 and 6 Khmer drafts to a spreadsheet for a native reviewer. Nothing here ships in the app. Background: `Documentation/ADR/ADR-015-TOPIK-Levels-5-6-Content.md`.

## Run

```sh
# openpyxl (MIT, dev only) writes the .xlsx.
python3 -m venv /tmp/xenv && /tmp/xenv/bin/pip install -r Tools/khmer-review/requirements.txt

/tmp/xenv/bin/python -I Tools/khmer-review/build_review.py \
  Packages/HanguStepKit/Sources/Persistence/Resources/Content "/tmp/HanguStep Khmer review L5-6.xlsx"
```

It prints the row count per tab. Upload the file to Google Drive and open it as a Google Sheet to share it with the reviewer.

## What it contains

One row per Khmer string, with columns ID | Field | Level | Korean | English | Khmer (draft) | Verdict | Corrected Khmer | Note.

| Tab | Source | Fields |
|-----|--------|--------|
| Vocabulary | `vocabulary/level5-*.json`, `level6-*.json` (items with `review: pending`) | `meaning.km`, `examples[i].km` |
| Grammar | `grammar/level5.json`, `level6.json` | `explanation.km`, `formation.km`, `examples[i].km` |
| Questions | `questions/authored-level5.json`, `authored-level6.json` | `explanation.km`; the Korean shows the answer in [brackets] |
| Speaking | `speaking/level5.json`, `level6.json` | `translation.km`, `hints[i].km`, `tips.km` |

Generated meaning questions are not listed: they reuse each word's `meaning.km`, so regenerating them after the vocabulary is corrected carries the fixes over.

The reviewer fills the yellow columns: Verdict (OK or Fix), Corrected Khmer (the full text, for Fix rows) and an optional Note. The ID and Field columns locate each string for applying corrections back to the JSON.
