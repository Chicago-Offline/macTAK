# G4 — data and import parity, rung 1

G4 lets the app import files the way ATAK 5.5 does. That covers 5.5's
vector overlays (KML/KMZ, GPX, shapefile, GeoJSON, GML, GeoPackage), its
FalconView DRW and LPT files, MVT tiles, zipped DTED, mission packages,
CoT files and user icon sets, and every other file type 5.5's resolver
list takes, from the four sources 5.5's Import Manager offers. It also
covers 5.5's exporters. **Exit:** from a clean start, the app
imports a fixed set of these files and shows the same overlays, items
and elevation that ATAK 5.5 shows for the same files
(`docs/roadmap.md` G4).

## The plan (proposed 2026-11-29; scope set by the owner: follow ATAK)

Decided before this plan:

- **The app-layer decision** (`docs/atak-feature-coverage.md` §The
  app-layer decision). ATAK's app code, including what 5.5 moved into
  takkernel's `shared` module, is ported to Swift with the Java as the
  spec. Swift reaches the engine only through `mactak.engine.EngineBridge`.
- **The engine parses and stores the files, as on Android.** OGR
  (`OgrFeatureDataSource`), FalconView (`FalconViewFeatureDataSource`,
  over mdbtools), MVT, GeoPackage (`GeoPackageFeatureDataStore2`) and
  DTED (`DtedElevationSource`) are takkernel's and already in macTAK's
  build (the bundled GDAL still lacks the GML and MVT drivers; §What
  macTAK has now). Swift gets no copy of features, attributes or geometry.
