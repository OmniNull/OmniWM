// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Synchronization

enum ShellInstanceKey: Hashable, Sendable {
    case bar(ShellBarKey)
    case window(UUID)

    var bar: ShellBarKey? {
        guard case let .bar(key) = self else { return nil }
        return key
    }
}

struct ShellWindowContext: Equatable, Sendable {
    let id: UUID
    var width: Double
    var height: Double
    var visible: Bool
    var viewName = "window"
}

final class ShellWindowOffer: Sendable {
    let posted: Int
    private let context: ShellWindowContext
    private let size: Mutex<CGSize?>

    init(_ context: ShellWindowContext, after posted: Int = 0) {
        self.posted = posted
        self.context = context
        size = Mutex(CGSize(width: context.width, height: context.height))
    }

    func merge(_ next: CGSize) -> Bool {
        size.withLock { size in
            defer { size = next }
            return size != nil
        }
    }

    func withdraw() -> Bool {
        size.withLock { size in
            defer { size = nil }
            return size != nil
        }
    }

    func take() -> ShellWindowContext? {
        guard let size = size.withLock({ $0.take() }) else { return nil }
        var context = context
        context.width = size.width
        context.height = size.height
        return context
    }
}
