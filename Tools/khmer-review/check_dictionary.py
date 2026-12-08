"""Check the Khmer word meanings against Khmer dictionaries.

Developer-only. Nothing here ships in the app and the dictionaries are not committed:
download them first (see README.md). It reads every vocabulary file and writes one CSV
row per Khmer term in `meaning.km` (terms are split on , ; / and parentheses; a term
with spaces is checked word by word and gets its weakest word's result).

    python3 -I Tools/khmer-review/check_dictionary.py <content-dir> <dict-dir> <out.csv>

<dict-dir> must hold kh_dictionary.csv (Chuon Nath), SBBICkm_KH.txt (SBBIC word list)
and khmer.jsonl (kaikki.org Wiktionary Khmer extract).

Result per term:
  chuon-nath    headword in the Chuon Nath dictionary (its definition is shown)
  word-list     not a Chuon Nath headword, but in the SBBIC word list or Wiktionary
  compound      built only from dictionary words (pieces shown); usual for phrases
  not-found     no dictionary has it, nor can it be built from dictionary words:
                check the spelling first (loanwords such as ស្ដ្រេស also land here)
Spelling with subscript ta (្ត) is matched to the dictionary's subscript da (្ដ).

Role: "context" for text in parentheses, such as (សាលា) in គ្រូបង្រៀន (សាលា); its
spelling is checked but not its sense.

Term sense (Wiktionary, where it has the term): "match" if one of its English glosses
shares a stem with our English meaning, "differs" if none does. Word sense: "match" if
any main term of the word matches, "differs" if none does. "differs" is a prompt to
look, not proof of an error: Wiktionary lists few senses per word.
"""
import csv
import glob
import json
import os
import re
import sys

ZWSP = "​"
STOP = set("a an the to of be in on at by for or and with as from one's oneself someone something sth sb up out off into".split())


def norm(text):
    return text.replace(ZWSP, "").replace("្ត", "្ដ").strip()


def load_chuon_nath(path):
    csv.field_size_limit(sys.maxsize)
    words = {}
    with open(path, encoding="utf-8") as f:
        for row in csv.DictReader(f):
            definition = re.sub(r'<"\d+">|/a', "", row["definition"]).replace("\\n", " ")
            definition = re.sub(r"\s+", " ", definition.replace(ZWSP, "")).strip()
            words.setdefault(norm(row["word"]), definition)
    return words


def load_word_list(path):
    with open(path, encoding="utf-8") as f:
        return {norm(line.split("/")[0]) for line in f if line.strip()}


def load_wiktionary(path):
    glosses = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            entry = json.loads(line)
            for sense in entry.get("senses", []):
                glosses.setdefault(norm(entry["word"]), []).extend(sense.get("glosses", []))
    return glosses


def english_words(text):
    return {w for w in re.findall(r"[a-z]+", text.lower()) if w not in STOP and len(w) > 2}


def related(ours, theirs):
    """True if an English word in our meaning and one in Wiktionary's share a stem:
    equal, or the same first five letters (recommend / recommendation)."""
    return any(a == b or (len(a) >= 5 and len(b) >= 5 and a[:5] == b[:5]) for a in ours for b in theirs)


def segment(term, lexicon, headwords, longest):
    """Dictionary pieces of two or more characters that spell the term, or None.

    Fewest pieces wins; on a tie, the split with more Chuon Nath headwords, then the one
    with longer pieces first (ការ + បើក rather than កា + របើក).
    """
    def cost(pieces):
        return (len(pieces), sum(p not in headwords for p in pieces), [-len(p) for p in pieces])

    best = [None] * (len(term) + 1)
    best[0] = []
    for end in range(2, len(term) + 1):
        for start in range(max(0, end - longest), end - 1):
            piece = term[start:end]
            if best[start] is not None and piece in lexicon:
                candidate = best[start] + [piece]
                if best[end] is None or cost(candidate) < cost(best[end]):
                    best[end] = candidate
    return best[len(term)]


RANK = {"chuon-nath": 0, "word-list": 1, "compound": 2, "not-found": 3}


def check(term, chuon, others, lexicon, longest):
    """(result, detail) for one term; a term with spaces takes its weakest word's result."""
    # "ឬ" (or) is written against the next word, "ៗ" repeats the word, "..." marks a gap.
    chunks = [c for c in re.split(r"\s+|\.\.\.|…", term) if c]
    chunks = [c[1:] if c.startswith("\u17ac") and len(c) > 1 else c for c in chunks]
    chunks = [c.rstrip("\u17d7").strip() for c in chunks]
    chunks = [c for c in chunks if c]
    if len(chunks) == 1:
        term = chunks[0]
    if len(chunks) > 1:
        results = [check(c, chuon, others, lexicon, longest) for c in chunks]
        worst = max(results, key=lambda r: RANK[r[0]])[0]
        detail = " | ".join(f"{c}: {r}" for c, (r, _) in zip(chunks, results))
        return worst, detail
    if term in chuon:
        return "chuon-nath", chuon[term][:160]
    if term in others:
        return "word-list", ""
    pieces = segment(term, lexicon, chuon, longest)
    return ("compound", " + ".join(pieces)) if pieces else ("not-found", "")