- **The roadmap rewrite of 2026-11-29** (#286). It dropped the first G4
  plan's Swift↔C++ bridge, `ImportedContent`, Swift-side SpatiaLite and
  data-package signing.
- **The exit compares against ATAK 5.5, not WinTAK** (owner,
  2026-11-29).
- **G4 follows ATAK** (owner, 2026-11-29). Where 5.5 has a behaviour,
  G4 ports it rather than choosing a subset:
  - all four Import Manager sources;
  - every resolver in `GetKernelSorters`;
  - 5.5's exporters;
  - an exit run against ATAK 5.5 itself.

  The only departures are what macOS can't do, and each is named where
  it occurs.

### What 5.5 does (read at the pin)

The 5.5 app and kernel were read at `atak-civ` `9f6893d` from `src/`'s
git objects (`git -C src show 9f6893d:<path>`). Findings come from
reading the code, not from running it.

**1. The resolvers moved to the kernel.** 5.5 deprecates the app's
`importfiles/sort/Import*Sort` classes (removal at 5.8). It replaces
them with `gov.tak.api.importfiles.ImportResolver` and its subclasses in
`takkernel/shared`:
`ImportKMLResolver`, `ImportGPXResolver`, `ImportGPXRouteResolver`,
`ImportSHPResolver`, `ImportSHPZResolver`, `ImportGeoJsonResolver`,
`ImportGeoJsonZResolver`, `ImportGMLResolver`, `ImportGMLZResolver`,
`ImportDRWResolver`, `ImportLPTResolver`, `ImportMVTResolver`,
`ImportDTEDResolver`, `ImportDTEDZResolver` (v1 `.zip`, v2 `.dpk`),
`ImportCotResolver`, `ImportMissionPackageResolver` (v1, v2),
`ImportUserIconSetResolver`, `ImportTXTResolver`,
`ImportAlternateContactResolver`, `ImportLayersResolver` and
`GeoPackageImportResolver`. These are what macTAK ports. The `*Sort`
classes are read only for behaviour that the kernel resolvers leave to
the app.

**2. A resolver matches, sorts, then notifies.**

- `match(file)`: by extension, then most resolvers sniff the content
  (`<kml`, a zip entry ending `.dt0`–`.dt3` with no `MANIFEST/`, and so
  on).
- `beginImport(file, flags)`: copies, moves or leaves the file in place
  under the resolver's destination directory. `IMPORT_COPY` beats
  `IMPORT_MOVE`, which beats `IMPORT_INPLACE`. A failed move falls back
  to a copy. `getDestinationPath` appends the extension when the name
  lacks it.
- `onFileSorted`: sends a `FileSortedNotification` (content type, MIME
  type, source and destination URIs, flags) to the file-sorted
  listeners, then calls the import listeners.
- Other flags: `SHOW_NOTIFICATIONS`, `ZOOM_TO_FILE` and `HIDE_FILE`.
- Format-specific work hangs off listeners that
  `ImportResolverCallbackRegistry` attaches per resolver class:
  - `CotCallback` on `ImportCotResolver`;
  - `GPXRouteCallback` on `ImportGPXResolver`;
  - `UserIconSetCallback`;
  - `MissionPackageCallback` (match and begin-import);
  - `DTEDZCallback` (begin-import and file-sorted);
  - `AlternateContactCallback`.

**3. The order matters.**

- `ImportFilesTask.GetKernelSorters` builds the list in a fixed order:
  KML, alternate contact, CoT, DRW, DTED, DTEDZ v1/v2, GeoJSON(Z),
  GML(Z), GPX, GPX route, LPT, MVT (`.mvt`, `.mbtiles`), prefs,
  SHP(Z), mission package v1/v2 (strict), user icon set, TXT (`.txt`,
  `.xml`), then dynamically registered resolvers (GeoPackage is one),
  then the layers resolver, then the not-yet-ported legacy ones.
- Last of all comes a non-strict mission-package resolver, so a zip
  with no manifest is imported as a mission package.
- `ImportFileTask` (one file) collects every resolver that matches and
  lets each trim the set (`filterFoundResolvers`). If more than one is
  left and `FlagPromptOnMultipleMatch` is set, the user picks. If none
  matches, the user is told the file is unknown.
- `ImportFilesTask.sort` (a directory) walks it recursively and doesn't
  overwrite a file already at its destination.

**4. One feature store for the vector overlays.**

- `WktMapComponent` opens one `PersistentDataSourceFeatureDataStore3`
  at `Databases/spatial2.sqlite`, with `OgrFeatureDataSource.metadataEnabled`
  set. It wraps the store in one `FeatureLayer3` ("Spatial Database"),
  which sits in the `VECTOR_OVERLAYS` render stack.
- It registers a content source per type: KML, SHP, GPX, GML, GeoJSON,
  FalconView LPT and DRW, and MVT. Each content source pairs a
  `*SpatialDb` importer with a `*ContentResolver`.
- At startup it refreshes the store, drops invalid entries, and rescans
  the `overlays` directory (`OverlaysScanner`). A file is kept there and
  re-read, not copied into the database.
- **GeoPackage is separate:** `GeopackageMapComponent` and
  `GeoPackageImporter` use `GeoPackageFeatureDataStore2` with an import
  database of their own.

**5. Where files go.**

- Vector overlays go under `overlays/` and DTED under `DTED/`.
- Mission packages go under `tools/datapackage/`, then are extracted,
  and each entry is sorted again.
- User icon sets go into `UserIconDatabase` (`iconsets.sqlite`). 5.5
  also ships five default sets in `assets/iconsets`.

**6. The Import Manager** (`importfiles/ui/ImportManagerView`).

- It offers four sources: Local SD, Gallery, KML Network Link and HTTP
  URL.
- It asks for a strategy (copy, move or use in place), with "remember
  this choice".
- It posts a notification for each stage: "Attempting to copy",
  "finished import" with tap-to-zoom, and the failure and unknown-file
  dialogs.
- Imported overlays appear in the Overlay Manager under File Overlays.

### What macTAK has now

- `LayerStore` (G1, `dev/g1/headless`): OGR into a
  `PersistentDataSourceFeatureDataStore3`.
- The map attaches files only at startup, through `MapConfig.layers` and
  `LaunchConfig`.
- DTED elevation through G2's `ElevationSources`.
- GDAL kept offline: its HTTP client refuses every request, so a
  GeoJSON `crs` link can't fetch (#167, fixed). `make test-gdal-network`
  checks that OGR opens make no network requests.
- The bundled GDAL (`dev/deps/gdal-drivers.txt`) and the engine's open
  allowlist (`dev/g1/jni-extra/mactak_gdal.cpp`) don't match 5.5's
  formats yet:
  - **No GML driver.** #168 (GML with schema downloads and `.gfs`
    writing off) was closed as deferred to its milestone, not done.
  - **No MVT driver.** 5.5 reads `.mvt` and `.mbtiles` through the
    engine's `MVTFeatureDataSource` over GDAL's MVT driver.
  - **FlatGeobuf is still built and allowed.** #156, which drops it,
    was also closed as deferred.

  G4.2a and G4.4b fix these.
