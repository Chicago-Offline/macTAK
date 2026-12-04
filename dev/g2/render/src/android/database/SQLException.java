package android.database;

/**
 * macOS runtime for {@code android.database.SQLException}, the base of the
 * engine's SQLite errors (issue #295). The android-port transplant's copy
 * throws {@code RuntimeException("Stub!")} from every constructor, so an
 * engine {@code catch (SQLException e)} never saw the error it was written
 * for. Android's class is an unchecked exception with these three
 * constructors and nothing else.
 */
public class SQLException extends RuntimeException {
    private static final long serialVersionUID = 1L;

    public SQLException() {
    }

    public SQLException(String error) {
        super(error);
    }

    public SQLException(String error, Throwable cause) {
        super(error, cause);
    }
}
