#!/bin/bash
# Pulls Fasih's diagnostics from an iPhone or iPad, over USB or Wi-Fi, without administrator rights:
#  - the device's log for the last N minutes (libimobiledevice's `idevicesyslog archive`: `log collect`
#    needs root), and from it Fasih's own messages and the system's about Fasih's processes;
#  - the crash and memory (jetsam) reports that name Fasih (devicectl).
# Turn on Settings > Diagnostics > Record Diagnostics in Fasih first (or launch it with
# -FasihDiagnostics YES), so the app and its speech extension write what they do to the log
# (never the text read: Sources/FasihKit/Diagnostics.swift).
#
# usage: Tools/diagnostics/pull.sh [minutes=30] [device-udid]
#        FASIH_DIAG_OUT=folder to choose where the files go (default: a new folder in $TMPDIR)
# needs: Xcode, and libimobiledevice (brew install libimobiledevice)
set -euo pipefail
MIN=${1:-30}
UDID=${2:-$(xcrun devicectl list devices 2>/dev/null | grep -i physical | grep -oE '[0-9A-F]{8}-[0-9A-F]{16}' | head -1)}
[ -n "$UDID" ] || { echo "no device found (connect it, or give its UDID)" >&2; exit 1; }
OUT=${FASIH_DIAG_OUT:-${TMPDIR:-/tmp}/fasih-diagnostics/$(date +%Y%m%d-%H%M%S)}
mkdir -p "$OUT"
echo "device $UDID, last $MIN minutes -> $OUT"

# the log archive: over USB first, then over the network
rm -rf "$OUT/log.tar" "$OUT/device.logarchive"
idevicesyslog -u "$UDID" archive "$OUT/log.tar" --age-limit $((MIN * 60)) >/dev/null 2>&1 \
  || idevicesyslog -u "$UDID" -n archive "$OUT/log.tar" --age-limit $((MIN * 60)) >/dev/null
mkdir -p "$OUT/device.logarchive"
tar -xf "$OUT/log.tar" -C "$OUT/device.logarchive" && rm -f "$OUT/log.tar"

# Fasih's messages (subsystem), its processes (the app, FasihSynth), and the system's lines about them
# (launches, terminations, jetsam, the speech services that host the extension)
/usr/bin/log show --archive "$OUT/device.logarchive" --style compact --info \
  --predicate 'subsystem == "com.abdulmajeedalmarzoqi.fasih" OR process BEGINSWITH "Fasih"
               OR eventMessage CONTAINS[c] "FasihSynth" OR eventMessage CONTAINS "com.abdulmajeedalmarzoqi.fasih"' \
  > "$OUT/fasih.log" 2>/dev/null || true
/usr/bin/log show --archive "$OUT/device.logarchive" --style compact \
  --predicate 'subsystem == "com.abdulmajeedalmarzoqi.fasih"' > "$OUT/fasih-own.log" 2>/dev/null || true

# crash and memory reports that name Fasih, from the time asked for
mkdir -p "$OUT/reports"
xcrun devicectl device copy from --device "$UDID" --domain-type systemCrashLogs --source / \
  --destination "$OUT/reports" >/dev/null 2>&1 || echo "crash reports could not be copied" >&2
python3 -I - "$OUT/reports" "$MIN" > "$OUT/reports.txt" <<'EOF'
import glob, json, os, sys, time
root, minutes = sys.argv[1], int(sys.argv[2])
since = time.time() - minutes * 60
for f in sorted(glob.glob(os.path.join(root, "**", "*.ips"), recursive=True)):
    if os.path.getmtime(f) < since:
        continue
    text = open(f, encoding="utf-8", errors="replace").read()
    if "Fasih" not in text:
        continue
    name = os.path.basename(f)
    if name.startswith("JetsamEvent"):
        try:
            body = json.loads(text[text.find("\n") + 1:])
        except Exception:
            print(name, "(unreadable)"); continue
        page = body.get("pageSize", 16384)
        for p in body.get("processes", []):
            if "Fasih" in (p.get("name") or ""):
                print(f"{name}: {p.get('name')} {p.get('reason') or '(not ended)'}, "
                      f"{p.get('rpages', 0) * page // 1048576} MB, peak {p.get('lifetimeMax', 0) * page // 1048576} MB, "
                      f"{','.join(p.get('states') or [])}; largest process {body.get('largestProcess')}")
    else:
        print(f"{name}: {text[:text.find(chr(10))][:300]}")
EOF

echo "Fasih's messages: $(grep -c . "$OUT/fasih-own.log" || true) lines, with the system's: $(grep -c . "$OUT/fasih.log" || true) lines"
echo "reports: $(grep -c . "$OUT/reports.txt" || true)"
echo "$OUT"