- Data-package import for server connections (G3.2b, `DataPackage.swift`).
- The CoT model, marker and route importers, and StateSaver (G3.4a,
  G3.9, G3.10).
- The Overlay Manager tree (G3.11), whose File Overlays node is still
  empty.
- The app keeps its databases under `Application Support/macTAK/`. G4
  puts 5.5's `atak/` layout there: `overlays/`, `DTED/`,
  `Databases/spatial2.sqlite`, `tools/datapackage/`.

### Milestones

| Milestone | What | Gate |
|---|---|---|
| **G4.1** | the import pipeline: the overlay store behind the facade, the resolver port, the Import Manager with 5.5's four sources | a fixture imported at runtime draws, survives a relaunch, and is gone when removed (CI pixel gate); resolver rule tests; hand check |
| G4.2 | OGR overlays: KML/KMZ, GPX (with GPX routes), SHP(Z), GeoJSON(Z), GML(Z); GeoPackage; feature details and editing | a pixel gate per format family; `make test-gdal-network` over the import path |
| G4.3 | FalconView DRW and LPT | a pixel gate |
| G4.4 | elevation and tiles: DTED cells and zipped DTED; MVT (`.mvt`, `.mbtiles`) | elevation at a point after import; an MVT pixel gate |
| G4.5 | CoT files; mission packages, import and export | a CoT file's marker on the map; an export → import round trip in CI |
| G4.6 | user icon sets, with 5.5's five default sets | an icon-set point's pixels (CI) |
| G4.7 | the rest of 5.5's resolvers: imagery (layers, GRG, tilesets, KMZ packages), JPEG and video, TXT/XML, contact CSV, SQLite, JSON prefs, support info, APK and INFZ | a test per resolver; an imagery pixel gate; a JPEG's point on the map |
| G4.8 | export: 5.5's `ExporterManager` and the Overlay Manager's multi-select Export to KML, KMZ, SHP, GPX and mission packages | export → import round trips per format (CI) |
| Exit | `make g4-exit`: the fixture set imported from a clean start, compared with ATAK 5.5 running in an Android emulator | overlays, items and elevation match 5.5's for the same files; the owner watches |

### The PRs

Each PR appends its as-built section here, as in G3.

#### G4.1, the import pipeline

- **a `g4/overlay-store`.** The facade opens 5.5's store:
  - one `PersistentDataSourceFeatureDataStore3` at
    `Databases/spatial2.sqlite`, with OGR metadata on;
  - one `FeatureLayer3`;
  - the content types registered as `WktMapComponent` registers them.
  - `EngineBridge` gains add, remove and list calls for overlays,
    keyed by file. Each is made on the GL thread.
  - At startup the store is refreshed and `overlays/` is rescanned, as
    `fullScan` does.
  - The app stops passing `MapConfig.layers`; the G2 harness keeps it.
  - Gate: a CI render step adds a fixture at runtime and checks its
    pixels, relaunches and checks them again, then removes it and
    checks they're gone.
- **b `g4/import-resolvers`.** The Swift port of
  `gov.tak.api.importfiles.ImportResolver`:
  - flags, listeners, copy/move/in-place, destination paths;
  - `ImportResolverCallbackRegistry`;
  - `GetKernelSorters`' order;
  - `ImportFileTask`'s match, trim and prompt;
  - `ImportFilesTask`'s recursive sort.
  - KML is the first format through it, as it is first in 5.5's list.
  - The content handler for vector overlays hands the sorted file to
    G4.1a's store.
  - Gate: tests of 5.5's rules (order, precedence, extension appending,
    no overwrite in a directory sort), and a KML import through the
    whole chain.
- **c `g4/import-manager`.** The app side:
  - 5.5's import-type chooser, reached from File › Import… as the
    Import tool is reached from 5.5's tool menu.
  - Local SD: 5.5's file browser (`ImportManagerFileBrowser`), on
    macOS's open panel. Gallery is G4.7b's, since it needs the JPEG
    resolver.
  - The strategy prompt with "remember this choice".
  - 5.5's notices: started, finished with zoom to file, failed, unknown
    file.
  - The Overlay Manager's File Overlays: show and hide, go to, delete.
  - Gate: a CI pixel gate for a hidden overlay, and the owner's hand
    check.
