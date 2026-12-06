#!/usr/bin/env bash
#
# The feature details gate (G4.2c2; dev/g4/NOTES.md §G4.2, c2): a click on
# the map finds the feature under it, as 5.5's
# FeatureDataStoreDeepMapItemQuery hit-tests it (the layers' HitTestControls
# on the GL thread, mactak.render.FeatureHits), and gives its details as
# featureToMapItem fills its map item (FeatureSetRoots.addDetails,
# FeatureMetadata). One ATAK directory with dev/g4/fixtures/
# feature-details.kml in the file overlays' store and a GeoPackage line
# (geopackage-line.geojson) in its own:
#
#   pier      a point with fields: its title, feature set, file, and the
#             Metadata tab's table of every attribute
#   notice    an "html" field with no tags: the field itself, newlines <BR>
#   fence     a line in the file overlays' store
#   gpkg      the GeoPackage's line: its store, no file (5.5's
#             Utils.getSourceFile has none for it)
#   hit-order a second GeoPackage's line (imported last, so drawn on top)
#             crossing it: 5.5 asks every GeoPackage and sorts the hits by
#             MapItem.ZORDER_HITTEST_COMPARATOR, equal z-orders by the
#             newest map item. A click where only the second line is makes
#             its map item first (cross-only); a click on the crossing then
#             makes the first line's, newer, which wins (crossing)
#   nothing   a click on empty ground finds nothing
#
# The clicks run once every store's hits at these points have stopped
# changing (RenderSmoke.settleHits; dev/g4/NOTES.md, trap 2).
#
# And what the Metadata tab gets for a request under file:///android_asset/
# (5.5's shouldInterceptRequest, EngineBridge.metadataEntry):
#
#   big-entry  a KMZ's 5 MB entry, read whole (deflated: takkernel's
#              ZipVirtualFile stream of a stored entry ends at 16384
#              bytes, in 5.5 too)
#   plain-kml  a plain KML's file isn't a zip: none (the web view loads the
#              app's own asset)
#   no-entry   an entry the KMZ hasn't: none
#
# usage: feature-details.sh [OUT-DIR]
# needs: what dev/g2/render/run.sh needs (make build-angle, make gdal-java),
#        ogr2ogr and zip
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g4/test
ROOT="$(cd "$HERE/../../.." && pwd)"
OUT="${1:-$ROOT/dev/g2/build/feature-details}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/feature-details.XXXXXX")"
LOG="$WORK/log"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT" "$WORK/atak/overlays"

A="$WORK/atak"
F="$A/overlays/feature-details.kml"
cp "$ROOT/dev/g4/fixtures/feature-details.kml" "$F"
ogr2ogr -f GPKG -nln geopackage_line "$WORK/line.gpkg" "$ROOT/dev/g4/fixtures/geopackage-line.geojson"
# a line crossing the GeoPackage line at 37.7949,-122.4456, starting 50 m below it
printf '%s' '{"type":"FeatureCollection","features":[{"type":"Feature","properties":{"name":"G4.2c2 cross"},"geometry":{"type":"LineString","coordinates":[[-122.4458,37.7944],[-122.4455,37.79515]]}}]}' > "$WORK/cross.geojson"
ogr2ogr -f GPKG -nln geopackage_cross "$WORK/cross.gpkg" "$WORK/cross.geojson"
# a KMZ whose entry is over the 4 MB macTAK used to cap
mkdir -p "$WORK/kmz/files"
head -c 5242880 /dev/urandom > "$WORK/kmz/files/big.bin"
cp "$F" "$WORK/kmz/doc.kml"
(cd "$WORK/kmz" && zip -q -r "$WORK/big.kmz" doc.kml files)

status=0
set +e
bash "$ROOT/dev/g2/render/run.sh" --size 256x256 --at 37.795,-122.445 --res 2 --atak-dir "$A" \
  --add-overlay "$F" --import-geopackage "$WORK/line.gpkg" --import-geopackage "$WORK/cross.gpkg" \
  --hit-feature 37.7944,-122.4458 --hit-feature 37.7949,-122.4456 \
  --hit-feature 37.7962,-122.4440 --hit-feature 37.7938,-122.4460 --hit-feature 37.7956,-122.4450 \
  --hit-feature 37.7950,-122.4450 --hit-feature 37.7930,-122.4450 \
  --metadata-entry "$WORK/big.kmz" file:///android_asset/files/big.bin \
  --metadata-entry "$F" file:///android_asset/files/big.bin \
  --metadata-entry "$WORK/big.kmz" file:///android_asset/files/none.png \
  --out "$OUT/details.png" > "$LOG" 2>&1
rc=$?
set -e
echo "  details (exit $rc)"
grep -E '^render-smoke: (hit|html|metadata-entry|overlay|geopackage|feature hits|PASS|FAIL)' "$LOG" | sed 's/^/    /' || true
if [[ "$rc" -ne 0 ]]; then
  echo "[feature-details] FAIL: the render exited $rc" >&2
  tail -30 "$LOG" | sed 's/^/    | /' >&2
  status=1
fi

# says LEG TEXT: the log holds TEXT as a whole line
says() {
  if ! grep -qxF "$2" "$LOG"; then
    echo "[feature-details] FAIL: $1 didn't say \"$2\"" >&2
    status=1
  fi
}

TABLE='<html><body><table border="1"><tr><th>Field Name</th><th>Field Value</th></tr>'
says pier "render-smoke: hit 37.7962,-122.444: Pier (overlays) title Pier, set feature-details, file feature-details.kml, editable 1"
says pier "render-smoke: html ${TABLE}<tr><td>depth</td><td>12</td></tr><tr><td>visibility</td><td>-1</td></tr><tr><td>extrude</td><td>0</td></tr><tr><td>tessellate</td><td>-1</td></tr><tr><td>description</td><td>Fishing pier</td></tr><tr><td>Name</td><td>Pier</td></tr></table></body></html>"
says notice "render-smoke: hit 37.7938,-122.446: Notice (overlays) title Notice, set feature-details, file feature-details.kml, editable 1"
says notice "render-smoke: html Closed<BR>till noon"
says fence "render-smoke: hit 37.7956,-122.445: Fence (overlays) title Fence, set feature-details, file feature-details.kml, editable 1"
says gpkg "render-smoke: hit 37.795,-122.445: G4.2b line (geopackage) title G4.2b line, set geopackage_line, file -, editable 1"
says cross-only "render-smoke: hit 37.7944,-122.4458: G4.2c2 cross (geopackage) title G4.2c2 cross, set geopackage_cross, file -, editable 1"
says crossing "render-smoke: hit 37.7949,-122.4456: G4.2b line (geopackage) title G4.2b line, set geopackage_line, file -, editable 1"
says nothing "render-smoke: hit 37.793,-122.445: none"
says big-entry "render-smoke: metadata-entry big.kmz file:///android_asset/files/big.bin: 5242880 bytes"
says plain-kml "render-smoke: metadata-entry feature-details.kml file:///android_asset/files/big.bin: none"
says no-entry "render-smoke: metadata-entry big.kmz file:///android_asset/files/none.png: none"

if [[ "$status" -eq 0 ]]; then
  echo "[feature-details] PASS: a click finds the feature under it in either store, with 5.5's title, feature set, file and Metadata HTML; GeoPackage hits in 5.5's hit order; empty ground finds nothing; the Metadata tab reads a KMZ's entry whole, and nothing from a plain KML"
fi
exit "$status"
