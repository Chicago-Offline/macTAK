#!/usr/bin/env bash
#
# android.database stand-in canary (SqliteExceptionSelfTest, issue #295): a
# SQL error through the engine's DatabaseImpl must arrive as
# android.database.sqlite.SQLiteException with the native failure as its
# cause, and be caught by the engine's own `catch (SQLException e)`. With the
# android-port transplant's stub it arrived as RuntimeException("Stub!"), so
# the engine's recovery paths (DefaultIOProvider's corrupt-database handling,
# Databases' table-info skip, ...) never ran on the desktop.
# Needs the engine's natives (a real sqlite behind DatabaseImpl); no GL.
#
# Needs what dev/g2/render/run.sh needs (ANGLE-linked engine, JDK 21).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <repo>/dev/g2/render/test

# Build environment: sets DIST OUT JDK CP GDAL_JAVA, compiles if stale.
# shellcheck source-path=SCRIPTDIR source=../env.sh
source "$HERE/../env.sh"

"$JDK/bin/java" \
  -classpath "$OUT:$CP" \
  -Djava.library.path="$DIST:$GDAL_JAVA" \
  -Djava.awt.headless=true \
  -Dorg.slf4j.simpleLogger.defaultLogLevel="${MACTAK_LOG_LEVEL:-warn}" \
  mactak.render.SqliteExceptionSelfTest \
  "$DIST/libtakengine.dylib" \
  "$DIST/libtakenginejni.dylib"
