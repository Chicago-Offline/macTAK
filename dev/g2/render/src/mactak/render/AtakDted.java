package mactak.render;

import com.atakmap.map.elevation.ElevationSource;
import com.atakmap.map.elevation.ElevationSourceManager;
import com.atakmap.map.formats.dted.DtedElevationSource;
import com.atakmap.map.layer.feature.geometry.Envelope;
import com.atakmap.util.Collections2;

import gov.tak.platform.client.dted.Dt2FileWatcher;

import java.io.File;
import java.util.Collections;
import java.util.Set;

/**
 * The ATAK directory's {@code DTED/} as elevation (G4.4a), as 5.5's
 * {@code ElevationMapComponent.onCreate} serves it:
 *
 * <ul>
 * <li>a {@code DtedElevationSource} on {@code <atak>/DTED/}, attached
 * whether or not the directory exists yet ({@code findDtedPaths} gives
 * every mount point's, unchecked). It looks for each cell's file on every
 * query, so a cell imported later answers height queries at once;</li>
 * <li>a "DTED" content-changed dispatcher, attached too, and a
 * {@code Dt2FileWatcher} on the directory, which scans it every 10 s and,
 * when the cells' coverage changes (never on its first scan), fires the
 * dispatcher. That is what tells the terrain renderer to rebuild its tiles
 * over a newly imported cell.</li>
 * </ul>
 *
 * <p>5.5's dispatcher ({@code com.atakmap.android.elev.
 * ElevationContentChangedDispatcher}) is package-private in the app, so
 * {@link ContentChangedDispatcher} is its port. {@link #close} undoes it
 * all, as {@code onDestroyImpl} does, before the process exits: a
 * Java-backed source still attached at exit crashes the C++ static
 * teardown (G2 trap #73).
 */
final class AtakDted implements AutoCloseable {

    /** 5.5's {@code FileSystemUtils.DTED_DIRECTORY}. */
    static final String DIRECTORY = "DTED";

    private final ElevationSource cells;
    private final ContentChangedDispatcher content = new ContentChangedDispatcher(DIRECTORY);
    private final Dt2FileWatcher watcher;
    private volatile int changes;
    private volatile int listenersReached;

    AtakDted(File atakDir) {
        final File dir = new File(atakDir, DIRECTORY);
        cells = DtedElevationSource.create(dir.getAbsolutePath() + File.separator);
        ElevationSourceManager.attach(content);
        ElevationSourceManager.attach(cells);
        watcher = new Dt2FileWatcher(Collections.singletonList(dir));
        watcher.addListener(() -> {
            changes++;
            listenersReached = content.contentChanged();
        });
        // no reason this thread needs to run at anything higher than min priority
        watcher.setPriority(Thread.MIN_PRIORITY);
        // not 5.5's: a daemon, so the watcher's 10 s sleep never holds up the
        // JVM's exit after close
        watcher.setDaemon(true);
        watcher.start();
    }

    /** How many times the watcher has reported the cells changed. */
    int changes() {
        return changes;
    }

    /** How many listeners the last report reached: the terrain renderer's among them once it reads DTED. */
    int listenersReached() {
        return listenersReached;
    }

    @Override
    public void close() {
        watcher.dispose();
        ElevationSourceManager.detach(cells);
        ElevationSourceManager.detach(content);
    }

    /** 5.5's ElevationContentChangedDispatcher: no data, only the event. */
    private static final class ContentChangedDispatcher extends ElevationSource {
        private final String name;
        private final Set<OnContentChangedListener> listeners = Collections2.newIdentityHashSet();

        ContentChangedDispatcher(String name) {
            this.name = name;
        }

        @Override
        public String getName() {
            return name;
        }

        @Override
        public Cursor query(QueryParameters params) {
            return Cursor.EMPTY;
        }

        @Override
        public Envelope getBounds() {
            return new Envelope(0d, 0d, 0d, 0d, 0d, 0d);
        }

        @Override
        public synchronized void addOnContentChangedListener(OnContentChangedListener l) {
            listeners.add(l);
        }

        @Override
        public synchronized void removeOnContentChangedListener(OnContentChangedListener l) {
            listeners.remove(l);
        }

        synchronized int contentChanged() {
            for (OnContentChangedListener l : listeners)
                l.onContentChanged(this);
            return listeners.size();
        }
    }
}
