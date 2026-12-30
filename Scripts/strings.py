"""Compares the texts the compiler found in the code with the translations. Called by strings.sh; --list prints the texts."""
import json, pathlib, plistlib, re, subprocess, sys

folders = [a for a in sys.argv[1:] if a != "--list"]
used = {}
for folder in folders:
    for f in pathlib.Path(folder).glob("**/*.stringsdata"):
        d = json.loads(f.read_text())
        for t in d["tables"].get("Localizable", []): used.setdefault(t["key"], pathlib.Path(d["source"]).name)
# Numbers, percentages and signs, which are the same everywhere; and names.
plain = {"Luthier", "Aa", "A", "OK"}
used = {k: v for k, v in used.items() if k not in plain and re.search(r"[^\W\d_]", re.sub(r"%(\d+\$)?(lld|@|%)", "", k))}
if "--list" in sys.argv: print(json.dumps(used, ensure_ascii=False, indent=0)); sys.exit()

def table(path): return plistlib.loads(subprocess.run(["plutil", "-convert", "xml1", "-o", "-", str(path)], check=True, capture_output=True).stdout) if path.exists() else {}
def places(text):
    """The numbers and words that go into a text, in the order they are given."""
    found = [(int(m[1] or 0), m[2]) for m in re.finditer(r"%(?:(\d+)\$)?(lld|@)", re.sub(r"%((?:\d+\$)?)#@\w+@", r"%\1lld", text.replace("%%", "")))]
    if any(n for n, _ in found): return sorted(found)
    return [(n + 1, kind) for n, (_, kind) in enumerate(found)]

bad = 0
for lproj in sorted(pathlib.Path("Resources").glob("*.lproj")):
    have = set(table(lproj / "Localizable.strings")) | set(table(lproj / "Localizable.stringsdict"))
    # English is what stands in the code; only its plurals are written down.
    missing = [] if lproj.stem == "en" else [k for k in used if k not in have]
    for k in missing: print(f"{lproj.stem}: not translated: {k!r} ({used[k]})")
    for k in have - set(used): print(f"{lproj.stem}: no longer used: {k!r}")
    texts = table(lproj / "Localizable.strings") | {k: v["NSStringLocalizedFormatKey"] for k, v in table(lproj / "Localizable.stringsdict").items()}
    for k, text in texts.items():
        if places(k) != places(text): print(f"{lproj.stem}: other numbers or words go into {text!r} than into {k!r}"); bad += 1
    bad += len(missing) + len(have - set(used))
print(f"{len(used)} texts, {bad} problems")
sys.exit(bad > 0)
