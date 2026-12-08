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

## Dictionary check

`check_dictionary.py` checks every Khmer term in `meaning.km` (all levels) against Khmer dictionaries and writes one CSV row per term. It needs only the Python standard library. The dictionaries are used on this machine only. They are not committed and nothing from them ships in the app.

```sh
d=/tmp/khmer-dicts && mkdir -p "$d"
# Chuon Nath dictionary (Buddhist Institute, 1967), Unicode edition by the Open Institute, LGPL-2.1,
# plus the SBBIC word list: https://github.com/ericvida/khmer-dictionary-spice
for f in kh_dictionary.csv SBBICkm_KH.txt; do
  curl -sSL -o "$d/$f" "https://raw.githubusercontent.com/ericvida/khmer-dictionary-spice/master/$f"
done
# Wiktionary Khmer entries with English glosses (kaikki.org), CC BY-SA
curl -sSL -o "$d/khmer.jsonl" https://kaikki.org/dictionary/Khmer/kaikki.org-dictionary-Khmer.jsonl

python3 -I Tools/khmer-review/check_dictionary.py \
  Packages/HanguStepKit/Sources/Persistence/Resources/Content "$d" "/tmp/HanguStep Khmer check.csv"
```

How to read the CSV:

- **Result `not-found`** is the column to act on. No dictionary has the term, and it can't be built from dictionary words, so check the spelling. Modern terms and loanwords (ស្ដ្រេស, ព្រលានយន្តហោះ) also land here, because the Chuon Nath dictionary dates from 1967.
- **Chuon Nath definition** shows the dictionary's Khmer definition for headwords. Read it to confirm the sense.
- **Word sense `differs`** means none of the word's main Khmer terms has a Wiktionary gloss that shares an English stem with our meaning. Treat it as a weak hint. Wiktionary lists few senses per word, so most flagged words are correct.
