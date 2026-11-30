#!/usr/bin/env bash
#
# The file overlays' store gate (G4.1a; dev/g4/NOTES.md §G4.1, a): 5.5's
# one feature store (Databases/spatial2.sqlite under the ATAK directory,
# mactak.render.OverlayStore) takes a file while the map runs, keeps it
# across a relaunch, and lets it go. Three launches on one ATAK directory:
#
#   1. a red KML line (dev/g4/fixtures/overlay-line.kml, in overlays/ as an
#      import leaves it) is added after the first frame: its pixels appear;
#   2. relaunched: the store still draws it; it is removed: its pixels go;
#   3. relaunched again: it stays gone.
#
# Then the File Overlays eye (G4.1c), on a second ATAK directory:
#
#   4. the line is added and hidden: its pixels go;
#   5. relaunched: the store keeps it hidden; it is shown: its pixels come
#      back.
#
# The checks must fail when there is nothing to see: launch 1's check on an
# empty store (nothing added), launch 2's removed check when the file
# removed isn't the one in the store, and launch 4's hidden check when the
# file hidden isn't the one in the store.
#
# usage: overlay-store.sh [OUT.png]
# needs: what dev/g2/render/run.sh needs (make build-angle, make gdal-java)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g4/test
ROOT="$(cd "$HERE/../../.." && pwd)"
OUT="${1:-$ROOT/dev/g2/build/render-overlay-store.png}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/overlay-store.XXXXXX")"
LOG="$WORK/log"
trap 'rm -rf "$WORK"' EXIT

AT="37.795,-122.445"
LINE="37.7950,-122.4460,37.7950,-122.4440"
shown=(--expect-run "$LINE,ff0000,80,100,64")
gone="$LINE,ff0000,0,5,64"

# an ATAK directory with the fixture in overlays/; prints its path
atak_dir() {
  local d="$WORK/$1"
  mkdir -p "$d/overlays"
  cp "$ROOT/dev/g4/fixtures/overlay-line.kml" "$d/overlays/"
  printf '%s\n' "$d"
}

render() { bash "$ROOT/dev/g2/render/run.sh" --size 256x256 --at "$AT" --res 2 "$@" > "$LOG" 2>&1; }
show() { grep -E '^render-smoke: (overlay|expect|PASS|FAIL)' "$LOG" | sed 's/^/    /' || true; }

status=0
# run NAME WANT ARGS...: render; WANT 0 must pass, 1 must fail
run() {
  local name="$1" want="$2" rc
  shift 2
  set +e
  render "$@"
  rc=$?
  set -e
  echo "  $name (exit $rc)"
  show
  if [[ "$want" -eq 0 && "$rc" -ne 0 ]]; then
    echo "[overlay-store] FAIL: $name exited $rc" >&2
    tail -30 "$LOG" | sed 's/^/    | /' >&2
    status=1
  elif [[ "$want" -ne 0 && "$rc" -eq 0 ]]; then
    echo "[overlay-store] FAIL: $name passed, but its checks have nothing to see" >&2
    status=1
  fi
}

DIR="$(atak_dir store)"
FILE="$DIR/overlays/overlay-line.kml"
run "1. added while the map runs" 0 --atak-dir "$DIR" --add-overlay "$FILE" "${shown[@]}" --out "$OUT"
run "2. kept across a relaunch, then removed" 0 --atak-dir "$DIR" --remove-overlay "$FILE" "${shown[@]}" \
  --expect-removed-run "$gone"
run "3. still gone after another relaunch" 0 --atak-dir "$DIR" --settle 1500 --expect-run "$gone"
if ! grep -qF 'render-smoke: overlay store holds nothing' "$LOG"; then
  echo "[overlay-store] FAIL: the removed file is still in the store after a relaunch" >&2
  status=1
fi

# the File Overlays eye: hidden, kept hidden across a relaunch, shown again
EYE="$(atak_dir eye)"
EYEFILE="$EYE/overlays/overlay-line.kml"
run "4. added, then hidden" 0 --atak-dir "$EYE" --add-overlay "$EYEFILE" "${shown[@]}" \
  --hide-overlay "$EYEFILE" --expect-hidden-overlay-run "$gone"
run "5. still hidden after a relaunch, then shown" 0 --atak-dir "$EYE" --settle 1500 --expect-run "$gone" \
  --show-overlay "$EYEFILE" --expect-hidden-overlay-run "${shown[1]}"
if ! grep -qF 'rows overlay-line.kml: overlay-line hidden' "$LOG"; then
  echo "[overlay-store] FAIL: the store didn't list the hidden file as hidden after a relaunch" >&2
  status=1
fi

# nothing added: the shown check must fail
run "an empty store must fail the shown check" 1 --atak-dir "$(atak_dir empty)" --settle 1500 "${shown[@]}"
if ! grep -qF '#ff0000 +/-64, want 80-100%: FAIL' "$LOG"; then
  echo "[overlay-store] FAIL: with nothing added, the shown check didn't say FAIL" >&2
  status=1
fi

# the wrong file removed: the line stays, so the removed check must fail
OTHER="$(atak_dir other)"
run "an add for the wrong-remove leg" 0 --atak-dir "$OTHER" --add-overlay "$OTHER/overlays/overlay-line.kml" "${shown[@]}"
run "removing another file must fail the removed check" 1 --atak-dir "$OTHER" \
  --remove-overlay "$OTHER/overlays/not-there.kml" "${shown[@]}" --expect-removed-run "$gone"
if ! grep -qF '#ff0000 +/-64, want 0-5%: FAIL' "$LOG"; then
  echo "[overlay-store] FAIL: with the line still in the store, the removed check didn't say FAIL" >&2
  status=1
fi

# the wrong file hidden: the line stays, so the hidden check must fail
SEEN="$(atak_dir seen)"
run "hiding another file must fail the hidden check" 1 --atak-dir "$SEEN" \
  --add-overlay "$SEEN/overlays/overlay-line.kml" "${shown[@]}" \
  --hide-overlay "$SEEN/overlays/not-there.kml" --expect-hidden-overlay-run "$gone"
if ! grep -qF "an overlay's pixels don't match its visibility" "$LOG"; then
  echo "[overlay-store] FAIL: with the line still shown, the hidden check didn't say FAIL" >&2
  status=1
fi

if [[ "$status" -eq 0 ]]; then
  echo "[overlay-store] PASS: an overlay added at run time draws, survives a relaunch, and goes when removed; hidden, it stays hidden across a relaunch and shows again; the checks fail with nothing to see"
fi
exit "$status"
