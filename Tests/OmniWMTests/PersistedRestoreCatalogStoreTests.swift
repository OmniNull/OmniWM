// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class PersistedRestoreCatalogStoreTests: XCTestCase {
    func testTerminationKeepsOnlyWindowsClosedWithinTheGracePeriod() throws {
        let harness = Harness()
        let closedEarlier = try Self.entry(pid: 41, windowId: 1)
        let openAtQuit = try Self.entry(pid: 41, windowId: 2)

        harness.store.noteWindowDeparted(Self.token(of: closedEarlier), entry: closedEarlier)
        harness.clock.now += .seconds(10)
        harness.store.noteWindowDeparted(Self.token(of: openAtQuit), entry: openAtQuit)
        harness.clock.now += .seconds(1)
        XCTAssertEqual(harness.savedEntries(), [])
        harness.store.noteProcessTerminated(pid: 41)

        XCTAssertEqual(harness.savedEntries(), [openAtQuit])
    }

    func testTerminationSupersedesTheOlderRestoreStateItsWindowsReplace() throws {
        let bootEntry = try Self.entry(pid: 40, windowId: 1, title: "Window 4")
        let otherWindowBootEntry = try Self.entry(pid: 39, windowId: 5)
        let otherBundleBootEntry = try Self.entry(pid: 40, windowId: 2, bundleId: "com.example.other")
        let harness = Harness(bootCatalog: PersistedWindowRestoreCatalog(
            entries: [bootEntry, otherWindowBootEntry, otherBundleBootEntry]
        ))
        let previousLaunch = try Self.entry(pid: 41, windowId: 3)
        let latestLaunch = try Self.entry(pid: 42, windowId: 4)

        harness.store.noteWindowDeparted(Self.token(of: previousLaunch), entry: previousLaunch)
        harness.store.noteProcessTerminated(pid: 41)
        harness.clock.now += .seconds(60)
        harness.store.noteWindowDeparted(Self.token(of: latestLaunch), entry: latestLaunch)
        harness.store.noteProcessTerminated(pid: 42)

        XCTAssertEqual(harness.savedEntries(), [latestLaunch])
        XCTAssertEqual(
            harness.store.supersededBootEntries,
            [PersistedWindowRestoreConsumptionKey(entry: bootEntry)]
        )
    }

    func testAnotherProcessQuittingKeepsAWindowStillWaitingForItsOwnProcessToQuit() throws {
        let harness = Harness()
        let quitFirst = try Self.entry(pid: 41, windowId: 1)
        let quitLast = try Self.entry(pid: 42, windowId: 2)

        harness.store.noteWindowDeparted(Self.token(of: quitLast), entry: quitLast)
        harness.store.noteWindowDeparted(Self.token(of: quitFirst), entry: quitFirst)
        harness.store.noteProcessTerminated(pid: 41)
        harness.clock.now += .seconds(1)
        harness.store.noteProcessTerminated(pid: 42)

        XCTAssertEqual(harness.savedEntries(), [quitLast])
    }

    func testProcessWithAReusedPidDoesNotExtendAnEarlierDeparture() throws {
        let harness = Harness()
        let earlier = try Self.entry(pid: 41, windowId: 1, bundleId: "com.example.other")
        let later = try Self.entry(pid: 41, windowId: 2)

        harness.store.noteWindowDeparted(Self.token(of: earlier), entry: earlier)
        harness.store.noteProcessTerminated(pid: 41)
        harness.clock.now += .seconds(100)
        harness.store.noteWindowDeparted(Self.token(of: later), entry: later)
        harness.store.noteProcessTerminated(pid: 41)
        harness.clock.now += .seconds(30)

        XCTAssertEqual(harness.savedEntries(), [later])
    }

    func testTerminationWithoutRecentWindowsKeepsTheBundlesBootEntries() throws {
        let bootEntry = try Self.entry(pid: 40, windowId: 1)
        let harness = Harness(bootCatalog: PersistedWindowRestoreCatalog(entries: [bootEntry]))
        let closedEarlier = try Self.entry(pid: 41, windowId: 2)

        harness.store.noteWindowDeparted(Self.token(of: closedEarlier), entry: closedEarlier)
        harness.clock.now += .seconds(60)
        harness.store.noteProcessTerminated(pid: 41)

        XCTAssertEqual(harness.savedEntries(), [])
        XCTAssertEqual(harness.store.consumedBootEntries, [])
    }

    func testDepartedEntryIsClaimableForTwoMinutesAfterItsOwnerTerminates() throws {
        let harness = Harness()
        let departed = try Self.entry(pid: 41, windowId: 1)
        harness.store.noteWindowDeparted(Self.token(of: departed), entry: departed)
        harness.store.noteProcessTerminated(pid: 41)

        harness.clock.now += .seconds(120)
        XCTAssertEqual(harness.store.claimableDepartedEntries, [departed])
        XCTAssertTrue(harness.store.hasRestoreCandidates)

        harness.clock.now += .nanoseconds(1)
        XCTAssertEqual(harness.store.claimableDepartedEntries, [])
        XCTAssertFalse(harness.store.hasRestoreCandidates)
    }

    func testSavedCatalogDropsAnAppThatQuitMoreThanTwoMinutesBeforeTheSave() throws {
        let harness = Harness()
        let quitEarlier = try Self.entry(pid: 41, windowId: 1, bundleId: "com.example.earlier")
        let quitRecently = try Self.entry(pid: 42, windowId: 2)

        harness.store.noteWindowDeparted(Self.token(of: quitEarlier), entry: quitEarlier)
        harness.store.noteProcessTerminated(pid: 41)
        harness.clock.now += .seconds(100)
        harness.store.noteWindowDeparted(Self.token(of: quitRecently), entry: quitRecently)
        harness.store.noteProcessTerminated(pid: 42)
        harness.clock.now += .seconds(30)

        XCTAssertEqual(harness.savedEntries(), [quitRecently])
    }

    func testOnlyClaimsOfBootEntriesAreRecordedAsConsumedBootEntries() throws {
        let bootEntry = try Self.entry(pid: 40, windowId: 1, bundleId: "com.example.other")
        let harness = Harness(bootCatalog: PersistedWindowRestoreCatalog(entries: [bootEntry]))
        let departed = try Self.entry(pid: 41, windowId: 2)
        harness.store.noteWindowDeparted(Self.token(of: departed), entry: departed)
        harness.store.noteProcessTerminated(pid: 41)

        harness.store.noteConsumed(
            PersistedWindowRestoreConsumptionKey(entry: departed),
            by: WindowToken(pid: 42, windowId: 3)
        )
        harness.store.noteConsumed(
            PersistedWindowRestoreConsumptionKey(entry: bootEntry),
            by: WindowToken(pid: 43, windowId: 4)
        )

        XCTAssertEqual(harness.store.consumedBootEntries, [PersistedWindowRestoreConsumptionKey(entry: bootEntry)])
    }

    private static func token(of entry: PersistedWindowRestoreEntry) -> WindowToken {
        WindowToken(pid: entry.identity?.pid ?? 0, windowId: entry.identity?.windowId ?? 0)
    }

    private static func entry(
        pid: pid_t,
        windowId: Int,
        bundleId: String = "com.example.app",
        title: String? = nil
    ) throws -> PersistedWindowRestoreEntry {
        let metadata = ManagedReplacementMetadata(
            bundleId: bundleId,
            workspaceId: WorkspaceDescriptor.ID(),
            mode: .tiling,
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: title ?? "Window \(windowId)",
            windowLevel: 0,
            parentWindowId: nil,
            frame: nil
        )
        return try PersistedWindowRestoreEntry(
            key: XCTUnwrap(PersistedWindowRestoreKey(metadata: metadata)),
            identity: XCTUnwrap(
                PersistedWindowRestoreIdentity(token: WindowToken(pid: pid, windowId: windowId), metadata: metadata)
            ),
            restoreIntent: PersistedRestoreIntent(
                workspaceName: "2",
                topologyProfile: TopologyProfile(monitors: []),
                preferredMonitor: nil,
                floatingFrame: nil,
                normalizedFloatingOrigin: nil,
                restoreToFloating: false,
                rescueEligible: false
            )
        )
    }
}

@MainActor
private final class Harness {
    final class Clock {
        var now = ContinuousClock.now
    }

    final class SavedCatalog {
        var latest: PersistedWindowRestoreCatalog?
    }

    let clock = Clock()
    let store: PersistedRestoreCatalogStore
    private let saved = SavedCatalog()

    init(bootCatalog: PersistedWindowRestoreCatalog = .empty) {
        let saved = saved
        store = PersistedRestoreCatalogStore(
            bootCatalog: bootCatalog,
            buildSnapshot: { RestoreCatalogBuildSnapshot(entries: []) },
            save: { saved.latest = $0 }
        )
        let clock = clock
        store.now = { clock.now }
    }

    func savedEntries() -> [PersistedWindowRestoreEntry] {
        store.flushNow()
        return saved.latest?.entries ?? []
    }
}
