package android.database.sqlite;

import android.database.SQLException;

/**
 * macOS runtime for {@code android.database.sqlite.SQLiteException}, which
 * {@code DatabaseImpl} throws around every failed native call
 * ({@code new SQLiteException().initCause(t)}) and {@code SQLiteOpenHelper},
 * {@code OpenHelperDatabase} and {@code SpatialCalculator} throw by name
 * (issue #295). With the transplant's stub, each of those became a
 * {@code RuntimeException("Stub!")} that no engine {@code catch} matched.
 * Android's class adds nothing to {@link SQLException} but its name.
 */
public class SQLiteException extends SQLException {
    private static final long serialVersionUID = 1L;

    public SQLiteException() {
    }

    public SQLiteException(String error) {
        super(error);
    }

    public SQLiteException(String error, Throwable cause) {
        super(error, cause);
    }
}
