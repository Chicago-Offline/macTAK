#!/usr/bin/env bash
#
# The FalconView gate (G4.3; dev/g4/NOTES.md §G4.3): 5.5's
# FalconViewFeatureDataSource parses a DRW and an LPT into the file
# overlays' store (mactak.render.OverlayStore) with the "falconview" hint,
# and they draw:
#
#   DRW  falconview-line.drw    a red polyline (colour 249), 8 px, and a
#                               square filled solid blue (252)
#   LPT  falconview-points.lpt  a red star (asset://lpticons/lpt_redstar.png)
#                               and 5.5's default icon, "blue local", for a
#                               point with no icon name
#
# The resolvers' check, an Access table with a row (EngineBridge.
# msAccessHasRows), answers yes for each fixture's own table and no, without
# crashing, for the other table, a .drw that isn't an Access file (a CAD
# drawing has that extension too), an empty file and a missing one.
#
# The pixel checks must fail when there is nothing to see: on an empty
# store, and for the DRW given to "ogr", which can't open it.
#
# The fixtures are made by dev/g4/fixtures/falconview/make-falconview.sh.
#
# usage: falconview.sh [OUT-DIR]
# needs: what dev/g2/render/run.sh needs (make build-angle, make gdal-java)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g4/test
ROOT="$(cd "$HERE/../../.." && pwd)"
FIX="$ROOT/dev/g4/fixtures"
OUT="${1:-$ROOT/dev/g2/build/falconview}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/falconview.XXXXXX")"
LOG="$WORK/log"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"

DRW_AT="37.7945,-122.445"
RED_LINE="37.7950,-122.4460,37.7950,-122.4440,ff0000,80,100,64"
BLUE_FILL="37.7938,-122.4450,0000ff"
LPT_AT="37.7944,-122.445"
RED_STAR="37.7950,-122.4450,ff0000"
BLUE_LOCAL="37.7938,-122.4450,0000ff"

render() { bash "$ROOT/dev/g2/render/run.sh" --size 256x256 "$@" > "$LOG" 2>&1; }
show() { grep -E '^render-smoke: (overlay|expect|access-rows|PASS|FAIL)' "$LOG" | sed 's/^/    /' || true; }

status=0
fail() {
  echo "[falconview] FAIL: $*" >&2
  status=1
}

# leg NAME WANT FILE HINT ARGS... : FILE (if any) copied into a fresh
# overlays/ and added with HINT, then rendered with ARGS; WANT 0 must pass,
# 1 must fail
leg() {
  local name="$1" want="$2" file="$3" hint="$4" rc atak="$WORK/$1/atak"
  shift 4
  mkdir -p "$atak/overlays"
  local add=()
  if [[ -n "$file" ]]; then
    cp "$file" "$atak/overlays/"
    add=(--add-overlay "$atak/overlays/$(basename "$file"),$hint")
  else
    add=(--settle 1500)
  fi
  set +e
  render --atak-dir "$atak" "${add[@]}" "$@" --out "$OUT/$name.png"
  rc=$?
  set -e
  echo "  $name (exit $rc)"
  show
  if [[ "$want" -eq 0 && "$rc" -ne 0 ]]; then
    fail "$name exited $rc"
    tail -30 "$LOG" | sed 's/^/    | /' >&2
  elif [[ "$want" -ne 0 && "$rc" -eq 0 ]]; then
    fail "$name passed, but its check has nothing to see"
  fi
}

# says WHAT LINE: the last leg's log has LINE
says() {
  grep -qxF "render-smoke: $2" "$LOG" || fail "$1: no \"$2\""
}

# the resolvers' check's odd files
printf 'not an Access database\n' > "$WORK/cad.drw"
: > "$WORK/empty.drw"

leg drw 0 "$FIX/falconview-line.drw" falconview --at "$DRW_AT" --res 2 \
  --expect-run "$RED_LINE" --expect "$BLUE_FILL" \
  --access-rows "$FIX/falconview-line.drw" Main --access-rows "$FIX/falconview-line.drw" Points \
  --access-rows "$WORK/cad.drw" Main --access-rows "$WORK/empty.drw" Main \
  --access-rows "$WORK/missing.drw" Main
grep -q 'falconview-line.drw shown 2/2 items' "$LOG" || fail "drw: the store doesn't hold the DRW's two shapes"
says drw "access-rows falconview-line.drw Main: yes"
says drw "access-rows falconview-line.drw Points: no"
says drw "access-rows cad.drw Main: no"
says drw "access-rows empty.drw Main: no"
says drw "access-rows missing.drw Main: no"

leg lpt 0 "$FIX/falconview-points.lpt" falconview --at "$LPT_AT" --res 1 \
  --expect "$RED_STAR" --expect "$BLUE_LOCAL" \
  --access-rows "$FIX/falconview-points.lpt" Points
grep -q 'falconview-points.lpt shown 2/2 items' "$LOG" || fail "lpt: the store doesn't hold the LPT's two points"
says lpt "access-rows falconview-points.lpt Points: yes"

# the DRW without its provider: OGR can't open it, nothing to draw
leg drw-as-ogr 1 "$FIX/falconview-line.drw" ogr --at "$DRW_AT" --res 2 --expect-run "$RED_LINE"

# nothing added: the checks must fail
leg empty 1 "" "" --at "$LPT_AT" --res 1 --expect "$RED_STAR"
grep -qF 'want #ff0000: FAIL' "$LOG" || fail "with nothing added, the check didn't say FAIL"

if [[ "$status" -eq 0 ]]; then
  echo "[falconview] PASS: a DRW's line and filled square and an LPT's icons draw from the store; the Access check answers for each table and file; the checks fail with nothing to see"
fi
exit "$status"
