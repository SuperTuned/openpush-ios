import XCTest
@testable import OpenPush

/// The production path of `OpenPushDefaults`: writes land off the caller's thread.
final class OpenPushDefaultsTests: OpenPushTestCase {
    private let key = "openpush.tests.defaults"

    override func setUp() {
        super.setUp()
        OpenPushDefaults.writesInline = false
    }

    override func tearDown() {
        OpenPushDefaults.flush()
        OpenPushDefaults.writesInline = true
        UserDefaults.standard.removeObject(forKey: key)
        super.tearDown()
    }

    func testAWriteIsReadBackAtOnceAndLandsInUserDefaults() {
        OpenPushDefaults.set("a", forKey: key)
        OpenPushDefaults.set("b", forKey: key)
        XCTAssertEqual(OpenPushDefaults.string(forKey: key), "b")
        OpenPushDefaults.flush()
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "b")

        OpenPushDefaults.removeObject(forKey: key)
        XCTAssertNil(OpenPushDefaults.string(forKey: key))
        OpenPushDefaults.flush()
        XCTAssertNil(UserDefaults.standard.object(forKey: key))
    }

    /// The freeze this store is for: an observer of the store's change notification
    /// that needs the main thread, while the main thread waits for the writer's lock.
    func testAWriteUnderALockDoesNotWaitForTheStoresObservers() {
        let writerLock = NSLock()
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: nil
        ) { _ in if !Thread.isMainThread { DispatchQueue.main.sync {} } }
        defer { NotificationCenter.default.removeObserver(observer) }

        let wrote = expectation(description: "the writer let go of its lock")
        let holding = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { [key] in
            writerLock.lock()
            holding.signal()
            Thread.sleep(forTimeInterval: 0.05)
            OpenPushDefaults.set("c", forKey: key)
            writerLock.unlock()
            wrote.fulfill()
        }
        holding.wait()
        writerLock.lock()   // the main thread, as `OpenPush.isInitialized` would
        writerLock.unlock()
        wait(for: [wrote], timeout: 5)
        XCTAssertEqual(OpenPushDefaults.string(forKey: key), "c")
    }
}
