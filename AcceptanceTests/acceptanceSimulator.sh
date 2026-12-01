#!/bin/sh

# Prints the UDID of the "Muter Acceptance" simulator: an iPhone with the newest iOS runtime. Creates the
# simulator if it does not exist. Prints nothing if no iOS runtime or iPhone device type is installed.

name="Muter Acceptance"

runtime="$(xcrun simctl list runtimes available -j | python3 -c '
import json, sys
runtimes = [r for r in json.load(sys.stdin)["runtimes"] if r.get("platform") == "iOS"]
runtimes.sort(key=lambda r: [int(p) for p in r["version"].split(".")])
print(runtimes[-1]["identifier"] if runtimes else "")
')"
[ -n "$runtime" ] || exit 0

udid="$(xcrun simctl list devices available -j | NAME="$name" RUNTIME="$runtime" python3 -c '
import json, os, sys
devices = json.load(sys.stdin)["devices"].get(os.environ["RUNTIME"], [])
print(next((d["udid"] for d in devices if d["name"] == os.environ["NAME"]), ""))
')"

if [ -z "$udid" ]; then
    deviceType="$(xcrun simctl list runtimes available -j | RUNTIME="$runtime" python3 -c '
import json, os, sys
runtime = next(r for r in json.load(sys.stdin)["runtimes"] if r["identifier"] == os.environ["RUNTIME"])
iphones = [t["identifier"] for t in runtime.get("supportedDeviceTypes", []) if t.get("productFamily") == "iPhone"]
print(iphones[-1] if iphones else "")
')"
    [ -n "$deviceType" ] || exit 0
    udid="$(xcrun simctl create "$name" "$deviceType" "$runtime")" || exit 0
fi

echo "$udid"
