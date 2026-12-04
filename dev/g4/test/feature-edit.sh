#!/usr/bin/env bash
#
# The style editor gate (G4.2c3; dev/g4/NOTES.md §G4.2, c3): 5.5's
# FeatureEditDetailsView, its changes written to the file overlays' store
# by its update thread (mactak.render.FeatureEdits, through RenderSmoke's
# --edit as the app opens it), drawn, and kept across a relaunch. One KML
# (dev/g4/fixtures/feature-edit.kml) on one ATAK directory:
#
#   open       each editor's state as setRequests leaves it: which controls
#              show, the colour button's colour (the last shown control's),
#              the thickness and opacity bars
#   colour     Blue trail's colour (a feature, setItem): it turns cyan,
#              Green path stays green
#   relaunch   the store keeps it
#   thickness  the Roads row's edit button, Line Thickness to Thick: Red
#              road widens (2 px is too thin for a check along it)
#   row        the Trails row's edit button, a colour: both its lines change,
#              Red road doesn't (a folder with a feature set of its own edits
#              only that set, as 5.5's does)
#   yard       Yard's colour keeps its fill's opacity (ColorModifier), then
#              Opacity full makes the fill solid
#   icon       Pin's image to 5.5's hostile drawable, then to a Spot Map
#              one, a selector with no bitmap: the engine's dot instead
#   type       Multi-Select's Edit Features on the KML list: every feature
#              takes the colour
#   after      relaunched, it all stays
#   gone       a row that isn't there doesn't open (isClear)
#
# Each pixel check must fail when there is nothing to see (on a fresh copy,
# so the store under test isn't touched): the colour on the wrong feature,
# the thickness at Thin, the opacity unchanged.
#
# usage: feature-edit.sh [OUT-DIR]
# needs: what dev/g2/render/run.sh needs (make build-angle, make gdal-java)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g4/test
ROOT="$(cd "$HERE/../../.." && pwd)"
OUT="${1:-$ROOT/dev/g2/build/feature-edit}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/feature-edit.XXXXXX")"
LOG="$WORK/log"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"

AT="37.7948,-122.445"
DRAWABLE="android.resource://com.atakmap.app.civ"
# the lines, east-west
RED="37.7956,-122.4460,37.7956,-122.4440"
BLUE="37.7950,-122.4460,37.7950,-122.4440"
GREEN="37.7944,-122.4460,37.7944,-122.4440"
# across Red road, north-south: a 2 px line covers little of it
ACROSS="37.79570,-122.4450,37.79550,-122.4450"
# inside Yard, east-west; under Pin's icon, north-south
YARD="37.7935,-122.4455,37.7935,-122.4445"
PIN="37.79624,-122.4450,37.79610,-122.4450"

render() { bash "$ROOT/dev/g2/render/run.sh" --size 256x256 --at "$AT" --res 2 "$@" > "$LOG" 2>&1; }
show() { grep -E '^render-smoke: (edit|expect|PASS|FAIL)' "$LOG" | sed 's/^/    /' || true; }

# an ATAK directory with the fixture in overlays/; prints its path
atak_dir() {
  local d="$WORK/$1"
  mkdir -p "$d/overlays"
  cp "$ROOT/dev/g4/fixtures/feature-edit.kml" "$d/overlays/"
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
    echo "[feature-edit] FAIL: $name exited $rc" >&2
    tail -30 "$LOG" | sed 's/^/    | /' >&2
    status=1
  elif [[ "$want" -ne 0 && "$rc" -eq 0 ]]; then
    echo "[feature-edit] FAIL: $name passed, but its check has nothing to see" >&2
    status=1
  fi
}

# says LEG TEXT: the last leg's log holds TEXT as a whole line
says() {
  if ! grep -qxF "$2" "$LOG"; then
    echo "[feature-edit] FAIL: $1 didn't say \"$2\"" >&2
    status=1
  fi
}

A="$(atak_dir edit)"
F="$A/overlays/feature-edit.kml"
E="render-smoke: edit"

# what each editor opens on, before anything changes
leg open 0 "$A" --add-overlay "$F" \
  --expect-run "$ACROSS,ff0000,0,20,96" --expect-run "$YARD,808080,90,100,40" --expect-run "$PIN,ff8080,0,5,40" \
  --edit feature "Blue trail" color ff00ffff \
  --expect-edited-run "$BLUE,00ffff,30,100,96" --expect-edited-run "$GREEN,00ff00,30,100,96"
