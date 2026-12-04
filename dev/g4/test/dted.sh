#!/usr/bin/env bash
#
# The DTED gate (G4.4a; dev/g4/NOTES.md §G4.4a as built): the ATAK
# directory's DTED/ is elevation, as 5.5's ElevationMapComponent serves it
# (mactak.render.AtakDted), with G2's DTED level 1 cell (make-dem.sh's
# tilted plane: 550 m above sea level at 37.79N 122.45W):
#
#   launch  the cell is in DTED/w123/n37.dt1 at start: the height there,
#           and the terrain drawn under three rays
#   live    the map runs and settles without it, then the cell lands in
#           DTED/ as an import puts it: the DTED watcher reports it on a
#           later scan, and the terrain is rebuilt over it. Without the
#           watcher's content-changed event the terrain stays flat at 0 m
#           and this leg fails (A/B, NOTES)
#   none    no cell: the height check must fail
#
# The resolvers that put cells there (ImportDTEDResolver, zipped DTED and
# DTEDZCallback) are DTEDResolverTests'.
#
# usage: dted.sh [OUT-DIR]
# needs: what dev/g2/render/run.sh needs, and the cell
#        (dev/g2/fixtures/make-dem.sh, run here when it is missing)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g4/test
ROOT="$(cd "$HERE/../../.." && pwd)"
CELL="$ROOT/dev/g2/build/fixtures/dted/w123/n37.dt1"
OUT="${1:-$ROOT/dev/g2/build/dted}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/dted.XXXXXX")"
LOG="$WORK/log"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"
[[ -f "$CELL" ]] || bash "$ROOT/dev/g2/fixtures/make-dem.sh" > /dev/null

HEIGHT="37.79,-122.45,550,msl"
render() {
  bash "$ROOT/dev/g2/render/run.sh" --size 256x256 --at 37.79,-122.45 --res 20 --tilt 45 "$@" > "$LOG" 2>&1
}
show() { grep -E '^render-smoke: (height|terrain|DTED|PASS|FAIL)' "$LOG" | sed 's/^/    /' || true; }

status=0
# leg NAME WANT ARGS... : render a fresh ATAK directory with ARGS; WANT 0
# must pass, 1 must fail
leg() {
  local name="$1" want="$2" rc atak="$WORK/$1"
  shift 2
  mkdir -p "$atak"
  if [[ "$name" == launch ]]; then
    mkdir -p "$atak/DTED/w123"
    cp "$CELL" "$atak/DTED/w123/n37.dt1"
  fi
  set +e
  render --atak-dir "$atak" "$@" --out "$OUT/$name.png"
  rc=$?
  set -e
  echo "  $name (exit $rc)"
  show
  cp "$LOG" "$OUT/$name.log"
  if [[ "$want" -eq 0 && "$rc" -ne 0 ]]; then
    echo "[dted] FAIL: $name exited $rc" >&2
    tail -30 "$LOG" | sed 's/^/    | /' >&2
    status=1
  elif [[ "$want" -ne 0 && "$rc" -eq 0 ]]; then
    echo "[dted] FAIL: $name passed, but its check has nothing to see" >&2
    status=1
  fi
}

leg launch 0 --expect-terrain --expect-height "$HEIGHT"
leg live 0 --add-dted "$CELL" w123/n37.dt1 --expect-terrain --expect-height "$HEIGHT"
if ! grep -q '^render-smoke: DTED watcher reported [1-9]' "$OUT/live.log"; then
  echo "[dted] FAIL: live: the DTED watcher didn't report the new cell" >&2
  status=1
fi
leg none 1 --expect-height "$HEIGHT"
if ! grep -q '^render-smoke: height .*: FAIL' "$OUT/none.log"; then
  echo "[dted] FAIL: none: with no cell, the height check didn't say FAIL" >&2
  status=1
fi

if [[ "$status" -eq 0 ]]; then
  echo "[dted] PASS: DTED/ answers heights and draws terrain at launch and after a cell lands while the map runs; with no cell the check fails"
fi
exit "$status"
