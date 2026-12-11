import Foundation

/// The SDK's door to `UserDefaults.standard`.
///
/// A write to `UserDefaults` posts `UserDefaults.didChangeNotification`
/// synchronously, on the writing thread. In a SwiftUI app that reads the same
/// store (`@AppStorage`), SwiftUI's observer then waits for its update lock,
/// which the main thread owns. The SDK writes while it holds one of its own
/// locks, often from a URLSession callback; if the main thread asks the SDK for
/// anything at that moment (`OpenPush.isInitialized` is enough) the two threads
/// wait on each other for good and the app freezes.
///
/// So no write happens on the caller's thread: it goes to a serial queue, and
/// until it has landed the value is answered from `pending`, so the SDK always
/// reads back what it last wrote. Nothing may wait on `queue` (`flush()` is for
/// tests): a waiter that holds an SDK lock brings the same deadlock back.
enum OpenPushDefaults {
    private struct Entry: @unchecked Sendable {
        let generation: UInt64
        let value: Any?
    }

    /// Guards `pending` and `generation` only; never held across a `UserDefaults` call.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var pending: [String: Entry] = [:]
    nonisolated(unsafe) private static var generation: UInt64 = 0
    private static let queue = DispatchQueue(label: "ai.openpush.defaults")

    /// Tests read `UserDefaults.standard` right after an SDK call: they set this
    /// (before any write) so writes land on the caller's thread, as they used to.
    nonisolated(unsafe) static var writesInline = false

    static func set(_ value: Any?, forKey key: String) {
        if writesInline {
            apply(value, forKey: key)
            return
        }
        lock.lock()
        generation &+= 1
        let entry = Entry(generation: generation, value: value)
        pending[key] = entry
        // enqueued under the lock, so writes to one key land in the order they were made
        queue.async {
            apply(entry.value, forKey: key)
            lock.lock()
            if pending[key]?.generation == entry.generation { pending[key] = nil }
            lock.unlock()
        }
        lock.unlock()
    }

    static func removeObject(forKey key: String) { set(nil, forKey: key) }

    static func string(forKey key: String) -> String? {
        if let entry = pendingEntry(key) { return entry.value as? String }
        return UserDefaults.standard.string(forKey: key)
    }

    static func data(forKey key: String) -> Data? {
        if let entry = pendingEntry(key) { return entry.value as? Data }
        return UserDefaults.standard.data(forKey: key)
    }

    static func dictionary(forKey key: String) -> [String: Any]? {
        if let entry = pendingEntry(key) { return entry.value as? [String: Any] }
        return UserDefaults.standard.dictionary(forKey: key)
    }

    /// Waits for every write made so far. Tests only: never call it with an SDK lock held.
    static func flush() { queue.sync {} }

    private static func pendingEntry(_ key: String) -> Entry? {
        lock.lock(); defer { lock.unlock() }
        return pending[key]
    }

    private static func apply(_ value: Any?, forKey key: String) {
        if let value { UserDefaults.standard.set(value, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
    }
}
