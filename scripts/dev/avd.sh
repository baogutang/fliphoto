#!/bin/bash
# FliPhoto emulator matrix (Android Virtual Devices). Emulators only: every adb call is
# `adb -s emulator-NNNN ...`, and any serial that does not start with "emulator-" is refused,
# so the real phone attached to this machine is never touched.
#
#   avd.sh create                         create fp_phone fp_small fp_fold fp_tablet fp_min (skips existing)
#   avd.sh list                           AVD names and the emulators currently running
#   avd.sh boot <name> [--headless]       start an AVD, wait until booted, print its serial (emulator-NNNN)
#   avd.sh wait <serial>                  block until sys.boot_completed
#   avd.sh kill <serial>                  shut that emulator down
#   avd.sh shot <serial> <out.png>        screenshot
#   avd.sh install <serial> <apk>         adb install -r -t
#   avd.sh sh <serial> <cmd...>           adb shell passthrough (emulator only)
#
# Matrix:  fp_phone  Pixel 7 1080x2400, API 35   | fp_small  Galaxy Nexus 720x1280 4.65in, API 35
#          fp_fold   Pixel Fold, API 35          | fp_tablet Pixel Tablet 2560x1600, API 35
#          fp_min    Pixel 6a-class phone, API 30 (minSdk)
# At most two emulators run at the same time; `boot` refuses a third one.
set -euo pipefail

# --- SDK location: env first, else derived from where avdmanager lives ---------------------
if [ -z "${ANDROID_HOME:-}" ]; then
  am=$(command -v avdmanager || true)
  [ -n "$am" ] || { echo "ANDROID_HOME not set and avdmanager not on PATH" >&2; exit 1; }
  am=$(python3 -c 'import os,sys;print(os.path.realpath(sys.argv[1]))' "$am")
  ANDROID_HOME=$(cd "$(dirname "$am")/../../.." && pwd)
fi
export ANDROID_HOME ANDROID_SDK_ROOT="$ANDROID_HOME"
if [ -z "${JAVA_HOME:-}" ] && [ -d "$HOME/.jdks/17" ]; then export JAVA_HOME="$HOME/.jdks/17"; fi
EMU="$ANDROID_HOME/emulator/emulator"
LOG_DIR="${AVD_LOG_DIR:-${TMPDIR:-/tmp}/fp-avd-logs}"
MAX_RUNNING=2

# name|device definition|system image
MATRIX=(
  "fp_phone|pixel_7|system-images;android-35;google_apis;arm64-v8a"
  "fp_small|Galaxy Nexus|system-images;android-35;google_apis;arm64-v8a"
  "fp_fold|pixel_fold|system-images;android-35;google_apis;arm64-v8a"
  "fp_tablet|pixel_tablet|system-images;android-35;google_apis;arm64-v8a"
  "fp_min|pixel_6a|system-images;android-30;google_apis;arm64-v8a"
)

die() { echo "avd.sh: $*" >&2; exit 1; }

# The single door to adb: refuses anything that is not an emulator serial.
need_emu() { case "${1:-}" in emulator-[0-9]*) ;; *) die "refusing serial '${1:-}': only emulator-NNNN is allowed";; esac; }
A() { local s=$1; shift; need_emu "$s"; adb -s "$s" "$@"; }

# Running emulator serials (reads the adb server's list; only emulator-* lines are kept).
running() { adb devices 2>/dev/null | awk '$1 ~ /^emulator-[0-9]+$/ {print $1}'; }
# Console ports claimed by emulator processes that may not have registered with adb yet.
claimed_ports() { ps -axo command | grep -E '[q]emu-system[^ ]* .*-port [0-9]+' | sed -E 's/.* -port ([0-9]+).*/\1/' || true; }

avd_exists() { avdmanager list avd -c 2>/dev/null | grep -qx "$1"; }

