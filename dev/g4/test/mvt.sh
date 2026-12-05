#!/usr/bin/env bash
#
# The MVT gate (G4.4b; dev/g4/NOTES.md §G4.4b as built): the MVT resolvers'
# check, the engine's FeatureDataSourceContentFactory.parse(file, "MVT")
# (EngineBridge.featureContentParses), answers as it does in ATAK 5.5.
#
#   5.5      the engine as the app sets it up: no "MVT" provider is
#            registered, in 5.5 or here, so a vector MBTiles doesn't parse
#            and neither MVT resolver matches it
#   control  the same run with the engine's own MvtFeatureDataSource
#            registered first (RenderSmoke --register-mvt, which 5.5 never
#            does): the fixture parses, so the "no" above isn't a bad file,
#            while an MBTiles whose metadata says raster, a DRW, an empty
#            file and a missing one still don't
#
# The fixture, mvt-line.mbtiles, is made by dev/g4/fixtures/mvt/make-mvt.sh.
#
# usage: mvt.sh [OUT-DIR]
# needs: what dev/g2/render/run.sh needs (make build-angle, make gdal-java),
#        and sqlite3
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g4/test
ROOT="$(cd "$HERE/../../.." && pwd)"
FIX="$ROOT/dev/g4/fixtures"
OUT="${1:-$ROOT/dev/g2/build/mvt}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mvt.XXXXXX")"
LOG="$WORK/log"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"

status=0
fail() {
  echo "[mvt] FAIL: $*" >&2
  status=1
}

# the odd files: the fixture with its metadata saying raster, an empty file
cp "$FIX/mvt-line.mbtiles" "$WORK/raster.mbtiles"
sqlite3 "$WORK/raster.mbtiles" "update metadata set value = 'png' where name = 'format'"
: > "$WORK/empty.mbtiles"

PARSES=(
  --feature-parses "$FIX/mvt-line.mbtiles" MVT
  --feature-parses "$WORK/raster.mbtiles" MVT
  --feature-parses "$FIX/falconview-line.drw" MVT
  --feature-parses "$WORK/empty.mbtiles" MVT
  --feature-parses "$WORK/missing.mbtiles" MVT
)

# leg NAME ARGS...: one run with ARGS, its log kept beside the others
leg() {
  local name="$1" rc atak="$WORK/$1/atak"
  shift
  mkdir -p "$atak"
  set +e
  bash "$ROOT/dev/g2/render/run.sh" --size 256x256 --atak-dir "$atak" --settle 500 "$@" \
    --out "$OUT/$name.png" > "$LOG" 2>&1
  rc=$?
  set -e
  cp "$LOG" "$OUT/$name.log"
  echo "  $name (exit $rc)"
  grep -E '^render-smoke: (feature-parses|registered|PASS|FAIL)' "$LOG" | sed 's/^/    /' || true
  if [[ "$rc" -ne 0 ]]; then
    fail "$name exited $rc"
    tail -30 "$LOG" | sed 's/^/    | /' >&2
  fi
}

# says LEG LINE: the last leg's log has LINE
says() {
  grep -qxF "render-smoke: $2" "$LOG" || fail "$1: no \"$2\""
}

leg 5.5 "${PARSES[@]}"
grep -q '^render-smoke: registered' "$LOG" && fail "5.5: the MVT provider was registered"
says 5.5 "feature-parses mvt-line.mbtiles MVT: no"
says 5.5 "feature-parses raster.mbtiles MVT: no"

leg control --register-mvt "${PARSES[@]}"
says control "registered MvtFeatureDataSource (5.5 doesn't)"
says control "feature-parses mvt-line.mbtiles MVT: yes"
says control "feature-parses raster.mbtiles MVT: no"
says control "feature-parses falconview-line.drw MVT: no"
says control "feature-parses empty.mbtiles MVT: no"
says control "feature-parses missing.mbtiles MVT: no"

if [[ "$status" -eq 0 ]]; then
  echo "[mvt] PASS: as in 5.5, the engine doesn't parse a vector MBTiles as MVT (no provider is registered); with the engine's MVT provider registered it does, and still refuses raster, DRW, empty and missing files"
fi
exit "$status"
