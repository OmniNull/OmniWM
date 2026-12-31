// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct SwipeEvent {
    let delta: Double
    let timestamp: TimeInterval
}

final class SwipeTracker {
    static let defaultHistoryLimit: TimeInterval = 0.080
    static let trailingShare = 0.75
    static let reachShare = 0.5

    private let historyLimit: TimeInterval
    private var history: [SwipeEvent] = []
    private var shortestGap: TimeInterval?
    private(set) var position: Double = 0

    init(historyLimit: TimeInterval = defaultHistoryLimit) {
        self.historyLimit = historyLimit
    }

    func reset() {
        history.removeAll(keepingCapacity: true)
        shortestGap = nil
        position = 0
    }

    func seed(_ movement: SwipeEvent?, endingAt timestamp: TimeInterval) {
        reset()
        if let movement, movement.timestamp < timestamp, timestamp.isFinite {
            push(delta: movement.delta, timestamp: movement.timestamp)
        }
        push(delta: 0, timestamp: timestamp)
    }

    @discardableResult
    func push(delta: Double, timestamp: TimeInterval) -> Bool {
        guard delta.isFinite, timestamp.isFinite else { return false }
        if let last = history.last, timestamp < last.timestamp {
            return false
        }

        let nextPosition = position + delta
        guard nextPosition.isFinite else {
            reset()
            return false
        }
        position = nextPosition
        history.append(SwipeEvent(delta: delta, timestamp: timestamp))
        trimHistory(currentTime: timestamp)
        return true
    }

    func position(seenAt fingerTime: TimeInterval) -> Double {
        var index = history.count - 1
        let interval = reportInterval
        guard index > 0, fingerTime.isFinite, interval.isFinite else { return position }
        let time = fingerTime - interval * Self.trailingShare
        let newest = history[index]
        guard time < newest.timestamp else {
            let gap = newest.timestamp - history[index - 1].timestamp
            guard gap > 0 else { return position }
            return position + newest.delta / gap * min(time - newest.timestamp, interval * Self.reachShare)
        }
        var end = position
        while index > 0 {
            let report = history[index]
            let start = history[index - 1].timestamp
            let begin = end - report.delta
            if time > start { return begin + report.delta * (time - start) / (report.timestamp - start) }
            end = begin
            index -= 1
        }
        return end
    }

    private var reportInterval: TimeInterval {
        if let shortestGap { return shortestGap }
        var shortest = TimeInterval.infinity
        for index in history.indices.dropFirst() {
            let gap = history[index].timestamp - history[index - 1].timestamp
            if gap > 0 { shortest = min(shortest, gap) }
        }
        shortestGap = shortest
        return shortest
    }

    func outruns(_ correction: Double) -> Bool {
        guard let movement = history.last?.delta else { return false }
        return correction * movement < 0 && abs(correction) < abs(movement) * Self.reachShare
    }

    func velocity() -> Double {
        guard let first = history.first, let last = history.last else { return 0 }

        let totalTime = last.timestamp - first.timestamp

        guard totalTime.isFinite, totalTime > 0 else { return 0 }

        let totalDelta = history.reduce(0.0) { $0 + $1.delta }
        let velocity = totalDelta / totalTime
        return velocity.isFinite ? velocity : 0
    }

    func velocity(atRelease timestamp: TimeInterval) -> Double {
        guard timestamp.isFinite else { return 0 }
        trimHistory(currentTime: timestamp)
        return velocity()
    }

    private func trimHistory(currentTime: TimeInterval) {
        let cutoff = currentTime - historyLimit
        history.removeAll { $0.timestamp <= cutoff }
        shortestGap = nil
    }
}
