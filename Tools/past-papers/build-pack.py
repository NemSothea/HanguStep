#!/usr/bin/python3
"""Builds the private past-paper pack (ADR-017). Contains no exam content.

    Tools/past-papers/build-pack.py <paper> <exam.mp3>

Reads, from the git-ignored ContentSources:
  past-papers/<paper>.src.txt     questions, options and scripts (format in its first line)
  past-papers/<paper>.clips.txt   one line per item: "<item id> <start s> <end s>"
  topik/keys/<paper>.txt          official answers 1-4, question 1 first
Writes PrivatePack/PastPapers/<paper>.json and audio/<paper>-<first question>.m4a.
"""
import json
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
SOURCES = ROOT / "ContentSources"
PACK = ROOT / "PrivatePack" / "PastPapers"
TITLES = {"listening": "듣기"}


def parse_source(path):
    title, items = None, []
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line:
            continue
        if line.startswith("#"):
            title = title or line[1:].split(".")[0].strip()
            continue
        tag, _, rest = line.partition(" ")
        if tag == "@":
            items.append({"id": rest, "script": [], "questions": []})
        elif tag in ("?", "!"):
            number, _, text = rest.partition(" ")
            items[-1]["questions"].append({"number": int(number), "instruction": text, "options": []})
        elif tag == "S":
            items[-1]["script"].append(rest)
        elif tag in ("1", "2", "3", "4"):
            question = items[-1]["questions"][-1]
            if len(question["options"]) != int(tag) - 1:
                sys.exit(f"{path.name}: option {tag} out of order in question {question['number']}")
            question["options"].append(rest)
        else:
            sys.exit(f"{path.name}: unknown line: {raw}")
    return title, items


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    paper, mp3 = sys.argv[1], pathlib.Path(sys.argv[2])
    title, items = parse_source(SOURCES / "past-papers" / f"{paper}.src.txt")
    answers = [int(a) for a in (SOURCES / "topik" / "keys" / f"{paper}.txt").read_text().split()]
    clips = {}
    for line in (SOURCES / "past-papers" / f"{paper}.clips.txt").read_text().splitlines():
        if line.strip() and not line.startswith("#"):
            item_id, start, end = line.split()[:3]
            clips[item_id] = (float(start), float(end))

    (PACK / "audio").mkdir(parents=True, exist_ok=True)
    out_items = []
    for item in items:
        if item["id"] not in clips:
            sys.exit(f"no clip for item {item['id']}")
        start, end = clips[item["id"]]
        if not 1 < end - start < 300:
            sys.exit(f"item {item['id']}: clip length {end - start:.1f} s looks wrong")
        first = item["questions"][0]["number"]
        audio = f"audio/{paper}-{first:02d}.m4a"
        subprocess.run(
            ["ffmpeg", "-v", "error", "-y", "-ss", f"{start:.2f}", "-to", f"{end:.2f}", "-i", str(mp3),
             "-ac", "1", "-c:a", "aac", "-b:a", "64k",
             "-af", "afade=t=in:d=0.05,areverse,afade=t=in:d=0.3,areverse", str(PACK / audio)],
            check=True,
        )
        questions = []
        for q in item["questions"]:
            if len(q["options"]) != 4:
                sys.exit(f"question {q['number']} has {len(q['options'])} options")
            questions.append({**q, "answer": answers[q["number"] - 1]})
        out_items.append({"id": item["id"], "audio": audio, "script": "\n".join(item["script"]), "questions": questions})

    doc = {"id": paper, "title": title, "items": out_items}
    (PACK / f"{paper}.json").write_text(json.dumps(doc, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    count = sum(len(i["questions"]) for i in out_items)
    print(f"{paper}: {len(out_items)} clips, {count} questions -> {PACK}")


if __name__ == "__main__":
    main()
