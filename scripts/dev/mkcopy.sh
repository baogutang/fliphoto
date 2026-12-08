#!/bin/bash
# Create a per-task working copy of the project: scripts/dev/mkcopy.sh <letter>
# APFS clones, so it costs almost no disk. Build output is not copied.
set -euo pipefail
ROOT="${FP_ROOT:-$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
name="${1:?letter}"
dst="$ROOT/.work/$name"
[ -e "$dst" ] && { echo "exists: $dst"; exit 1; }
mkdir -p "$dst"
for p in app build.gradle.kts settings.gradle.kts gradle.properties local.properties gradle gradlew gradlew.bat \
    docs DESIGN.md README.md THIRD_PARTY.md LICENSE .gitignore branding scripts; do
  [ -e "$ROOT/$p" ] && cp -Rc "$ROOT/$p" "$dst/"
done
rm -rf "$dst/app/build"
mkdir -p "$dst/.s" "$dst/.shots"
echo "created $dst"
