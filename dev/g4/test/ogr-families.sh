#!/usr/bin/env bash
#
# The OGR overlay families' gate (G4.2a; dev/g4/NOTES.md §G4.2, a): one
# line, overlay-line.kml's, in each format family 5.5 imports through OGR,
# parsed into the file overlays' store (mactak.render.OverlayStore) with the
# provider hint its content source gives, must draw:
#
#   GeoJSON   overlay-line.geojson            ogr         red (OGR_STYLE)
#   GML       overlay-line.gml                ogr         red (OGR_STYLE)
#   GML zip   the GML zipped                  gml-zipped  red
#   SHP       ogr2ogr from the GeoJSON        ogr         red (an OGR_STYLE field)
#   SHP zip   the shapefile's files zipped    shp-zipped  red
#   GPX       overlay-line.gpx                ogr         blue (the engine's default)
#   KMZ       overlay-line.kml as doc.kml     ogr         red (its KML style)
#
# The check must fail when there is nothing to see: on an empty store, and
# for the zipped GML given to plain "ogr", which can't open it (the GML
# driver takes .gml paths only), so it is "gml-zipped" that draws it.
#
# usage: ogr-families.sh [OUT-DIR]
# needs: what dev/g2/render/run.sh needs (make build-angle, make gdal-java),
#        ogr2ogr and zip
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g4/test
ROOT="$(cd "$HERE/../../.." && pwd)"
FIX="$ROOT/dev/g4/fixtures"
OUT="${1:-$ROOT/dev/g2/build/ogr-families}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ogr-families.XXXXXX")"
LOG="$WORK/log"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"

AT="37.795,-122.445"
LINE="37.7950,-122.4460,37.7950,-122.4440"
RED="$LINE,ff0000,80,100,64"
BLUE="$LINE,0000ff,80,100,64"

render() { bash "$ROOT/dev/g2/render/run.sh" --size 256x256 --at "$AT" --res 2 "$@" > "$LOG" 2>&1; }
show() { grep -E '^render-smoke: (overlay|expect|PASS|FAIL)' "$LOG" | sed 's/^/    /' || true; }

# overlays DIR: an ATAK directory's overlays/, made; prints its path
overlays() {
  mkdir -p "$WORK/$1/overlays"
  printf '%s\n' "$WORK/$1/overlays"
}

# the generated members: a shapefile with an OGR_STYLE field, its zip, the
# zipped GML and the KMZ
SRC="$WORK/src"
mkdir -p "$SRC/shp"
ogr2ogr -f 'ESRI Shapefile' "$SRC/shp/overlay-line.shp" "$FIX/overlay-line.geojson"
(cd "$SRC/shp" && zip -q ../overlay-line-shp.zip overlay-line.*)
(cd "$FIX" && zip -q "$SRC/overlay-line-gml.zip" overlay-line.gml)
mkdir -p "$SRC/kmz"
cp "$FIX/overlay-line.kml" "$SRC/kmz/doc.kml"
(cd "$SRC/kmz" && zip -q ../overlay-line.kmz doc.kml)

status=0
# leg NAME WANT SPEC FILE... : copy FILE(s) into a fresh overlays/, add the
# first with its hint (FILE,HINT), render; WANT 0 must pass, 1 must fail
leg() {
  local name="$1" want="$2" spec="$3" hint="$4" rc dir first=""
  shift 4
  dir="$(overlays "$name")"
  for f in "$@"; do
    cp "$f" "$dir/"
    [[ -n "$first" ]] || first="$dir/$(basename "$f")"
  done
  set +e
  if [[ -n "$hint" ]]; then
    render --atak-dir "$(dirname "$dir")" --add-overlay "$first,$hint" --expect-run "$spec" --out "$OUT/$name.png"
  else
    render --atak-dir "$(dirname "$dir")" --settle 1500 --expect-run "$spec" --out "$OUT/$name.png"
  fi
  rc=$?
  set -e
  echo "  $name (exit $rc)"
  show
  if [[ "$want" -eq 0 && "$rc" -ne 0 ]]; then
    echo "[ogr-families] FAIL: $name exited $rc" >&2
    tail -30 "$LOG" | sed 's/^/    | /' >&2
    status=1
  elif [[ "$want" -ne 0 && "$rc" -eq 0 ]]; then
    echo "[ogr-families] FAIL: $name passed, but its check has nothing to see" >&2
    status=1
  fi
}

leg geojson 0 "$RED" ogr "$FIX/overlay-line.geojson"
leg gml 0 "$RED" ogr "$FIX/overlay-line.gml"
leg gml-zip 0 "$RED" gml-zipped "$SRC/overlay-line-gml.zip"
leg shp 0 "$RED" ogr "$SRC/shp/overlay-line.shp" "$SRC/shp/overlay-line.shx" "$SRC/shp/overlay-line.dbf" \
  "$SRC/shp/overlay-line.prj"
leg shp-zip 0 "$RED" shp-zipped "$SRC/overlay-line-shp.zip"
leg gpx 0 "$BLUE" ogr "$FIX/overlay-line.gpx"
leg kmz 0 "$RED" ogr "$SRC/overlay-line.kmz"
if [[ -e "$WORK/gml/overlays/overlay-line.gfs" ]]; then
  echo "[ogr-families] FAIL: the GML driver wrote a .gfs beside the GML" >&2
  status=1
fi

# the zipped GML without its provider: nothing to draw
leg gml-zip-as-ogr 1 "$RED" ogr "$SRC/overlay-line-gml.zip"

# nothing added: the check must fail
leg empty 1 "$RED" ""
if ! grep -qF '#ff0000 +/-64, want 80-100%: FAIL' "$LOG"; then
  echo "[ogr-families] FAIL: with nothing added, the check didn't say FAIL" >&2
  status=1
fi

if [[ "$status" -eq 0 ]]; then
  echo "[ogr-families] PASS: GeoJSON, GML and its zip, SHP and its zip, GPX and KMZ draw from the store; the check fails with nothing to see"
fi
exit "$status"
