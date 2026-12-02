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
#   kmz-icon  a KMZ's own icon is read for its row (zip://KMZ!/ENTRY);
#             an entry the KMZ doesn't hold can't be
#   http-icon an icon over the web loads through the map's bitmap loader
#             (User-Agent TAK), a missing one doesn't, a Google Earth one
#             comes from 5.5's seeded cache; relaunched with the server
#             gone, the fetched one still loads from the cache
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
says tree "$T   feature Red road shown shape icon android.resource://com.atakmap.app.civ/polyline"
says tree "$T folder Trails shown 2/2"
says tree "$T   feature Blue trail shown shape icon android.resource://com.atakmap.app.civ/polyline"
says tree "$T   feature Green path shown shape icon android.resource://com.atakmap.app.civ/polyline"
says search 'render-smoke: found "trail": Blue trail'
says search 'render-smoke: found "r": Red road'
says search 'render-smoke: found "zzz": none'

# a feature's eye: Red road goes, Blue trail stays; the store keeps it
leg hide 0 "$A" --expect-run "$RED,ff0000,30,100,96" --hide-feature "Red road" \
  --expect-hidden-overlay-run "$RED,ff0000,0,5,96" --expect-hidden-overlay-run "$BLUE,0000ff,30,100,96"
holds hide "render-smoke: hid feature Red road ("
leg relaunch 0 "$A" --print-tree "$F" --expect-run "$RED,ff0000,0,5,96" --expect-run "$BLUE,0000ff,30,100,96"
says relaunch "$T   feature Red road hidden shape icon android.resource://com.atakmap.app.civ/polyline"

# a feature's delete: Green path leaves the store, and stays gone
leg delete 0 "$A" --expect-run "$GREEN,00ff00,30,100,96" --delete-feature "Green path" \
  --expect-removed-run "$GREEN,00ff00,0,5,96" --expect-removed-run "$BLUE,0000ff,30,100,96"
leg after-delete 0 "$A" --print-tree "$F" --expect-run "$GREEN,00ff00,0,5,96" --expect-run "$BLUE,0000ff,30,100,96"
says after-delete "$T folder Trails shown 1/1"
doesnt after-delete "Green path"

# a KMZ's own icon (zip://KMZ!/files/red.png), read for its row as 5.5's
# bitmap loader reads it (EngineBridge.zipEntry); a missing entry isn't
K="$WORK/kmz"
mkdir -p "$K/build/files" "$K/atak/overlays"
python3 - "$K/build/files/red.png" <<'PY'
import struct, sys, zlib
def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
raw = b''.join(b'\x00' + b'\xff\x00\x00\xff' * 16 for _ in range(16))
open(sys.argv[1], 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 16, 16, 8, 6, 0, 0, 0))
                             + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))
PY
kml() {
  printf '<kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>icons</name>'
  printf '<Style id="s"><IconStyle><Icon><href>%s</href></Icon></IconStyle></Style>' "$1"
  printf '<Placemark><name>Pin</name><styleUrl>#s</styleUrl><Point><coordinates>-122.445,37.795,0</coordinates></Point></Placemark>'
  printf '</Document></kml>\n'
}
kml files/red.png > "$K/build/doc.kml"
(cd "$K/build" && zip -q -r "$K/atak/overlays/icons.kmz" doc.kml files)
kml files/gone.png > "$K/build/doc.kml"
(cd "$K/build" && zip -q -r "$K/atak/overlays/missing.kmz" doc.kml files)
leg kmz-icon 0 "$K/atak" --add-overlay "$K/atak/overlays/icons.kmz" --add-overlay "$K/atak/overlays/missing.kmz" \
  --print-tree "$K/atak/overlays/icons.kmz" --print-tree "$K/atak/overlays/missing.kmz"
holds kmz-icon "icons.kmz!/files/red.png (16x16)"
holds kmz-icon "missing.kmz!/files/gone.png (unreadable)"

# icons over the web (ATAKUtilities.setIcon's http case, through the map's
# bitmap loader): one from a loopback server, fetched with "User-Agent: TAK"
# and kept in Databases/iconcache.sqlite, so a relaunch with the server gone
# still has it; one the server doesn't have; and one of Google Earth's from
# 5.5's seeded cache (32x32 there, 64x64 on Google's server), never fetched
R="$WORK/remote"
mkdir -p "$R/www" "$R/atak/overlays"
cp "$K/build/files/red.png" "$R/www/red.png"
python3 -I - "$R/www" "$R/port" "$R/hits" <<'PY' &
import http.server, sys
root, port_file, hits = sys.argv[1:]
class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k): super().__init__(*a, directory=root, **k)
    def do_GET(self):
        with open(hits, "a") as f: f.write("%s %s\n" % (self.path, self.headers.get("User-Agent")))
        super().do_GET()
    def log_message(self, *a): pass
s = http.server.HTTPServer(("127.0.0.1", 0), Handler)
open(port_file + ".tmp", "w").write(str(s.server_address[1])); __import__("os").rename(port_file + ".tmp", port_file)
s.serve_forever()
PY
SERVER=$!
for _ in $(seq 50); do [[ -s "$R/port" ]] && break; sleep 0.1; done
PORT="$(cat "$R/port")"
GE="http://maps.google.com/mapfiles/kml/paddle/blu-blank.png"
{
  printf '<kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>remote</name>'
  i=0
  for href in "http://127.0.0.1:$PORT/red.png" "http://127.0.0.1:$PORT/gone.png" "$GE"; do
    i=$((i + 1))
    printf '<Style id="s%d"><IconStyle><Icon><href>%s</href></Icon></IconStyle></Style>' "$i" "$href"
    printf '<Placemark><name>Pin %d</name><styleUrl>#s%d</styleUrl><Point><coordinates>-122.445,37.795,0</coordinates></Point></Placemark>' "$i" "$i"
  done
  printf '</Document></kml>\n'
} > "$R/atak/overlays/remote.kml"
leg http-icon 0 "$R/atak" --add-overlay "$R/atak/overlays/remote.kml" --print-tree "$R/atak/overlays/remote.kml"
holds http-icon "127.0.0.1:$PORT/red.png (16x16)"
holds http-icon "127.0.0.1:$PORT/gone.png (unreadable)"
holds http-icon "$GE (32x32)"
if ! grep -qxF "/red.png TAK" "$R/hits"; then
  echo "[feature-rows] FAIL: http-icon: no \"GET /red.png\" with User-Agent TAK; the server saw: $(tr '\n' ';' < "$R/hits")" >&2
  status=1
fi
kill "$SERVER"
wait "$SERVER" 2>/dev/null || true
leg http-icon-cached 0 "$R/atak" --print-tree "$R/atak/overlays/remote.kml"
holds http-icon-cached "127.0.0.1:$PORT/red.png (16x16)"

# the checks must fail with nothing to see: another feature hidden, a name
# that isn't in the store deleted
B="$(atak_dir controls)"
G="$B/overlays/overlay-folders.kml"
leg hide-other 1 "$B" --add-overlay "$G" --hide-feature "Blue trail" --expect-hidden-overlay-run "$RED,ff0000,0,5,96"
leg delete-missing 1 "$B" --delete-feature "No such path" --expect-removed-run "$GREEN,00ff00,0,5,96"

if [[ "$status" -eq 0 ]]; then
  echo "[feature-rows] PASS: rows open onto their features with their icons (KMZ and web), the search finds them by name, a feature's eye and delete reach the store and last a relaunch; the checks fail with nothing to see"
fi
exit "$status"
