#!/usr/bin/env python3
"""Makes Resources/dictionary.db, the dictionary inside the app. Only needed to update it:

    dictionary.py open-learner-dict.sqlite ecdict.csv ECDICT-LICENSE

open-learner-dict (https://github.com/greypapl/open-learner-dict, CC BY-SA 4.0) has the common words, sorted out by meaning.
ECDICT (https://github.com/skywind3000/ECDICT, MIT) adds meanings and rare words the former leaves out."""
import csv, json, os, re, sqlite3, sys

out = os.path.join(os.path.dirname(__file__), "../Resources/dictionary.db")
if os.path.exists(out): os.remove(out)
db = sqlite3.connect(out)
# senses: one a line, as part, translations apart by "|", explanation, example, its translation, with tabs between.
db.executescript("""
CREATE TABLE entry(word TEXT PRIMARY KEY, shown TEXT NOT NULL, phonetic TEXT NOT NULL, senses TEXT NOT NULL, zh TEXT NOT NULL, en TEXT NOT NULL, rank INTEGER) WITHOUT ROWID;
CREATE TABLE form(form TEXT, base TEXT, PRIMARY KEY(form, base)) WITHOUT ROWID;""")
text = lambda s: "\n".join(l.strip() for l in s.replace("\\r", "").replace("\\n", "\n").split("\n") if l.strip())
number = lambda s: int(s) if s and s != "0" else None
fold = lambda w: w.lower().replace("’", "'")
clean = lambda s: re.sub(r"[\t\n|]+", " ", s or "").strip()

# The learner's dictionary
new = sqlite3.connect(sys.argv[1])
examples = {}
for sense, en, zh in new.execute("SELECT sense_id, en, zh FROM examples ORDER BY sense_id, idx DESC"): examples[sense] = (clean(en), clean(zh))
senses, sound, shown = {}, {}, {}
def add(word, part, zh, en, register, sense):
    said = [r for r in json.loads(register or "[]") if not r.startswith("domain:")]
    en = clean(en)
    if said and en: en = "(" + ", ".join(r.upper() if r in ("uk", "us") else r for r in said) + ") " + en
    words = "|".join(dict.fromkeys(w.strip() for w in re.split(r"[,，;；]\s*(?![^（(]*[)）])", clean(zh)) if w.strip()))
    line = "\t".join((part or "", words, en) + examples.get(sense, ("", ""))).rstrip("\t")
    if words and line not in senses.setdefault(fold(word), []): senses[fold(word)].append(line)
    shown.setdefault(fold(word), word)
for word, ipa, sense, part, zh, en, register in new.execute("""SELECT e.word, coalesce(nullif(e.ipa_uk, ''), e.ipa_us, ''), s.sense_id, s.pos, s.zh, s.en_short, s.register
        FROM entries e JOIN senses s ON s.entry_id=e.id ORDER BY e.layer='gloss', e.id, s.idx"""):
    add(word, part, zh, en, register, sense); sound.setdefault(fold(word), clean(ipa).strip("/[]"))
for phrase, sense, part, zh, en, register in new.execute("SELECT p.phrase, s.sense_id, s.pos, s.zh, s.en_short, s.register FROM phrases p JOIN phrase_senses s ON s.phrase_id=p.id ORDER BY p.id, s.idx"):
    add(phrase, part if part and part.endswith(".") else "phr.", zh, en, register, sense)
names = {}
for word, zh, note in new.execute("SELECT coalesce(nullif(p.display, ''), p.word), n.zh, n.note FROM proper p JOIN proper_names n ON n.proper_id=p.id ORDER BY p.id, n.idx"):
    names.setdefault(fold(word), []).append("[专名] " + clean(zh) + (f"（{clean(note)}）" if note and clean(note) != clean(zh) else "")); shown.setdefault(fold(word), word)

