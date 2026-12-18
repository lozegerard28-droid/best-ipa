#!/bin/bash
# Boots iOS simulators of several sizes, installs an app, takes screenshots (light/dark),
# runs an optional scenario (taps, typing, screenshots) and collects logs + crash reports.
# usage: sim_run.sh <app_path> <bundle_id> <out_dir> "<device prefixes, comma separated>" [scenario_file]
set -u
APP="$1"; BID="$2"; OUT="$3"; DEVICES="$4"; SCEN="${5:-}"
HERE="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$OUT"
EXEC=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Info.plist" 2>/dev/null || echo "")
RUNTIME=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; r=[x for x in json.load(sys.stdin)["runtimes"] if x.get("platform","iOS")=="iOS" and x["isAvailable"] and "iOS" in x["name"]]; print(r[-1]["identifier"] if r else "")')
echo "runtime=$RUNTIME exec=$EXEC"
xcrun simctl list devicetypes > "$OUT/devicetypes.txt"
IFS=',' read -ra DEVS <<< "$DEVICES"
for PREFIX in "${DEVS[@]}"; do
  PREFIX="$(echo "$PREFIX" | sed 's/^ *//;s/ *$//')"
  read -r TYPE TNAME < <(xcrun simctl list devicetypes -j | python3 -c '
import json,sys
p=sys.argv[1]; t=[d for d in json.load(sys.stdin)["devicetypes"] if d["name"].startswith(p)]
print(t[-1]["identifier"], t[-1]["name"].replace(" ","_")) if t else print("", "")' "$PREFIX")
  if [ -z "$TYPE" ]; then echo "!! no device type for $PREFIX"; continue; fi
  SAFE=$(echo "$TNAME" | tr -c 'A-Za-z0-9_\n-' '_')
  D="$OUT/$SAFE"; mkdir -p "$D"
  echo "=== $TNAME ($TYPE)"
  UDID=$(xcrun simctl create "t-$SAFE" "$TYPE" "$RUNTIME")
  xcrun simctl boot "$UDID"; xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1
  xcrun simctl status_bar "$UDID" override --time 9:41 --batteryLevel 100 --cellularBars 4 >/dev/null 2>&1 || true
  if ! xcrun simctl install "$UDID" "$APP" 2> "$D/install_error.txt"; then echo "!! install failed"; cat "$D/install_error.txt"; fi
  START=$(date "+%Y-%m-%d %H:%M:%S")
  for MODE in dark light; do
    xcrun simctl ui "$UDID" appearance "$MODE" || true
    xcrun simctl terminate "$UDID" "$BID" >/dev/null 2>&1 || true
    sleep 1
    xcrun simctl launch "$UDID" "$BID" > "$D/launch_$MODE.txt" 2>&1 || echo "!! launch failed ($MODE)"
    sleep 14
    xcrun simctl io "$UDID" screenshot "$D/00_launch_$MODE.png" >/dev/null 2>&1 || true
  done
  if [ -n "$SCEN" ] && [ -f "$SCEN" ]; then
    python3 "$HERE/scenario.py" "$UDID" "$BID" "$D" "$SCEN" 2>&1 | tee "$D/scenario_log.txt"
  fi
  if command -v idb >/dev/null 2>&1; then
    idb ui describe-all --udid "$UDID" --json > "$D/zz_final_ui.json" 2>/dev/null || true
  fi
  xcrun simctl spawn "$UDID" log show --style compact --start "$START" \
      --predicate "process == \"$EXEC\" OR eventMessage CONTAINS[c] \"$BID\"" > "$D/app_log.txt" 2>/dev/null || true
  tail -n 400 "$D/app_log.txt" > "$D/app_log_tail.txt" 2>/dev/null || true
  find "$HOME/Library/Logs/DiagnosticReports" -newermt "$START" -type f \( -name "*.ips" -o -name "*.crash" \) -exec cp {} "$D/" \; 2>/dev/null || true
  xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
  xcrun simctl delete "$UDID" >/dev/null 2>&1 || true
done
ls -R "$OUT" | head -200
