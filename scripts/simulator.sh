#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/build.sh simulator
app=$(cat build/simulator/bundle.txt)
bundle=io.github.justintunsday.ActivityMonitor
mkdir -p evidence
targets=$(xcrun simctl list -j)
config=$(python3 -c '
import json, sys
d=json.load(sys.stdin)
rt=sorted([r for r in d["runtimes"] if r.get("isAvailable") and ".iOS-" in r["identifier"]], key=lambda r:tuple(int(i) for i in r["version"].split(".")),reverse=True)
assert rt,"Install an iOS simulator runtime in Xcode"
types=[t for t in d["devicetypes"] if t["name"].startswith("iPhone")]
for prefix in ("iPhone SE (3rd generation)","iPhone 16","iPhone 17","iPhone"):
    for r in rt:
        supported={x["identifier"] if isinstance(x,dict) else x for x in (r.get("supportedDeviceTypes") or [])}
        usable=[t for t in types if not supported or t["identifier"] in supported]
        t=next((x for x in usable if x["name"]==prefix or x["name"].startswith(prefix)),None)
        if t:
            print(t["identifier"], r["identifier"])
            sys.exit(0)
sys.exit("No supported iPhone simulator")
' <<< "$targets")
read -r device runtime <<< "$config"
echo "Smoke target: $device $runtime" | tee evidence/Simulator.txt
udid=$(xcrun simctl create "ActivityMonitor-CI" "$device" "$runtime")
trap 'xcrun simctl shutdown "$udid" >/dev/null 2>&1 || :; xcrun simctl delete "$udid" >/dev/null 2>&1 || :' EXIT
echo 'Booting simulator'
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b
echo 'Simulator ready; installing UIKit app'
xcrun simctl install "$udid" "$app"
xcrun simctl launch "$udid" "$bundle" -AMSmoke -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN
data=$(xcrun simctl get_app_container "$udid" "$bundle" data)
for attempt in {1..50}; do
    [[ -s "$data/Documents/AMSmoke.json" ]] && break
    sleep 1
done
if [[ ! -s "$data/Documents/AMSmoke.json" ]]; then
    echo 'No app test report; simulator may have failed to launch.' >&2
    xcrun simctl io "$udid" screenshot evidence/Launch-Failure.png || :
    exit 1
fi
cp "$data/Documents/AMSmoke.json" evidence/
cp "$data/Documents/AMSmoke-Battery.json" evidence/
if [[ -s "$data/Documents/Offline-Jetsam.png" ]]; then
    cp "$data/Documents/Offline-Jetsam.png" evidence/
fi
sleep 4
xcrun simctl io "$udid" screenshot evidence/Overview.png
xcrun simctl ui "$udid" appearance dark
sleep 2
xcrun simctl io "$udid" screenshot evidence/Overview-Dark.png
python3 - <<'PY'
from pathlib import Path
import json
checks = json.loads(Path('evidence/AMSmoke.json').read_text())
print(json.dumps(checks, indent=2, sort_keys=True))
battery = json.loads(Path('evidence/AMSmoke-Battery.json').read_text())
print("Battery state and cadence:", json.dumps(battery, sort_keys=True))
assert len(checks)>=36 and all(v is True for v in checks.values())
assert battery["baseline"] == battery["afterReturn"]
assert battery["nextTimerValid"] or battery["newDeliveredSamples"] >= 3
for f in ('Overview.png','Overview-Dark.png','Offline-Jetsam.png'):
    png = (Path('evidence')/f).read_bytes()
    assert png.startswith(b"\x89PNG") and len(png) > 10000
print("PASS:",len(checks),"UIKit checks")
PY