isForm = re.compile(r"的(过去|现在分词|(名词)?复数|第三人称|比较级|最高级)")
def rest(zh, word):
    """What ECDICT has beyond the meanings that are there already."""
    have = {w.rstrip("的地") for l in senses[word] for w in l.split("\t")[1].split("|")}
    joined = "|".join(have)
    lines = []
    for line in zh.split("\n"):
        if line.startswith("["): continue
        part = re.match(r"[a-z]+\.\s*", line); part = part.group() if part else ""
        keep = [w.strip() for w in re.split(r"[,，;；]\s*(?![^（(]*[)）])", line[len(part):]) if w.strip()]
        keep = [w for w in keep if isForm.search(w) or not (w.rstrip("的地") in joined or any(h and h in w and len(w) - len(h) < 3 for h in have))]
        if keep: lines.append(part + ", ".join(keep))
    return "\n".join(lines)

def shorter(en):
    """One explanation is enough for a word hardly anyone meets."""
    line = re.split(r"\n(?=[a-z]+\b[. ])", en)[0].replace("\n", " ")
    return line if len(line) <= 160 else line[:160].rsplit(" ", 1)[0] + " …"

rows, forms, whole = {}, [], {}
for r in csv.DictReader(open(sys.argv[2], encoding="utf8")):
    word, zh, en = r["word"].strip(), text(r["translation"]), text(r["definition"])
    if not re.fullmatch(r"[^\W\d_][\w' .-]*", word) or not (zh or en): continue
    ranks = [n for n in (number(r["frq"]), number(r["bnc"])) if n]
    key, phrase = fold(word), " " in word
    known = ranks or r["tag"] or r["collins"] not in ("", "0")
    have = key in senses or key in names
    # Leaves out rare words nothing else is known about, and phrases from specialist glossaries.
    if phrase and not known and not have and (zh.startswith("[") or len(word.split()) > 4 or word != word.lower()): continue
    if not phrase and not (known or en or r["phonetic"] or have): continue
    if zh.startswith("[") and not (known or en or have): continue
    phonetic = r["phonetic"].replace("ә", "ə").replace("'", "ˈ").replace(",", "ˌ").replace(":", "ː")
    whole.setdefault(key, set()).update(en.split("\n") if en else [])
    if key in senses: zh, en = rest(zh, key), en if ranks else ""
    elif not ranks: en = shorter(en)
    if key in names and not re.search("人名|地名", zh): zh = "\n".join(([zh] if zh else []) + names[key])
    row = (key, word, sound.get(key) or phonetic, "\n".join(senses.get(key, [])), zh, en, min(ranks) if ranks else None)
    old = rows.get(key)
    if old is None or (row[6] or 10**9, -len(zh)) < (old[6] or 10**9, -len(old[4])): rows[key] = row
    for part in r["exchange"].split("/"):
        kind, _, value = part.partition(":")
        if kind in "pdi3srt" and value and known: forms += [(v.strip().lower(), key) for v in value.split(",")]
for key in (set(senses) | set(names)) - set(rows):
    rows[key] = (key, shown[key], sound.get(key, ""), "\n".join(senses.get(key, [])), "\n".join(names.get(key, [])), "", None)
# "went" repeats what is said of "go".
for f, base in forms:
    if f in rows and base in rows and rows[f][5] and (whole.get(f, {0}) <= whole.get(base, set()) or re.fullmatch(r"(?:[a-z.& ]*)[A-Za-z'-]+的(过去|现在分词|(名词)?复数|第三人称)[^,，;；\n]*", rows[f][4])): rows[f] = rows[f][:5] + ("", rows[f][6])
rows = {k: r for k, r in rows.items() if r[3] or r[4] or r[5]}
db.executemany("INSERT INTO entry VALUES(?,?,?,?,?,?,?)", rows.values())
forms = {f for f in forms if f[0] != f[1] and f[1] in rows}
there = {f for f, _ in forms}
forms |= {(fold(f), fold(l)) for f, l in new.execute("SELECT form, lemma FROM inflections") if fold(f) not in there and fold(f) != fold(l) and fold(l) in rows}
db.executemany("INSERT OR IGNORE INTO form VALUES(?,?)", forms)
db.commit(); db.execute("VACUUM"); db.close()
print(len(rows), "entries,", len(senses), "by meaning,", round(os.path.getsize(out) / 1048576, 1), "MB")