- **d `g4/remote-import`.** 5.5's KML Network Link and HTTP URL sources:
  - `ImportRemoteFileTask`, `ImportNetworkLinksTask`,
    `KMLNetworkLinkDownloader` and `NetworkLinkRefresh`;
  - the remote-resources list (`RemoteResource`, `AddEditResource`),
    with its refresh intervals.
  - Fetches go only to the URL the user entered, or to a network link
    in a KML the user imported, as 5.5 does. Nothing is fetched behind
    a parser, which #167 guards.
  - Gate: CI imports a file and a network link from a local fake HTTP
    server and sees one refresh. `make test-gdal-network` still sees no
    other request.

#### G4.2, OGR overlays

- **a `g4/ogr-resolvers`.** The rest of the OGR resolvers, each with its
  content sniffing as 5.5 has it:
  - GPX and GPX route; `GPXRouteCallback` makes G3.10 routes;
  - SHP and SHPZ;
  - GeoJSON(Z) and GML(Z);
  - KMZ.
  - GDAL to 5.5's set: the GML driver built and allowed, with schema
    downloads and `.gfs` writing off (#168, reopened when G4.2a starts), and FlatGeobuf
    dropped (#156, likewise). Both changes go into `gdal-drivers.txt`
    and `mactak_gdal.cpp`'s allowlist.
  - Gate: a pixel gate per family, and `make test-gdal-network` extended
    to imports.
- **b `g4/geopackage`.** `GeoPackageImportResolver` with
  `GeoPackageImporter`'s own store and import database, shown as 5.5
  shows them. Gate: a pixel gate.
- **c `g4/feature-details`.** 5.5's feature details and editing for
  imported overlays (`FeaturesDetailsDropdownReceiver`,
  `FeatureEditDropdownReceiver`, `FeatureEditListUserSelect`), written
  back through the store. Gate: a model test of an edit kept across a
  relaunch, and the owner's hand check.

#### G4.3, FalconView

**`g4/falconview`:** `ImportDRWResolver` and
`ImportLPTResolver`, with `FalconViewFeatureDataSource` registered
behind the facade. Gate: a pixel gate.

#### G4.4, elevation and tiles

- **a `g4/dted`.** `ImportDTEDResolver` and `ImportDTEDZResolver` with
  `DTEDZCallback`: cells unpacked into `DTED/` and served as G2 serves
  DTED today. Gate: the elevation at a known point after the import.
- **b `g4/mvt`.** `ImportMVTResolver` for `.mvt` and `.mbtiles`, through
  the MVT content source. GDAL's MVT driver is built and allowed for
  it, and `make test-gdal-network` covers it. Gate: a pixel gate.

#### G4.5, CoT and mission packages

- **a `g4/cot-files`.** `ImportCotResolver` with `CotCallback`: the
  event goes through the Swift CoT model and the G3 importers, as if
  received. Gate: a file's marker on the map (CI).
- **b `g4/mission-package-import`.** `ImportMissionPackageResolver` (v1
  with no manifest, v2 with `MANIFEST/manifest.xml`) and 5.5's
  extractor; each entry goes through the resolvers. G3.2b's
  `DataPackage.swift` becomes the handler for prefs and certificates
  inside a package. Gate: the fixture package's contents all land.
- **c `g4/mission-package-export`.** 5.5's data-package export of
  chosen items and files, with a manifest. Gate: export → import round
  trip in CI.

#### G4.6, user icon sets

**`g4/icon-sets`:** `ImportUserIconSetResolver`,
`UserIconSetCallback` and a Swift port of `UserIconDatabase`, with 5.5's
five default sets bundled and offered in the Point Dropper (G3.9b).
Gate: an icon-set point's pixels (CI).

#### G4.7, the rest of 5.5's resolvers

Each resolver is ported with its matching rules and destination, in
`GetKernelSorters`' order:

- **a `g4/imagery-import`.** Imagery:
  - `ImportLayersResolver` into the raster store, as G2's basemaps use
    it;
  - `ImportGRGResolver`;
  - `ImportTilesetResolver` into `layers/`;
  - `ImportKMZPackageResolver`, for KMZs holding more than one kind of
    data.
  - Gate: an imagery pixel gate.
- **b `g4/images-video`.** Images and video:
  - `ImportJPEGResolver`: a point dropped at the EXIF location, with
    the image attached, as 5.5 does it;
  - the Import Manager's Gallery source, from the Photos library or the
    pictures folder;
  - `ImportVideoResolver` into `tools/videos`. Playback is G6's video
    rung.
  - Gate: a JPEG's point on the map (CI).
- **c `g4/misc-resolvers`.** The rest:
  - `ImportTXTResolver` with its signatures;
  - `ImportAlternateContactResolver` (contact CSV);
  - `ImportSQLiteResolver` for ATAK's own databases;
  - `ImportJSONPrefResolver`, `ImportPrefResolver` and
    `ImportCertResolver`, sharing G3.2b's handling;
  - `ImportSupportInfoResolver`.
  - Gate: a test per resolver.
- **d `g4/apk-infz`.** `ImportAPKResolver` and `ImportINFZResolver`
  install Android plugins and sync plugin repositories. Neither can
  work on macOS, which is the plugin divergence on the roadmap (G6,
  item 6).
  - Both are ported so that such files match and aren't mis-sorted as
    zips or mission packages.
  - Each tells the user the file is an Android plugin, which macTAK
    can't install.
  - Gate: a test that each file matches only its own resolver.

#### G4.8, export

- **`g4/export`:** 5.5's `ExporterManager`, `ExportMarshal` and the
  export dialog, reached from the Overlay Manager's multi-select
  Export, which G3.11 left out.
  - Exporters: `KMLExportMarshal`, `KMZExportMarshal`,
    `SHPExportMarshal` and `GPXExportMarshal` (over `OGRExportMarshal`),
    plus `MissionPackageExportMarshal`, which shares G4.5c's builder.
  - Gate: an export → import round trip per format (CI).

#### The exit

- **a `g4/exit-fixtures`.** One file per resolver, plus a mission
  package that holds one of each (§Open questions), checked in with
  their licences.
- **b `g4/exit-reference`.** ATAK-CIV 5.5.1.10 built from the pin. The
  owner adds an Android emulator to VMPal (File › Add Phone or Tablet…,
  which only the owner can do). A script installs ATAK there with
  `vmpal_device`, imports each fixture through 5.5's own Import
  Manager, and records what 5.5 shows: the overlays, the items and the
  elevation at set points.
- **c `g4/exit-run`.** `make g4-exit`, scripted with the app's
  `--exit-script` as G3's was. It imports the same fixtures into macTAK
  from a clean start and checks the result against b's record.
- Then a docs PR closes G4.

### Open questions

G4 follows 5.5, so its scope isn't open. One question remains, about
the tests rather than the behaviour:

- **Where do the DRW, LPT and MVT fixtures come from?** Upstream has
  none in the repo, and DRW/LPT are Access databases that mdbtools can
  read but not write. Proposed: I look for public samples with a known
  licence and bring the options to the owner before checking any in.
  MVT tiles can be generated from a GeoJSON fixture with an open tool.
  The owner may have DRW or LPT files of their own that could be used
  instead.

### Not in G4

- Video playback (G6's video rung): G4 only sorts video files.
- Installing Android plugins (the roadmap's plugin divergence): G4.7d
  matches APK and INFZ files and says why they can't be installed.

### Sources at the pin

- `takkernel/shared/src/main/java/gov/tak/api/importfiles/*.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/importfiles/task/{ImportFilesTask,ImportFileTask}.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/importfiles/callbacks/*.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/importfiles/ui/ImportManagerView.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/importexport/ImportExportMapComponent.java`
- `atak/ATAK/app/src/main/java/com/atakmap/spatial/wkt/WktMapComponent.java`
- `atak/ATAK/app/src/main/java/com/atakmap/spatial/file/*SpatialDb.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/gpkg/{GeopackageMapComponent,GeoPackageImporter}.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/icons/UserIconDatabase.java`
- `atak/ATAK/app/src/main/assets/iconsets/`
- `atak/ATAK/app/src/main/java/com/atakmap/android/importfiles/sort/*Resolver.java` (the not-yet-ported legacy resolvers)
- `atak/ATAK/app/src/main/java/com/atakmap/android/importfiles/{http,resource}/*.java`, `importfiles/task/{ImportRemoteFileTask,ImportNetworkLinksTask,NetworkLinkRefresh}.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/features/{FeaturesDetailsDropdownReceiver,FeatureEditDropdownReceiver,FeatureEditListUserSelect}.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/importexport/{ExporterManager,ExportMarshal,ExportDialog}.java`
- `atak/ATAK/app/src/main/java/com/atakmap/spatial/file/export/*.java`
- `atak/ATAK/app/src/main/java/com/atakmap/android/missionpackage/export/MissionPackageExportMarshal.java`
