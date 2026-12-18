#!/usr/bin/env python3
"""Point the Dock Folders "AI" folder at the stable MonoClone launcher.

package.py already swaps ~/Applications/MonoClone.app for each new versioned build,
so that path is always the newest one. Dock Folders stores a fixed path per app,
and an old entry such as MonoClone-1.16.app keeps opening that old build forever.

Run once, with the AI folder app quit:
    python3 scripts/point-ai-folder.py          # show what would change
    python3 scripts/point-ai-folder.py --apply  # back up the settings, then change them
"""
from pathlib import Path
import json
import plistlib
import shutil
import sys
import time

apply = "--apply" in sys.argv
support = Path.home() / "Library/Application Support/Dock Folders"
stable = Path.home() / "Applications/MonoClone.app"
known_ids = {"com.local.monoclone", "app.monoclone.MonoClone"}

if not stable.exists():
    raise SystemExit(f"{stable} does not exist yet. Build once with scripts/package.py first.")
with (stable / "Contents/Info.plist").open("rb") as f:
    stable_id = plistlib.load(f).get("CFBundleIdentifier")

files = sorted(support.glob("*.json"))
if not files:
    raise SystemExit(f"No Dock Folders settings found in {support}")

changed_any = False
for settings in files:
    data = json.loads(settings.read_text())
    apps = data.get("apps", [])
    new_apps, seen_stable = [], False
    for entry in apps:
        path = entry.get("path", "")
        is_mono = "monoclone" in Path(path).name.lower() or entry.get("bundleID") in known_ids
        if not is_mono:
            new_apps.append(entry)
            continue
        if seen_stable:  # drop duplicate MonoClone entries
            continue
        seen_stable = True
        new_apps.append({"path": str(stable), "bundleID": stable_id})
    if new_apps == apps:
        print(f"{settings.name}: already correct or no MonoClone entry")
        continue
    changed_any = True
    print(f"{settings.name} ({data.get('name')}):")
    for entry in apps:
        print("   before:", entry.get("path"), entry.get("bundleID"))
    for entry in new_apps:
        print("   after: ", entry.get("path"), entry.get("bundleID"))
    if apply:
        backup = settings.with_name(settings.name + f".bak-{int(time.time())}")
        shutil.copy2(settings, backup)
        data["apps"] = new_apps
        settings.write_text(json.dumps(data, indent=2, sort_keys=True))
        print(f"   saved, backup at {backup}")

if changed_any and not apply:
    print("\nNothing changed yet. Quit the AI folder app, then re-run with --apply.")
elif changed_any:
    print("\nDone. Reopen the AI folder app.")
