// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import os
import XCTest

enum TestTemporaryDirectory {
    private final class Observer: NSObject, XCTestObservation, @unchecked Sendable {
        func testCaseDidFinish(_: XCTestCase) {
            TestTemporaryDirectory.removeActiveTestDirectories()
        }
    }

    private static let processRoot: URL = {
        let name = "omniwm-tests-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        atexit {
            TestTemporaryDirectory.removeProcessRoot()
        }
        return root
    }()

    private static let observer: Observer = {
        let observer = Observer()
        XCTestObservationCenter.shared.addTestObserver(observer)
        return observer
    }()

    private static let activeTestDirectories = OSAllocatedUnfairLock<[URL]>(initialState: [])

    static func make(prefix: String? = nil) -> URL {
        _ = observer
        let url = childURL(prefix: prefix)
        activeTestDirectories.withLock { $0.append(url) }
        return url
    }

    static func makeProcessScoped(prefix: String? = nil) -> URL {
        childURL(prefix: prefix)
    }

    static func removeActiveTestDirectories() {
        let urls = activeTestDirectories.withLock { directories in
            let drained = directories
            directories.removeAll()
            return drained
        }
        for url in urls {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func childURL(prefix: String?) -> URL {
        let name = prefix.map { "\($0)-\(UUID().uuidString)" } ?? UUID().uuidString
        return processRoot.appendingPathComponent(name, isDirectory: true)
    }

    private static func removeProcessRoot() {
        try? FileManager.default.removeItem(at: processRoot)
    }
}
