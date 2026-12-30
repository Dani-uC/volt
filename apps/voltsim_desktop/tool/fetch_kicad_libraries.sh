#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DEST_DIR="$APP_DIR/libraries/kicad"
REF="${KICAD_LIB_REF:-master}"
WITH_3D=false

for arg in "$@"; do
  case "$arg" in
    --with-3d) WITH_3D=true ;;
    *) echo "Unknown option: $arg" >&2; exit 1 ;;
  esac
done

mkdir -p "$DEST_DIR"

fetch_repo() {
  local name="$1"
  local url="$2"
  local target="$DEST_DIR/$name"

  echo "==> Fetching $name ($REF)..."
  rm -rf "$target"
  git clone --depth 1 --branch "$REF" "$url" "$target"

  local sha
  sha="$(git -C "$target" rev-parse HEAD)"
  rm -rf "$target/.git"

  if [[ ! -f "$target/LICENSE.md" ]]; then
    echo "ERROR: Expected $target/LICENSE.md not found!" >&2
    exit 1
  fi

  echo "$name: $url (ref=$REF, commit=$sha)" >> "$DEST_DIR/UPSTREAM_VERSION.txt.tmp"
}

rm -f "$DEST_DIR/UPSTREAM_VERSION.txt.tmp"
echo "Official KiCad Component Libraries (Unmodified)" > "$DEST_DIR/UPSTREAM_VERSION.txt.tmp"
echo "Fetched: $(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$DEST_DIR/UPSTREAM_VERSION.txt.tmp"

fetch_repo "kicad-symbols" "https://gitlab.com/kicad/libraries/kicad-symbols.git"
fetch_repo "kicad-footprints" "https://gitlab.com/kicad/libraries/kicad-footprints.git"

if [[ "$WITH_3D" == true ]]; then
  fetch_repo "kicad-packages3D" "https://gitlab.com/kicad/libraries/kicad-packages3D.git"
fi

mv "$DEST_DIR/UPSTREAM_VERSION.txt.tmp" "$DEST_DIR/UPSTREAM_VERSION.txt"
echo "Done. Libraries placed in: $DEST_DIR"
