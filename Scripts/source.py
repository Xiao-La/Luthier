#!/usr/bin/env python3
"""Adds the current version to altstore.json, the list AltStore reads to install and update Luthier.
Run it after Scripts/ipa.sh, with what is new in one line: Scripts/source.py "Fixes pasting text"
Push altstore.json only once the release with that .ipa is published."""
import datetime, json, pathlib, plistlib, sys, zipfile

root = pathlib.Path(__file__).resolve().parent.parent
version = plistlib.loads((root / "Scripts/Info.plist").read_bytes())["CFBundleShortVersionString"]
ipa = root / f"build/Luthier-{version}.ipa"
info = plistlib.loads(zipfile.ZipFile(ipa).read("Payload/Luthier.app/Info.plist"))
path = root / "altstore.json"
source = json.loads(path.read_text())
app = source["apps"][0]
app["bundleIdentifier"] = info["CFBundleIdentifier"]
# AltStore refuses an app that asks for a permission its source doesn't list.
app["appPermissions"]["privacy"] = {k: v for k, v in info.items() if k.endswith("UsageDescription")}
entry = {
    "version": info["CFBundleShortVersionString"],
    "buildVersion": info["CFBundleVersion"],
    "date": datetime.date.today().isoformat(),
    "localizedDescription": sys.argv[1],
    "downloadURL": f"https://github.com/Xiao-La/Luthier/releases/download/v{version}/{ipa.name}",
    "size": ipa.stat().st_size,
    "minOSVersion": info["MinimumOSVersion"],
}
app["versions"] = [entry] + [v for v in app["versions"] if v["version"] != version]
path.write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n")
