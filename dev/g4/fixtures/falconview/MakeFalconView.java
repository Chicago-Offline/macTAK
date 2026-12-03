import com.healthmarketscience.jackcess.ColumnBuilder;
import com.healthmarketscience.jackcess.DataType;
import com.healthmarketscience.jackcess.Database;
import com.healthmarketscience.jackcess.DatabaseBuilder;
import com.healthmarketscience.jackcess.Table;
import com.healthmarketscience.jackcess.TableBuilder;

import java.io.File;
import java.io.IOException;

/**
 * Writes G4.3's FalconView fixtures (dev/g4/NOTES.md §Fixtures): one DRW and
 * one LPT, Access (Jet 4) databases laid out as 5.5's
 * FalconViewFeatureDataSource reads them. No public sample with a known
 * licence was found, and mdbtools can't write Access files, so macTAK makes
 * its own with Jackcess (owner, 2026-12-02).
 *
 * <p>5.5 reads both tables by column position, never by name:
 * <ul>
 * <li>DRW, table {@code Main}: 0 the item number (one item is one shape,
 * its rows in order), 1 the row's data type, 2 its data. A shape opens with
 * a type-1 row whose data starts with the shape type ("01" polyline), then
 * its colour (12), label (24) and points (3 move-to, 4 line-to) rows.</li>
 * <li>LPT, table {@code Points}: 0 the id (the feature's name),
 * 1 the description, 2 latitude, 3 longitude, 4 elevation, 13 the icon name
 * ("redstar" is asset://lpticons/lpt_redstar.png; empty is "blue local").
 * Columns 5 to 12 aren't read; they are here so the icon is column 13.</li>
 * </ul>
 *
 * <p>usage: java MakeFalconView OUT-DIR (writes falconview-line.drw and
 * falconview-points.lpt; run by make-falconview.sh)
 */
public final class MakeFalconView {

    // DataType (FalconViewFeatureDataSource.cpp)
    private static final int TYPE = 1;
    private static final int MOVE_TO = 3;
    private static final int LINE_TO = 4;
    private static final int COLOR = 12;
    private static final int LABEL = 24;

    // getRgbColorFromColorData's indices
    private static final String RED = "249";
    private static final String BLUE = "252";
    private static final String BLACK = "000";

    private MakeFalconView() { }

    public static void main(String[] args) throws IOException {
        if (args.length != 1) throw new IllegalArgumentException("usage: MakeFalconView OUT-DIR");
        final File out = new File(args[0]);
        writeDrw(new File(out, "falconview-line.drw"));
        writeLpt(new File(out, "falconview-points.lpt"));
    }

    /**
     * Two shapes: an open red polyline, 8 px, along overlay-line.kml's line,
     * and a closed square south of it, outlined black and filled solid blue.
     */
    private static void writeDrw(File file) throws IOException {
        try (Database db = create(file)) {
            final Table main = new TableBuilder("Main")
                .addColumn(new ColumnBuilder("ItemNum", DataType.LONG))
                .addColumn(new ColumnBuilder("DataType", DataType.LONG))
                .addColumn(new ColumnBuilder("Data", DataType.TEXT))
                .toTable(db);
            // polyline header: type "01", width "08", line style "000"
            // (solid), fill "0" (none), line type "1" (simple), two unread
            // characters, closed 'N', label 'N'
            main.addRow(1, TYPE, "0108000010" + "0NN");
            main.addRow(1, COLOR, RED + BLACK);
            main.addRow(1, LABEL, "G4.3 line");
            main.addRow(1, MOVE_TO, "37.79500N 122.44620W");
            main.addRow(1, LINE_TO, "37.79500N 122.44380W");
            // the same header closed, fill "7" (solid)
            main.addRow(2, TYPE, "0104000710" + "0YN");
            main.addRow(2, COLOR, BLACK + BLUE);
            main.addRow(2, LABEL, "G4.3 square");
            main.addRow(2, MOVE_TO, "37.79420N 122.44560W");
            main.addRow(2, LINE_TO, "37.79420N 122.44440W");
            main.addRow(2, LINE_TO, "37.79340N 122.44440W");
            main.addRow(2, LINE_TO, "37.79340N 122.44560W");
        }
    }

    /** Two points: a red star, and one with no icon name (5.5's default). */
    private static void writeLpt(File file) throws IOException {
        try (Database db = create(file)) {
            final TableBuilder points = new TableBuilder("Points")
                .addColumn(new ColumnBuilder("ID", DataType.TEXT))
                .addColumn(new ColumnBuilder("Description", DataType.TEXT))
                .addColumn(new ColumnBuilder("Latitude", DataType.DOUBLE))
                .addColumn(new ColumnBuilder("Longitude", DataType.DOUBLE))
                .addColumn(new ColumnBuilder("Elevation", DataType.LONG));
            for (int i = 5; i <= 12; i++)
                points.addColumn(new ColumnBuilder("Unread" + i, DataType.TEXT));
            points.addColumn(new ColumnBuilder("Icon", DataType.TEXT));
            final Table table = points.toTable(db);
            table.addRow(row("G4.3 red", "a red star", 37.7950, -122.4450, "redstar"));
            table.addRow(row("G4.3 default", "no icon name", 37.7938, -122.4450, ""));
        }
    }

    private static Object[] row(String id, String description, double lat, double lng, String icon) {
        final Object[] row = new Object[14];
        row[0] = id;
        row[1] = description;
        row[2] = lat;
        row[3] = lng;
        row[4] = 0;
        row[13] = icon;
        return row;
    }

    private static Database create(File file) throws IOException {
        if (file.exists() && !file.delete()) throw new IOException("can't replace " + file);
        return DatabaseBuilder.create(Database.FileFormat.V2000, file);
    }
}
