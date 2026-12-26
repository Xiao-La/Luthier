#!/usr/bin/env python3
"""Makes Resources/dictionary.db, the dictionary inside the app, from ECDICT's ecdict.csv
(https://github.com/skywind3000/ECDICT, MIT). Only needed to update it: dictionary.py ecdict.csv LICENSE"""
import csv, os, re, sqlite3, sys

out = os.path.join(os.path.dirname(__file__), "../Resources/dictionary.db")
if os.path.exists(out): os.remove(out)
db = sqlite3.connect(out)
db.executescript("""
CREATE TABLE entry(word TEXT PRIMARY KEY, shown TEXT NOT NULL, phonetic TEXT NOT NULL, zh TEXT NOT NULL, en TEXT NOT NULL, rank INTEGER) WITHOUT ROWID;
CREATE TABLE form(form TEXT, base TEXT, PRIMARY KEY(form, base)) WITHOUT ROWID;
CREATE TABLE info(name TEXT PRIMARY KEY, value TEXT);""")
text = lambda s: "\n".join(l.strip() for l in s.replace("\\r", "").replace("\\n", "\n").split("\n") if l.strip())
number = lambda s: int(s) if s and s != "0" else None
rows, forms = {}, []
for r in csv.DictReader(open(sys.argv[1], encoding="utf8")):
    word, zh, en = r["word"].strip(), text(r["translation"]), text(r["definition"])
    if not re.fullmatch(r"[^\W\d_][\w' .-]*", word) or not (zh or en): continue
    ranks = [n for n in (number(r["frq"]), number(r["bnc"])) if n]
    known = ranks or r["tag"] or r["collins"] not in ("", "0")
    phrase = " " in word
    # Leaves out rare words nothing else is known about, and phrases from specialist glossaries.
    if phrase and not known and (zh.startswith("[") or len(word.split()) > 4 or word != word.lower()): continue
    if not phrase and not (known or en or r["phonetic"]): continue
    if zh.startswith("[") and not (known or en): continue
    key = word.lower().replace("’", "'")
    phonetic = r["phonetic"].replace("ә", "ə").replace("'", "ˈ").replace(",", "ˌ").replace(":", "ː")
    row = (key, word, phonetic, zh, en, min(ranks) if ranks else None)
    old = rows.get(key)
    if old is None or (row[5] or 10**9, -len(zh)) < (old[5] or 10**9, -len(old[3])): rows[key] = row
    for part in r["exchange"].split("/"):
        kind, _, value = part.partition(":")
        if kind in "pdi3srt" and value and known: forms += [(v.strip().lower(), key) for v in value.split(",")]
db.executemany("INSERT INTO entry VALUES(?,?,?,?,?,?)", rows.values())
db.executemany("INSERT OR IGNORE INTO form VALUES(?,?)", {f for f in forms if f[0] != f[1] and f[1] in rows})
db.execute("INSERT INTO info VALUES('license',?)", ("ECDICT\n\n" + open(sys.argv[2]).read(),))
db.commit(); db.execute("VACUUM"); db.close()
print(len(rows), "entries,", os.path.getsize(out) >> 20, "MB")
