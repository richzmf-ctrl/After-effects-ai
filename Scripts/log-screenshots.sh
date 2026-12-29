#!/bin/bash
# Prints small copies of the UI test screenshots to the log, for reviewers who can't download artifacts.
cd "$(dirname "$0")/../build/screenshots" || exit 0
python3 - <<'PY'
import base64, json, subprocess
for t in json.load(open("manifest.json")):
    for a in t["attachments"]:
        if not a["exportedFileName"].endswith("png"): continue
        name = a["suggestedHumanReadableName"].split("_0_")[0].replace(" ", "-")
        subprocess.run(["sips", "-Z", "760", "-s", "format", "jpeg", "-s", "formatOptions", "45", a["exportedFileName"], "--out", "small.jpg"], stdout=subprocess.DEVNULL)
        data = base64.b64encode(open("small.jpg", "rb").read()).decode()
        for i in range(0, len(data), 4000): print("SHOT", name, data[i:i + 4000])
PY
