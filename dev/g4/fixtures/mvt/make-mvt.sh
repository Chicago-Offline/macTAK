#!/usr/bin/env bash
#
# Writes G4.4b's fixture, dev/g4/fixtures/mvt-line.mbtiles: a vector
# MBTiles (metadata format "pbf") of overlay-line.geojson's red line, as one
# layer "line" at zooms 10 to 14, with GDAL's MBTiles driver. The file is
# checked in; run this only to change it. GDAL 3.13.3 writes the same bytes
# on every run.
#
# usage: make-mvt.sh
# needs: ogr2ogr with the MBTiles and MVT drivers (Homebrew's gdal)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g4/fixtures/mvt
FIX="$(cd "$HERE/.." && pwd)"
OUT="$FIX/mvt-line.mbtiles"

rm -f "$OUT"
ogr2ogr -f MBTILES "$OUT" "$FIX/overlay-line.geojson" \
  -dsco MINZOOM=10 -dsco MAXZOOM=14 -dsco NAME=mvt-line -nln line
echo "make-mvt: wrote $OUT"
