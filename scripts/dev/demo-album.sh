#!/bin/bash
# Demo album (all AI-generated, no real photos or people) for emulator testing.
#
#   demo-album.sh push <emulator-NNNN>     push album to /sdcard/DCIM/Demo/ (file times kept), rescan MediaStore, verify dates
#   demo-album.sh clear <emulator-NNNN>    delete /sdcard/DCIM/Demo/ and rescan
#   demo-album.sh verify <emulator-NNNN>   check MediaStore DATE_TAKEN matches the date in each file name
#
# The album lives in <repo>/.work/demo_album/album (built by .work/demo_album/build_album.py, not in git).
# Only emulator-* serials are accepted; the real phone is never touched.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ALBUM="$HERE/../../.work/demo_album/album"
DEST=/sdcard/DCIM/Demo

die() { echo "demo-album.sh: $*" >&2; exit 1; }
cmd=${1:-}; S=${2:-}
case "$S" in emulator-[0-9]*) ;; *) sed -n '2,8p' "$0"; die "serial must be emulator-NNNN (got '${S}')";; esac
A() { adb -s "$S" "$@"; }

scan() {
  A shell content call --uri content://media/external/file --method scan_volume --arg external_primary >/dev/null 2>&1 || true
  # fallback for older images / belt and braces: scan each file
  for f in $(A shell ls "$DEST" 2>/dev/null | tr -d '\r'); do
    A shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d "file://$DEST/$f" >/dev/null 2>&1 || true
  done
  sleep 3
}

verify() {
  # rows: _display_name=IMG_20261208_101500.jpg, datetaken=<ms>; compared as a date in the device's own timezone
  local bad=0 n=0 line name dt exp got tz
  tz=$(A shell getprop persist.sys.timezone | tr -d '\r')
  while IFS= read -r line; do
    name=$(echo "$line" | sed -n 's/.*_display_name=\([^,]*\),.*/\1/p'); dt=$(echo "$line" | sed -n 's/.*datetaken=\([0-9]*\).*/\1/p')
    [ -n "$name" ] || continue
    n=$((n+1)); exp=$(echo "$name" | sed -E 's/^(IMG|VID)_([0-9]{4})([0-9]{2})([0-9]{2})_.*/\2-\3-\4/')
    got=$([ -n "$dt" ] && TZ="${tz:-UTC}" date -r $((dt/1000)) +%Y-%m-%d || echo none)
    [ "$got" = "$exp" ] || { bad=$((bad+1)); echo "  MISMATCH $name expected $exp got $got"; }
  done < <( for k in images video; do
      A shell "content query --uri content://media/external/$k/media --projection _display_name:datetaken --where \"_data LIKE '%/DCIM/Demo/%'\"" 2>/dev/null
    done | tr -d '\r' | grep '^Row' )
  echo "verify: $n rows in MediaStore, $bad with wrong date (device tz=$tz)"
  [ "$n" -gt 0 ] && [ "$bad" = 0 ]
}

case "$cmd" in
  push)
    [ -d "$ALBUM" ] && ls "$ALBUM"/*.jpg >/dev/null 2>&1 || die "album not built: $ALBUM"
    A shell mkdir -p "$DEST"
    A push "$ALBUM/." "$DEST/" | tail -1
    scan; verify ;;
  clear) A shell rm -rf "$DEST"; scan; echo cleared ;;
  verify) verify ;;
  *) sed -n '2,8p' "$0"; exit 2 ;;
esac