cmd_create() {
  for row in "${MATRIX[@]}"; do
    IFS='|' read -r name dev img <<<"$row"
    if avd_exists "$name"; then echo "skip   $name (exists)"; continue; fi
    [ -f "$ANDROID_HOME/$(echo "$img" | tr ';' '/')/package.xml" ] || { echo "MISSING image for $name: $img (sdkmanager --install \"$img\")" >&2; continue; }
    echo "create $name  [$dev, $img]"
    echo no | avdmanager create avd -n "$name" -k "$img" -d "$dev" >/dev/null 2>&1
    local ini="$HOME/.android/avd/$name.avd/config.ini"
    # a bit more RAM / disk, hardware keyboard; keep everything else at the device defaults
    sed -i '' -e '/^hw.ramSize/d' -e '/^disk.dataPartition.size/d' -e '/^hw.keyboard/d' "$ini"
    printf 'hw.ramSize=3072\ndisk.dataPartition.size=6G\nhw.keyboard=yes\n' >> "$ini"
  done
}

cmd_list() {
  echo "AVDs:"; avdmanager list avd -c 2>/dev/null | sed 's/^/  /'
  echo "Running emulators:"
  local any=0 s
  for s in $(running); do any=1; echo "  $s  $(A "$s" emu avd name 2>/dev/null | head -1)"; done
  [ $any = 1 ] || echo "  (none)"
}

cmd_wait() {
  local s=${1:-}; need_emu "$s"
  A "$s" wait-for-device
  local i
  for i in $(seq 1 180); do
    [ "$(A "$s" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && break
    sleep 2
  done
  [ "$(A "$s" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] || die "$s did not finish booting"
  sleep 3   # let launcher settle
  A "$s" shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
}

cmd_boot() {
  local name=${1:-}; shift || true
  [ -n "$name" ] || die "usage: boot <name> [--headless]"
  avd_exists "$name" || die "no such AVD: $name (run: avd.sh create)"
  local headless=()
  [ "${1:-}" = "--headless" ] && headless=(-no-window)
  local used; used=$( { running | sed 's/emulator-//'; claimed_ports; } | sort -u | grep -c . || true)
  [ "$used" -lt "$MAX_RUNNING" ] || die "$used emulators already running (max $MAX_RUNNING); kill one first"
  # pick the first free even console port so the serial is known up front
  local port=5554 taken; taken=$( { running | sed 's/emulator-//'; claimed_ports; } | sort -u)
  while echo "$taken" | grep -qx "$port"; do port=$((port+2)); done
  mkdir -p "$LOG_DIR"
  nohup "$EMU" -avd "$name" -port "$port" -no-snapshot-save -no-boot-anim -gpu host -no-audio \
        ${headless[@]+"${headless[@]}"} > "$LOG_DIR/$name.log" 2>&1 &
  echo "started $name on emulator-$port (log: $LOG_DIR/$name.log)" >&2
  sleep 5
  cmd_wait "emulator-$port"
  echo "emulator-$port"
}

cmd_kill() {
  local s=${1:-}; need_emu "$s"
  A "$s" emu kill >/dev/null 2>&1 || true
  local i
  for i in $(seq 1 30); do running | grep -qx "$s" || { echo "$s stopped"; return; }; sleep 1; done
  die "$s still listed after kill"
}

cmd_shot() {
  local s=${1:-} out=${2:-}; need_emu "$s"; [ -n "$out" ] || die "usage: shot <serial> <out.png>"
  mkdir -p "$(dirname "$out")"
  # multi-display AVDs (fold) print a text warning before the PNG bytes; drop everything before the PNG signature
  A "$s" exec-out screencap -p | python3 -c 'import sys;d=sys.stdin.buffer.read();i=d.find(b"\x89PNG");sys.stdout.buffer.write(d[i:] if i>0 else d)' > "$out"
  echo "$out"
}

cmd_install() {
  local s=${1:-} apk=${2:-}; need_emu "$s"; [ -f "$apk" ] || die "no such apk: $apk"
  A "$s" install -r -t "$apk"
}

cmd_sh() { local s=${1:-}; shift || true; need_emu "$s"; A "$s" shell "$@"; }

c=${1:-}; shift || true
case "$c" in
  create)  cmd_create ;;
  list)    cmd_list ;;
  boot)    cmd_boot "$@" ;;
  wait)    cmd_wait "$@" ;;
  kill)    cmd_kill "$@" ;;
  shot)    cmd_shot "$@" ;;
  install) cmd_install "$@" ;;
  sh)      cmd_sh "$@" ;;
  *) sed -n '2,19p' "$0"; exit 2 ;;
esac
