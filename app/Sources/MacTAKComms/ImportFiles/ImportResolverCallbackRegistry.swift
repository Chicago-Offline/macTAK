// ImportResolverCallbackRegistry.swift — ATAK 5.5's com.atakmap.android.
// importfiles.callbacks.ImportResolverCallbackRegistry (G4.1b). Callbacks
// are kept per resolver class and attached to every resolver of that class
// (or a subclass) as it is registered; import listeners registered for all
// resolvers reach every one, including those registered before.
//
// 5.5 registers six callbacks (AlternateContactCallback, CotCallback,
// GPXRouteCallback, UserIconSetCallback, MissionPackageCallback,
// DTEDZCallback). Each comes with the PR that ports its resolver (G4.2a,
// G4.5, G4.6, G4.4a, G4.7c), through `register`.
//
// 5.5's registry is a process-wide singleton; here the app owns one.

import Foundation

public final class ImportResolverCallbackRegistry: @unchecked Sendable {
    /// The callbacks for one resolver class and its subclasses.
    public struct Callbacks {
        public var match: [any MatchListener] = []
        public var beginImport: [any BeginImportListener] = []
        public var fileSorted: [any FileSortedListener] = []
        public var imported: [any ImportListener] = []

        public init(match: [any MatchListener] = [], beginImport: [any BeginImportListener] = [],
                    fileSorted: [any FileSortedListener] = [], imported: [any ImportListener] = []) {
            self.match = match
            self.beginImport = beginImport
            self.fileSorted = fileSorted
            self.imported = imported
        }
    }

    private let lock = NSLock()
    /// Per class: `applies` is Class.isAssignableFrom.
    private var byClass: [(applies: (ImportResolver) -> Bool, callbacks: Callbacks)] = []
    /// The import listeners for every resolver (5.5 keys them by ImportResolver.class).
    private var allImportListeners: [any ImportListener] = []
    private var resolvers: [ImportResolver] = []

    public init() {}

    /// registerCallbacks' entries: `callbacks` go to every `R` (or subclass).
    public func register<R: ImportResolver>(_ type: R.Type, _ callbacks: Callbacks) {
        locked { byClass.append(({ $0 is R }, callbacks)) }
    }

    /// Attaches the callbacks registered for `resolver`'s class, and every
    /// all-resolver import listener.
    public func registerResolver(_ resolver: ImportResolver) {
        let (cbs, all) = locked { () -> ([Callbacks], [any ImportListener]) in
            resolvers.append(resolver)
            return (byClass.filter { $0.applies(resolver) }.map(\.callbacks), allImportListeners)
        }
        for c in cbs {
            c.match.forEach(resolver.addMatchListener)
            c.beginImport.forEach(resolver.addBeginImportListener)
            c.fileSorted.forEach(resolver.addFileSortedListener)
            c.imported.forEach(resolver.addFileImportedListener)
        }
        all.forEach(resolver.addFileImportedListener)
    }

    public func unregisterResolver(_ resolver: ImportResolver) {
        let (cbs, all) = locked { () -> ([Callbacks], [any ImportListener]) in
            resolvers.removeAll { $0 === resolver }
            return (byClass.filter { $0.applies(resolver) }.map(\.callbacks), allImportListeners)
        }
        for c in cbs {
            c.match.forEach(resolver.removeMatchListener)
            c.beginImport.forEach(resolver.removeBeginImportListener)
            c.fileSorted.forEach(resolver.removeFileSortedListener)
            c.imported.forEach(resolver.removeFileImportedListener)
        }
        all.forEach(resolver.removeFileImportedListener)
    }

    /// An import listener for every resolver, those already registered too.
    public func registerImportListener(_ listener: any ImportListener) {
        let current = locked { () -> [ImportResolver] in
            if !allImportListeners.contains(where: { $0 === listener }) { allImportListeners.append(listener) }
            return resolvers
        }
        for r in current where !r.hasFileImportedListener(listener) { r.addFileImportedListener(listener) }
    }

    /// 5.5 stops giving it to resolvers registered later, and leaves it on
    /// those that have it.
    public func unregisterImportListener(_ listener: any ImportListener) {
        locked { allImportListeners.removeAll { $0 === listener } }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
