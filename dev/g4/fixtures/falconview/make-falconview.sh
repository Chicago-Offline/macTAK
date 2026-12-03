#!/usr/bin/env bash
#
# Writes G4.3's FalconView fixtures, dev/g4/fixtures/falconview-line.drw and
# falconview-points.lpt, with MakeFalconView.java over Jackcess (Apache-2.0;
# mdbtools reads Access files but can't write them). The files are checked
# in; run this only to change them. The jars come from Maven Central, pinned
# by SHA-256, into a cache outside the repo.
#
# usage: make-falconview.sh
# needs: curl, a JDK 21 (JAVA_HOME, or the java on PATH)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g4/fixtures/falconview
OUT="$(cd "$HERE/.." && pwd)"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/mactak/jackcess"
MAVEN="https://repo1.maven.org/maven2"
JAVA_BIN="${JAVA_HOME:+$JAVA_HOME/bin/}"

# path sha256
JARS=(
  "com/healthmarketscience/jackcess/jackcess/4.0.5/jackcess-4.0.5.jar 909289f4c955378449685bd3e8468837dd751bd8d9338bf830ae1741c6a4afb2"
  "org/apache/commons/commons-lang3/3.10/commons-lang3-3.10.jar 28968ae55fff465494083aeba856f8824c34902329882bf61e77246a91e25aa9"
  "commons-logging/commons-logging/1.2/commons-logging-1.2.jar daddea1ea0be0f56978ab3006b8ac92834afeefbd9b7e4e6316fca57df0fa636"
)

mkdir -p "$CACHE"
CP=""
for entry in "${JARS[@]}"; do
  path="${entry% *}"
  want="${entry#* }"
  jar="$CACHE/$(basename "$path")"
  [[ -f "$jar" ]] || curl -sSfL -o "$jar" "$MAVEN/$path"
  got="$(shasum -a 256 "$jar" | cut -d' ' -f1)"
  if [[ "$got" != "$want" ]]; then
    echo "make-falconview: $(basename "$jar") has SHA-256 $got, want $want" >&2
    rm -f "$jar"
    exit 1
  fi
  CP="${CP:+$CP:}$jar"
done

BUILD="$(mktemp -d "${TMPDIR:-/tmp}/make-falconview.XXXXXX")"
trap 'rm -rf "$BUILD"' EXIT
"${JAVA_BIN}javac" --release 21 -encoding UTF-8 -classpath "$CP" -d "$BUILD" "$HERE/MakeFalconView.java"
"${JAVA_BIN}java" -classpath "$BUILD:$CP" MakeFalconView "$OUT"
echo "make-falconview: wrote $OUT/falconview-line.drw and $OUT/falconview-points.lpt"
