"""Builds the level 5-6 Khmer review workbook: one row per Khmer string.

Usage: python -I build_review.py <Content dir> <out.xlsx>
See README.md in this folder.
"""
import json, sys
from pathlib import Path
from openpyxl import Workbook
from openpyxl.styles import Alignment, Font, PatternFill
from openpyxl.worksheet.datavalidation import DataValidation

content = Path(sys.argv[1])
out = Path(sys.argv[2])

def load(rel, key):
    return json.loads((content / rel).read_text())[key]

def rows_vocab():
    for f in ["vocabulary/level5-a.json", "vocabulary/level5-b.json", "vocabulary/level5-c.json", "vocabulary/level5-d.json",
              "vocabulary/level6-a.json", "vocabulary/level6-b.json", "vocabulary/level6-c.json", "vocabulary/level6-d.json"]:
        p = content / f
        if not p.exists():
            continue
        for v in json.loads(p.read_text())["vocabulary"]:
            if v.get("review") != "pending":
                continue
            yield [v["id"], "meaning.km", v["level"], v["hangul"], v["meaning"]["en"], v["meaning"]["km"]]
            for i, ex in enumerate(v.get("examples", [])):
                yield [v["id"], f"examples[{i}].km", v["level"], ex["ko"], ex["en"], ex["km"]]

def rows_grammar():
    for f in ["grammar/level5.json", "grammar/level6.json"]:
        for g in load(f, "grammar"):
            yield [g["id"], "explanation.km", g["level"], g["pattern"], g["explanation"]["en"], g["explanation"]["km"]]
            if "formation" in g:
                yield [g["id"], "formation.km", g["level"], g["pattern"], g["formation"]["en"], g["formation"]["km"]]
            for i, ex in enumerate(g.get("examples", [])):
                yield [g["id"], f"examples[{i}].km", g["level"], ex["ko"], ex["en"], ex["km"]]

def rows_questions():
    for f in ["questions/authored-level5.json", "questions/authored-level6.json"]:
        for q in load(f, "questions"):
            answer = q["options"][q["answer"]]
            ko = q["prompt"].replace("______", f"[{answer}]")
            yield [q["id"], "explanation.km", q["level"], ko, q["explanation"]["en"], q["explanation"]["km"]]

def rows_speaking():
    for f in ["speaking/level5.json", "speaking/level6.json"]:
        for t in load(f, "tasks"):
            yield [t["id"], "translation.km", t["level"], t["prompt"], t["translation"]["en"], t["translation"]["km"]]
            for i, h in enumerate(t.get("hints", [])):
                yield [t["id"], f"hints[{i}].km", t["level"], h["ko"], h["en"], h["km"]]
            if t.get("tips"):
                yield [t["id"], "tips.km", t["level"], t["grammar"]["pattern"], t["tips"]["en"], t["tips"]["km"]]

HEAD = ["ID", "Field", "Level", "Korean", "English", "Khmer (draft)", "Verdict", "Corrected Khmer", "Note"]
WIDTHS = [14, 16, 7, 40, 45, 45, 10, 45, 30]
head_fill = PatternFill("solid", fgColor="1F3864")
input_fill = PatternFill("solid", fgColor="FFF2CC")

wb = Workbook()
guide = wb.active
guide.title = "How to review"
lines = [
    "HanguStep Khmer review: TOPIK levels 5 and 6",
    "",
    "Each row is one Khmer text from the app. Columns A to F are the current content; please do not edit them.",
    "Read the Korean and English, then check the Khmer (draft) in column F.",
    "Verdict (column G): choose OK if the Khmer is correct and natural, or Fix if it needs a change.",
    "Corrected Khmer (column H): when the verdict is Fix, write the full corrected Khmer text, not only the changed words.",
    "Note (column I): optional, for questions or comments.",
    "In the Questions tab, the Korean sentence shows the correct answer in [brackets].",
    "",
    "Tabs and rows:",
]
counts = {}
data = {"Vocabulary": list(rows_vocab()), "Grammar": list(rows_grammar()),
        "Questions": list(rows_questions()), "Speaking": list(rows_speaking())}
for name, rows in data.items():
    lines.append(f"{name}: {len(rows)} rows")
for i, line in enumerate(lines, 1):
    guide.cell(row=i, column=1, value=line)
guide["A1"].font = Font(bold=True, size=14)
guide.column_dimensions["A"].width = 110

for name, rows in data.items():
    ws = wb.create_sheet(name)
    ws.append(HEAD)
    for r in rows:
        ws.append(r + [None, None, None])
    for c, w in enumerate(WIDTHS, 1):
        ws.column_dimensions[ws.cell(row=1, column=c).column_letter].width = w
    for cell in ws[1]:
        cell.font = Font(bold=True, color="FFFFFF")
        cell.fill = head_fill
    n = len(rows) + 1
    for row in ws.iter_rows(min_row=2, max_row=n):
        for cell in row:
            cell.alignment = Alignment(wrap_text=True, vertical="top")
        for cell in row[6:9]:
            cell.fill = input_fill
    dv = DataValidation(type="list", formula1='"OK,Fix"', allow_blank=True)
    ws.add_data_validation(dv)
    dv.add(f"G2:G{n}")
    ws.freeze_panes = "A2"
    ws.auto_filter.ref = f"A1:I{n}"

wb.save(out)
for name, rows in data.items():
    print(name, len(rows))