REFERENCE = re.compile(r"^(?:abstract noun of|alternative (?:form|spelling) of|[a-z ]*form of) (\S+)")


def senses(term, wiktionary):
    """Wiktionary glosses, following "abstract noun of X" and "alternative form of X" once."""
    glosses = []
    for gloss in wiktionary.get(term, []):
        match = REFERENCE.match(gloss)
        glosses.extend(wiktionary.get(norm(match.group(1)), [gloss]) if match else [gloss])
    if not glosses and term.startswith("\u1780\u17b6\u179a"):  # ការ + verb makes a noun
        glosses = wiktionary.get(term[3:], [])
    return glosses


def terms(meaning):
    """(term, is_context) pairs as written; text in parentheses is context, not the meaning."""
    for index, piece in enumerate(re.split(r"[()]", meaning)):
        for part in re.split(r"[,;/]", piece):
            part = re.sub(r"[A-Za-z.]+", " ", part).replace(ZWSP, "").strip()
            if part:
                yield part, index % 2 == 1


def short_definition(definition, limit=70):
    """The first sense of a Chuon Nath definition, without the leading part-of-speech and
    etymology marks: "សំ.; បា. (ន.) (ប្រភវ; បភវ) ដែនកើត, ..." gives "ដែនកើត, ..."."""
    text = re.sub(r"^(?:\s*(?:\([^)]*\)|[^\s()]{1,4}\.;?))+\s*", "", definition)
    text = re.split(r" : |។|;", text)[0].strip()
    if not text:  # the whole entry is a note, such as "(ដូចគ្នានឹង មាតុប្រទេស ដែរ) ។"
        text = definition.rstrip(" ។")
    return text[:limit]


def main(content_dir, dict_dir, out_path):
    chuon = load_chuon_nath(os.path.join(dict_dir, "kh_dictionary.csv"))
    word_list = load_word_list(os.path.join(dict_dir, "SBBICkm_KH.txt"))
    wiktionary = load_wiktionary(os.path.join(dict_dir, "khmer.jsonl"))
    others = word_list | set(wiktionary)
    lexicon = set(chuon) | others
    longest = max(map(len, lexicon))

    rows, counts, senses_by_word = [], {}, {}
    for path in sorted(glob.glob(os.path.join(content_dir, "vocabulary", "level*.json"))):
        with open(path, encoding="utf-8") as f:
            vocabulary = json.load(f)["vocabulary"]
        for word in vocabulary:
            english = english_words(word["meaning"]["en"])
            word_rows = []
            for term, is_context in terms(word["meaning"]["km"]):
                key = norm(term)
                result, detail = check(key, chuon, others, lexicon, longest)
                sense, wiki = "", ""
                glosses = [] if is_context else senses(key, wiktionary)
                if glosses:
                    wiki = "; ".join(glosses)[:160]
                    sense = "match" if related(english, english_words(wiki)) else "differs"
                counts[result] = counts.get(result, 0) + 1
                word_rows.append([word["id"], word["level"], word["hangul"], word["meaning"]["en"],
                                  word["meaning"]["km"], term, "context" if is_context else "meaning",
                                  result, detail, sense, wiki])
            # The word's sense: a match if any main term matches, "differs" only if none does.
            judged = [r[9] for r in word_rows if r[9]]
            word_sense = "match" if "match" in judged else ("differs" if judged else "")
            senses_by_word[word_sense] = senses_by_word.get(word_sense, 0) + 1
            rows.extend(r + [word_sense] for r in word_rows)

    with open(out_path, "w", encoding="utf-8-sig", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["ID", "Level", "Korean", "English", "Khmer meaning", "Khmer term", "Role", "Result",
                         "Chuon Nath definition / pieces", "Term sense", "Wiktionary English", "Word sense"])
        writer.writerows(rows)

    print(f"{len(rows)} Khmer terms checked")
    for key in ("chuon-nath", "word-list", "compound", "not-found"):
        print(f"  {key:11} {counts.get(key, 0)}")
    words = sum(senses_by_word.values())
    print(f"{words} words, sense against Wiktionary: {senses_by_word.get('match', 0)} match, "
          f"{senses_by_word.get('differs', 0)} differ, {senses_by_word.get('', 0)} not in Wiktionary")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