says open "$E Blue trail: flags 2 button ff0000ff icon - thickness 70 opacity 255 palette ff0000ff"
says colour "$E Blue trail color ff00ffff: flags 2 button ff00ffff icon - thickness 70 opacity 255 palette ff00ffff"
leg relaunch 0 "$A" --expect-run "$BLUE,00ffff,30,100,96" --expect-run "$GREEN,00ff00,30,100,96"

# the Roads row's edit button: its own feature set, Red road
leg thickness 0 "$A" --edit row "$F:Roads" thickness 100 --expect-edited-run "$ACROSS,ff0000,35,100,96"
says thickness "$E feature-edit.kml:Roads: flags 2 button ffff0000 icon - thickness 10 opacity 255 palette ffff0000"
says thickness "$E feature-edit.kml:Roads thickness 100: flags 2 button ffff0000 icon - thickness 100 opacity 255 palette ffff0000"
# the Trails row's: both its lines (the last one's colour opens), not Red
# road (purple: the check's sentinel is magenta)
leg row 0 "$A" --edit row "$F:Trails" color ff8000ff \
  --expect-edited-run "$BLUE,8000ff,30,100,96" --expect-edited-run "$GREEN,8000ff,30,100,96" \
  --expect-edited-run "$RED,ff0000,30,100,96"
says row "$E feature-edit.kml:Trails: flags 2 button ff00ff00 icon - thickness 70 opacity 255 palette ff00ff00"

# Yard: a colour keeps the fill's half opacity; then the fill goes solid
leg yard-colour 0 "$A" --edit feature Yard color ffffff00 --expect-edited-run "$YARD,808000,90,100,40"
says yard-colour "$E Yard: flags 6 button 80ffffff icon - thickness 10 opacity 128 palette 80ffffff"
leg yard-opacity 0 "$A" --edit feature Yard opacity 255 --expect-edited-run "$YARD,ffff00,90,100,40"
says yard-opacity "$E Yard opacity 255: flags 6 button 80ffff00 icon - thickness 10 opacity 255 palette ffffff00"

# Pin's image: 5.5's hostile drawable; a Spot Map selector has no bitmap
leg icon 0 "$A" --edit feature Pin icon "$DRAWABLE/hostile" --expect-edited-run "$PIN,ff8080,30,100,40"
says icon "$E Pin icon $DRAWABLE/hostile: flags 1 button ffffffff icon $DRAWABLE/hostile thickness 0 opacity 255 palette ffffffff"
leg spot 0 "$A" --edit feature Pin icon "$DRAWABLE/enter_location_spot_red" \
  --expect-edited-run "$PIN,ff8080,0,5,40" --expect-edited-run "$PIN,ffffff,10,100,40"

# Multi-Select's Edit Features on the KML list: every feature
leg type 0 "$A" --edit type kml color ffff7700 \
  --expect-edited-run "$RED,ff7700,30,100,96" --expect-edited-run "$BLUE,ff7700,30,100,96" \
  --expect-edited-run "$GREEN,ff7700,30,100,96" --expect-edited-run "$YARD,ff7700,90,100,40"
leg after 0 "$A" --expect-run "$RED,ff7700,30,100,96" --expect-run "$ACROSS,ff7700,35,100,96" \
  --expect-run "$GREEN,ff7700,30,100,96" --expect-run "$YARD,ff7700,90,100,40" --expect-run "$PIN,ff8080,0,5,40"

# a row that isn't there: the editor doesn't open
leg gone 1 "$A" --edit row "$F:Nowhere" color ff00ff00
says gone "$E feature-edit.kml:Nowhere: can't open"

# the checks see nothing without the change they look for (a fresh copy each)
leg wrong-feature 1 "$(atak_dir wrong)" --add-overlay "$(atak_dir wrong)/overlays/feature-edit.kml" \
  --edit feature "Green path" color ff00ffff --expect-edited-run "$BLUE,00ffff,30,100,96"
leg thin 1 "$(atak_dir thin)" --add-overlay "$(atak_dir thin)/overlays/feature-edit.kml" \
  --edit row "$(atak_dir thin)/overlays/feature-edit.kml:Roads" thickness 0 --expect-edited-run "$ACROSS,ff0000,35,100,96"
leg opaque 1 "$(atak_dir opaque)" --add-overlay "$(atak_dir opaque)/overlays/feature-edit.kml" \
  --edit feature Yard opacity 128 --expect-edited-run "$YARD,ffffff,90,100,40"

if [[ "$status" -eq 0 ]]; then
  echo "[feature-edit] PASS: the style editor opens as 5.5's does; a feature's, a row's and the KML list's colour, a row's thickness, a fill's opacity and a point's image reach the store and the map, and keep across a relaunch; a gone row doesn't open; each check fails with nothing to see"
fi
exit "$status"
