#!/usr/bin/env bash
# run-all.sh — runs all 14 Maestro flows in order.
# Handles dual-transport OPPO A95 (USB + wireless same phone).
# Aborts if ≥2 distinct physical devices are present.

set -euo pipefail

# ── Device dedup ──────────────────────────────────────────────────────
# Get list of attached devices; each line: SERIAL\tDEVICE or SERIAL\tdevice
# The wireless serial embeds the USB serial, so they represent one phone.
# We prefer the USB serial (35de595c); if another unrelated serial appears → abort.

PREFERRED_SERIAL="35de595c"

# Count physical devices (unique serials ignoring adb transport suffixes)
mapfile -t raw_devices < <(adb devices -l 2>/dev/null | awk '{print $1}')

# Build a set of "base" serials: for wireless, strip the -5ek01c._adb-tls-connect._tcp etc.
# Pattern: if serial starts with the USB serial, treat as same device.
declare -A seen
device_count=0
unrelated_serial=""

for s in "${raw_devices[@]}"; do
  # Skip empty
  [[ -z "$s" ]] && continue
  # Check if this serial is the preferred USB one
  if [[ "$s" == "$PREFERRED_SERIAL"* ]]; then
    # USB or wireless that embeds USB serial
    if [[ -z "${seen[$PREFERRED_SERIAL]+_}" ]]; then
      seen[$PREFERRED_SERIAL]=1
      device_count=$((device_count + 1))
    fi
    continue
  fi
  # This is a different serial → new physical device
  if [[ -z "${seen[$s]+_}" ]]; then
    seen[$s]=1
    device_count=$((device_count + 1))
    unrelated_serial="$s"
  fi
done

if [[ $device_count -ge 2 ]]; then
  echo "❌ Abort: multiple physical devices detected (USB $PREFERRED_SERIAL + $unrelated_serial)."
  echo "Remove the extra device or set ANDROID_SERIAL explicitly."
  exit 1
fi

# Resolve the serial to use (prefer USB, fallback to any found)
if [[ -n "${seen[$PREFERRED_SERIAL]+_}" ]]; then
  SERIAL=$PREFERRED_SERIAL
else
  # Only one device found; take whatever we have
  for s in "${!seen[@]}"; do
    SERIAL=$s
    break
  done
fi

echo "✅ Using device serial: $SERIAL"

# ── Runtime variables ─────────────────────────────────────────────────
RUN_ALL=${RUN_ALL:-0}
MAESTRO_CMD="maestro test"
BASE_DIR="$(cd "$(dirname "$0")" && pwd)/maestro"
SCREENSHOT_DIR="maestro/screenshots"
mkdir -p "$SCREENSHOT_DIR"

# Helper: run a flow and capture result
run_flow() {
  local flow="$1"
  local flowpath="$BASE_DIR/$flow.yaml"
  if [[ ! -f "$flowpath" ]]; then
    echo "❌ Flow file missing: $flowpath"
    return 1
  fi

  # Wake screen before each flow
  adb -s "$SERIAL" shell input keyevent 26

  # Run maestro with explicit device
  local mcmd="$MAESTRO_CMD $flow.yaml --device $SERIAL"
  echo "▶ Running $flow ..."
  # Capture output + screenshots into flow-specific subfolder
  local ts=$(date +"%Y%m%d-%H%M%S")
  local run_dir="$SCREENSHOT_DIR/$flow-$ts"
  mkdir -p "$run_dir"

  # Execute; maestro auto-saves debug artifacts under its own folder,
  # but we also copy maestro.log if present after the run.
  if $mcmd 2>&1 | tee "$run_dir/maestro-output.txt"; then
    echo "✅ $flow PASSED"
    return 0
  else
    local exit_code=${PIPESTATUS[0]}
    echo "❌ $flow FAILED (exit $exit_code)"
    # Copy maestro.log from maestro's runtime folder if it exists
    # (Maestro stores it at ~/.maestro/tests/<timestamp>/<flow>/)
    # For now just note the failure.
    return $exit_code
  fi
}

# ── Run flows ─────────────────────────────────────────────────────────

total=$((14))
passed=0
failed=0
skipped=0

for i in $(seq 1 14); do
  flow=$(printf "%02d" $i)
  echo "=== Flow $i: $flow ==="

  if ! run_flow "$flow"; then
    if [[ $RUN_ALL -eq 1 ]]; then
      echo "   (RUN_ALL=1 continuing despite failure)"
      failed=$((failed + 1))
      # Save last evidence snapshot
      continue
    else
      echo "   Stopping on first failure (set RUN_ALL=1 to continue)."
      # Print summary before exiting
      break
    fi
  else
    passed=$((passed + 1))
  fi
done

# ── Summary ───────────────────────────────────────────────────────────
echo ""
echo "========================================================="
echo "       Maestro UI Test Suite — Summary"
echo "========================================================="
echo "Total flows : $total"
echo "Passed      : $passed"
echo "Failed      : $failed"
echo "Skipped     : $skipped"
echo "========================================================="

if [[ $failed -gt 0 ]]; then
  echo "Failures recorded in: $SCREENSHOT_DIR"
fi
