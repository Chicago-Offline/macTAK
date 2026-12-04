package mactak.render;

import android.database.SQLException;
import android.database.sqlite.SQLiteException;

import com.atakmap.database.CursorIface;
import com.atakmap.database.DatabaseIface;
import com.atakmap.database.impl.DatabaseImpl;

import java.io.File;
import java.nio.file.Files;

/**
 * Assertions for the {@code android.database} stand-ins (issue #295), run by
 * {@code dev/g2/render/test/sqlite-exception.sh}. The engine's
 * {@code DatabaseImpl} wraps every failed native call in
 * {@code new SQLiteException().initCause(t)}; with the android-port
 * transplant's stub, that constructor threw {@code RuntimeException("Stub!")}
 * instead, so no engine {@code catch (SQLiteException e)} ever matched. A SQL
 * error through {@code DatabaseImpl} must now arrive as the exception the
 * engine throws, with the native failure as its cause.
 *
 * <p>Needs the engine's natives (a real sqlite behind {@code DatabaseImpl});
 * no GL. Exit: 0 PASS, 1 FAIL.
 */
public final class SqliteExceptionSelfTest {

    private static int failures = 0;

    private SqliteExceptionSelfTest() { }

    private static void check(boolean cond, String what) {
        System.out.println((cond ? "PASS: " : "FAIL: ") + what);
        if (!cond) failures++;
    }

    /** The error the engine's catch blocks are written for: an SQLiteException carrying the native failure. */
    private static void checkEngineError(Throwable caught, String what) {
        check(caught instanceof SQLiteException,
                what + " throws SQLiteException (got " + caught.getClass().getName()
                        + (caught.getMessage() == null ? "" : ": " + caught.getMessage()) + ")");
        check(caught.getCause() != null, what + " keeps the native failure as its cause");
    }

    private static Throwable failingQuery(DatabaseIface db) {
        try (CursorIface cursor = db.query("SELECT 1 FROM no_such_table", null)) {
            cursor.moveToNext();
            return null;
        } catch (Throwable t) {
            return t;
        }
    }

    private static Throwable failingExecute(DatabaseIface db) {
        try {
            db.execute("THIS IS NOT SQL", null);
            return null;
        } catch (Throwable t) {
            return t;
        }
    }

    /** The engine's own idiom (DefaultIOProvider, Databases, GeoPackage): catch by the Android name. */
    private static boolean caughtBySqlExceptionClause(DatabaseIface db) {
        try {
            db.execute("THIS IS NOT SQL", null);
            return false;
        } catch (SQLException e) {
            return true;
        } catch (RuntimeException e) {
            return false;
        }
    }

    public static void main(String[] args) throws Exception {
        for (String lib : args) System.load(lib);

        final File dbFile = Files.createTempFile("sqlite-exception", ".sqlite").toFile();
        if (!dbFile.delete()) throw new IllegalStateException("cannot clear " + dbFile);
        DatabaseIface db = null;
        try {
            db = DatabaseImpl.openOrCreate(dbFile.getAbsolutePath());
            if (db == null) throw new IllegalStateException("DatabaseImpl.openOrCreate failed for " + dbFile);

            final Throwable fromQuery = failingQuery(db);
            check(fromQuery != null, "query of a missing table fails");
            if (fromQuery != null) checkEngineError(fromQuery, "DatabaseImpl.query");

            final Throwable fromExecute = failingExecute(db);
            check(fromExecute != null, "execute of malformed SQL fails");
            if (fromExecute != null) checkEngineError(fromExecute, "DatabaseImpl.execute");

            check(caughtBySqlExceptionClause(db), "catch (SQLException e) catches DatabaseImpl's error");
        } finally {
            if (db != null) db.close();
            dbFile.delete();
        }

        System.out.println(failures == 0 ? "sqlite-exception: PASS" : "sqlite-exception: FAIL (" + failures + ")");
        System.exit(failures == 0 ? 0 : 1);
    }
}
