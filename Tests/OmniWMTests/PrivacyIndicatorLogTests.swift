// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class PrivacyIndicatorLogTests: XCTestCase {
    private typealias Line = PrivacyIndicatorLog.Line

    @MainActor
    private final class Feed {
        struct Connection {
            let ready: @MainActor () -> Void
            let line: @MainActor (Line?) -> Void
        }

        struct Retry {
            let delay: TimeInterval
            let again: @MainActor () -> Void
        }

        var connections: [Connection] = []
        var closed = 0
        var searches: [@MainActor (Line?) -> Void] = []
        var watched: [(process: pid_t, ended: @MainActor () -> Void)] = []
        var unwatched: [pid_t] = []
        var retries: [Retry] = []
        var cancelledRetries = 0

        var system: PrivacyIndicatorLog.System {
            PrivacyIndicatorLog.System(
                follow: { ready, line in
                    self.connections.append(Connection(ready: ready, line: line))
                    return { self.closed += 1 }
                },
                findLastLine: { self.searches.append($0) },
                watch: { process, ended in
                    self.watched.append((process, ended))
                    return { self.unwatched.append(process) }
                },
                wait: { delay, again in
                    self.retries.append(Retry(delay: delay, again: again))
                    return { self.cancelledRetries += 1 }
                }
            )
        }
    }

    private static let controlCenter: pid_t = 700

    private static func line(_ entries: String, process: pid_t = controlCenter) -> Line {
        Line(text: "Active activity attributions changed to [\(entries)]", process: process)
    }

    func testReadsTheListsMacOSWrites() {
        let read = { (entries: String) in Self.line(entries).list?.bundles }
        XCTAssertEqual(read(""), [:])
        XCTAssertEqual(read(#""loc:com.apple.weather", "scr:com.mitchellh.ghostty""#), [
            .location: ["com.apple.weather"], .screenRecording: ["com.mitchellh.ghostty"]
        ])
        XCTAssertEqual(
            read(#""mic:us.zoom.xos", "mic:com.apple.FaceTime", "cam:us.zoom.xos", "aud:com.apple.Music""#),
            [
                .microphone: ["us.zoom.xos", "com.apple.FaceTime"], .camera: ["us.zoom.xos"],
                .systemAudio: ["com.apple.Music"]
            ]
        )
        XCTAssertEqual(
            read(#""new:com.example.app", "nothing", "cam:com.example.a:b""#),
            [.camera: ["com.example.a:b"]]
        )
        XCTAssertEqual(read(#""mic:Barut\'s \"recorder\"", "scr:a\\b""#), [
            .microphone: [#"Barut's "recorder""#], .screenRecording: [#"a\b"#]
        ])
        XCTAssertNil(Line(text: "Active activity attributions changed to nothing", process: 1).list)
        XCTAssertNil(Line(text: "Something else", process: 1).list)
    }

    func testEveryLineReplacesTheWholeListAndOneThatCannotBeReadMeansUnknown() {
        let feed = Feed()
        let log = PrivacyIndicatorLog(system: feed.system)
        var changes: [PrivacyIndicatorLog.Bundles?] = []
        log.onChange = { changes.append(log.list?.bundles) }
        log.start()
        let receive = feed.connections[0].line
        receive(Self.line(#""mic:a", "scr:b""#))
        receive(Self.line(#""scr:b""#))
        receive(Self.line(#""scr:b""#))
        receive(Self.line(""))
        receive(Self.line(#""cam:c""#))
        receive(Line(text: "Active activity attributions changed to <private>", process: Self.controlCenter))
        XCTAssertEqual(changes, [
            [.microphone: ["a"], .screenRecording: ["b"]], [.screenRecording: ["b"]], [:], [.camera: ["c"]], nil
        ])
    }

    func testALineThatMacOSCutAddsToTheListAndTakesNothingAway() {
        let feed = Feed()
        let log = PrivacyIndicatorLog(system: feed.system)
        log.start()
        let receive = feed.connections[0].line
        receive(Self.line(#""scr:studio""#))
        receive(Line(
            text: #"Active activity attributions changed to ["aud:music", "scr:switcher", "scr:swit<…>"#,
            process: Self.controlCenter
        ))
        XCTAssertEqual(log.list, PrivacyIndicatorLog.List(
            bundles: [.screenRecording: ["studio", "switcher"], .systemAudio: ["music"]], isComplete: false
        ))
        receive(Self.line(#""scr:studio""#))
        XCTAssertEqual(log.list, PrivacyIndicatorLog.List(bundles: [.screenRecording: ["studio"]], isComplete: true))
    }

    func testTheNewestOldLineCountsOnlyUntilALiveOneCame() {
        let feed = Feed()
        let log = PrivacyIndicatorLog(system: feed.system)
        log.start()
        XCTAssertTrue(feed.searches.isEmpty)
        feed.connections[0].ready()
        feed.searches[0](Self.line(#""scr:b""#))
        XCTAssertEqual(log.list?.bundles, [.screenRecording: ["b"]])

        log.stop()
        log.start()
        feed.connections[1].ready()
        feed.connections[1].line(Self.line(""))
        feed.searches[1](Self.line(#""scr:b""#))
        XCTAssertEqual(log.list?.bundles, [:])
        feed.searches[1](nil)
        XCTAssertEqual(log.list?.bundles, [:])

        log.stop()
        log.start()
        feed.connections[2].ready()
        log.stop()
        feed.searches[2](Self.line(#""scr:b""#))
        XCTAssertNil(log.list)
    }

    func testTheListOutlivesItsReporterOnlyUntilTheNextOneIsAsked() {
        let feed = Feed()
        let log = PrivacyIndicatorLog(system: feed.system)
        log.start()
        feed.connections[0].line(Self.line(#""scr:b""#))
        feed.connections[0].line(Self.line(#""scr:b", "mic:a""#))
        XCTAssertEqual(feed.watched.map(\.process), [Self.controlCenter])
        for (attempt, answer) in [Self.line(#""scr:b""#, process: Self.controlCenter + 1), nil].enumerated() {
            let list = log.list?.bundles
            feed.watched[attempt].ended()
            XCTAssertEqual(feed.unwatched.count, attempt + 1)
            XCTAssertEqual(log.list?.bundles, list)
            XCTAssertEqual(log.list?.isComplete, false)
            XCTAssertEqual(feed.retries.last?.delay, PrivacyIndicatorLog.retryDelays.first)
            feed.retries[attempt].again()
            feed.connections[attempt + 1].ready()
            XCTAssertEqual(log.list?.bundles, list)
            feed.searches[attempt](answer)
            XCTAssertEqual(log.list?.bundles, answer.map { _ in [.screenRecording: ["b"]] })
        }
    }

    func testAnEndedStreamIsFollowedAgainAFewTimesAndEveryLineRenewsTheTries() {
        let feed = Feed()
        let log = PrivacyIndicatorLog(system: feed.system)
        log.start()
        feed.connections[0].line(Self.line(#""scr:b""#))
        feed.connections[0].line(nil)
        XCTAssertEqual(log.list?.bundles, [.screenRecording: ["b"]])
        XCTAssertEqual(feed.unwatched, [Self.controlCenter])
        feed.connections[0].line(Self.line(#""scr:late""#))
        XCTAssertEqual(log.list?.bundles, [.screenRecording: ["b"]])

        feed.retries[0].again()
        feed.connections[1].line(nil)
        feed.retries[1].again()
        feed.connections[2].line(Self.line(#""cam:c""#))
        XCTAssertEqual(log.list?.bundles, [.camera: ["c"]])
        let delays = PrivacyIndicatorLog.retryDelays
        XCTAssertEqual(feed.retries.map(\.delay), Array(delays.prefix(2)))

        for attempt in delays.indices {
            feed.connections[2 + attempt].line(nil)
            feed.retries[2 + attempt].again()
        }
        XCTAssertEqual(log.list?.bundles, [.camera: ["c"]])
        feed.connections[2 + delays.count].line(nil)
        XCTAssertNil(log.list)
        XCTAssertEqual(feed.retries.map(\.delay), Array(delays.prefix(2)) + delays)
        XCTAssertEqual(feed.closed, feed.connections.count)

        log.stop()
        log.start()
        feed.connections[3 + delays.count].line(nil)
        XCTAssertEqual(feed.retries.last?.delay, delays.first)
        let cancelled = feed.cancelledRetries
        log.stop()
        XCTAssertEqual(feed.cancelledRetries, cancelled + 1)
    }
}
