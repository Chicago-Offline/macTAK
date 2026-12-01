package mactak.headless;

import java.io.File;
import java.io.FileFilter;
import java.io.IOException;

import com.atakmap.coremap.filesystem.FileSystemUtils;
import com.atakmap.coremap.io.IOProviderFactory;
import com.atakmap.io.ZipVirtualFile;
import com.atakmap.map.layer.feature.FeatureDataSourceContentFactory;

/**
 * 5.5's zipped providers (G4.2a): {@code ShapefileSpatialDb}'s
 * {@code ZIPPED_SHP_DATA_SOURCE} ("shp-zipped") and {@code GMLSpatialDb}'s
 * {@code ZIPPED_GML_DATA_SOURCE} ("gml-zipped"). Each opens a .zip as a
 * directory ({@code ZipVirtualFile}) and gives its .shp or .gml files to
 * OGR. The engine's OGR open reads a path holding ".zip" through
 * /vsizip/.
 *
 * <p>{@code WktMapComponent.initComponents} registers these two only;
 * {@code GeoJSONSpatialDb}'s "geojson-zipped" is never registered in 5.5,
 * so a zipped GeoJSON doesn't parse there, and doesn't here.</p>
 *
 * <p>An app class in 5.5; here the overlay store (mactak.render.OverlayStore)
 * registers them, and {@code atak-headless --layer} too, so the
 * no-network canary opens zipped imports the same way.</p>
 */
public final class ZippedFeatureDataSource extends RecursiveFeatureDataSource {

    public static final ZippedFeatureDataSource ZIPPED_SHP_DATA_SOURCE =
            new ZippedFeatureDataSource("shp-zipped", ".shp");
    public static final ZippedFeatureDataSource ZIPPED_GML_DATA_SOURCE =
            new ZippedFeatureDataSource("gml-zipped", ".gml");

    /**
     * WktMapComponent.initComponents' registrations, at the default
     * priority. The factory ignores a provider it already has.
     */
    public static void register() {
        FeatureDataSourceContentFactory.register(ZIPPED_SHP_DATA_SOURCE);
        FeatureDataSourceContentFactory.register(ZIPPED_GML_DATA_SOURCE);
    }

    private ZippedFeatureDataSource(String name, final String extension) {
        // SHP_FILTER and GML_FILTER: directories, and names ending so (case
        // and all, as 5.5's endsWith is)
        super(name, "ogr", new FileFilter() {
            @Override
            public boolean accept(File f) {
                return IOProviderFactory.isDirectory(f) || f.getName().endsWith(extension);
            }
        });
    }

    @Override
    public Content parse(File file) throws IOException {
        if (!(file instanceof ZipVirtualFile)) {
            do {
                // check if it is a zip file
                if (FileSystemUtils.isZipPath(file)) {
                    try {
                        // to to create, if we fail, we'll drop through to return null
                        file = new ZipVirtualFile(file);
                        break;
                    } catch (Throwable ignored) {
                    }
                    return null;
                }
            } while (false);
        }
        return super.parse(file);
    }
}
