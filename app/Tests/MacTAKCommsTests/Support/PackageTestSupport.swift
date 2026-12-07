// What the data package tests share (G4.5c).

import Foundation

/// `body` on the main actor, from any thread, as the app runs a package's
/// map calls.
func onMain<T>(_ body: @MainActor () -> T) -> T {
    if Thread.isMainThread { return MainActor.assumeIsolated { body() } }
    return withoutActuallyEscaping(body) { body in DispatchQueue.main.sync { MainActor.assumeIsolated { body() } } }
}

final class PackageEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    var list: [String] { lock.withLock { items } }
    func add(_ s: String) { lock.withLock { items.append(s) } }
}
