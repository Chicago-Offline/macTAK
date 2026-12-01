#!/usr/bin/env bash
#
# The feature rows gate (G4.2c1; dev/g4/NOTES.md §G4.2, c1): a File
# Overlays row opens onto its folders and features
# (FeatureSetHierarchyListItem.getChildAt, mactak.render.FeatureSetRoots),
# the lists' search finds features (FeatureDataStoreHierarchyListItem.find),
# and a feature row's eye and delete reach the store and keep across a
# relaunch. One KML with three lines in nested folders
# (dev/g4/fixtures/overlay-folders.kml), on one ATAK directory:
#
#   tree      the rows, opened all the way down: OGR's LIBKML driver makes a
#             layer per folder, named by the folder alone, so "Roads" and
#             "Trails" are both root rows (as in 5.5), each opening onto its
#             features by name
#   search    "trail" finds Blue trail; one letter, "r", is a prefix
#             ("r%"): Red road and not Green path; "zzz" finds nothing
#   hide      Red road's eye: its pixels go, Blue trail's stay
#   relaunch  the store keeps Red road hidden, and its row says so
#   delete    Green path leaves the store: its pixels go
#   after     relaunched, it stays gone, from the map and the rows
#
# Each pixel check must fail when there is nothing to see: the hidden check
# when the feature hidden is another one, the deleted check when the name
# deleted isn't in the store.
#
# usage: feature-rows.sh [OUT-DIR]
# needs: what dev/g2/render/run.sh needs (make build-angle, make gdal-java)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g4/test
ROOT="$(cd "$HERE/../../.." && pwd)"
OUT="${1:-$ROOT/dev/g2/build/feature-rows}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/feature-rows.XXXXXX")"
LOG="$WORK/log"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"

AT="37.795,-122.445"
RED="37.7956,-122.4460,37.7956,-122.4440"
BLUE="37.7950,-122.4460,37.7950,-122.4440"
GREEN="37.7944,-122.4460,37.7944,-122.4440"

render() { bash "$ROOT/dev/g2/render/run.sh" --size 256x256 --at "$AT" --res 2 "$@" > "$LOG" 2>&1; }
show() { grep -E '^render-smoke: (tree|found|hid|deleted|overlay|expect|PASS|FAIL)' "$LOG" | sed 's/^/    /' || true; }

# an ATAK directory with the fixture in overlays/; prints its path
atak_dir() {
  local d="$WORK/$1"
  mkdir -p "$d/overlays"
  cp "$ROOT/dev/g4/fixtures/overlay-folders.kml" "$d/overlays/"
  printf '%s\n' "$d"
}

status=0
# leg NAME WANT ATAK-DIR ARGS... : render with --atak-dir; WANT 0 must pass, 1 must fail
leg() {
  local name="$1" want="$2" dir="$3" rc
  shift 3
  set +e
  render --atak-dir "$dir" --out "$OUT/$name.png" "$@"
  rc=$?
  set -e
  echo "  $name (exit $rc)"
  show
  if [[ "$want" -eq 0 && "$rc" -ne 0 ]]; then
    echo "[feature-rows] FAIL: $name exited $rc" >&2
    tail -30 "$LOG" | sed 's/^/    | /' >&2
    status=1
  elif [[ "$want" -ne 0 && "$rc" -eq 0 ]]; then
    echo "[feature-rows] FAIL: $name passed, but its check has nothing to see" >&2
    status=1
  fi
}

# says LEG TEXT: the last leg's log holds TEXT as a whole line
says() {
  if ! grep -qxF "$2" "$LOG"; then
    echo "[feature-rows] FAIL: $1 didn't say \"$2\"" >&2
    status=1
  fi
}

# holds LEG TEXT: a line of the last leg's log holds TEXT
holds() {
  if ! grep -qF "$2" "$LOG"; then
    echo "[feature-rows] FAIL: $1 didn't say \"$2\"" >&2
    status=1
  fi
}

# doesnt LEG TEXT: the last leg's log has no line holding TEXT
doesnt() {
  if grep -qF "$2" "$LOG"; then
    echo "[feature-rows] FAIL: $1 still says \"$2\"" >&2
    status=1
  fi
}

A="$(atak_dir rows)"
F="$A/overlays/overlay-folders.kml"
T="render-smoke: tree overlay-folders.kml:"

leg tree 0 "$A" --add-overlay "$F" --print-tree "$F" \
  --find-features trail --find-features r --find-features zzz \
  --expect-run "$RED,ff0000,30,100,96" --expect-run "$BLUE,0000ff,30,100,96"
says tree "$T folder Roads shown 1/1"
says tree "$T   feature Red road shown shape"
says tree "$T folder Trails shown 2/2"
says tree "$T   feature Blue trail shown shape"
says tree "$T   feature Green path shown shape"
says search 'render-smoke: found "trail": Blue trail'
says search 'render-smoke: found "r": Red road'
says search 'render-smoke: found "zzz": none'

# a feature's eye: Red road goes, Blue trail stays; the store keeps it
leg hide 0 "$A" --expect-run "$RED,ff0000,30,100,96" --hide-feature "Red road" \
  --expect-hidden-overlay-run "$RED,ff0000,0,5,96" --expect-hidden-overlay-run "$BLUE,0000ff,30,100,96"
holds hide "render-smoke: hid feature Red road ("
leg relaunch 0 "$A" --print-tree "$F" --expect-run "$RED,ff0000,0,5,96" --expect-run "$BLUE,0000ff,30,100,96"
says relaunch "$T   feature Red road hidden shape"

# a feature's delete: Green path leaves the store, and stays gone
leg delete 0 "$A" --expect-run "$GREEN,00ff00,30,100,96" --delete-feature "Green path" \
  --expect-removed-run "$GREEN,00ff00,0,5,96" --expect-removed-run "$BLUE,0000ff,30,100,96"
leg after-delete 0 "$A" --print-tree "$F" --expect-run "$GREEN,00ff00,0,5,96" --expect-run "$BLUE,0000ff,30,100,96"
says after-delete "$T folder Trails shown 1/1"
doesnt after-delete "Green path"

# the checks must fail with nothing to see: another feature hidden, a name
# that isn't in the store deleted
B="$(atak_dir controls)"
G="$B/overlays/overlay-folders.kml"
leg hide-other 1 "$B" --add-overlay "$G" --hide-feature "Blue trail" --expect-hidden-overlay-run "$RED,ff0000,0,5,96"
leg delete-missing 1 "$B" --delete-feature "No such path" --expect-removed-run "$GREEN,00ff00,0,5,96"

if [[ "$status" -eq 0 ]]; then
  echo "[feature-rows] PASS: rows open onto their features, the search finds them by name, a feature's eye and delete reach the store and last a relaunch; the checks fail with nothing to see"
fi
exit "$status"
