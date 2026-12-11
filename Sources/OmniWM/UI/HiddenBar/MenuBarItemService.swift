// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

private final class LockedRunLoopJobSet: @unchecked Sendable {
    private let lock = NSLock()
    private var jobs: [ObjectIdentifier: RunLoopJob] = [:]

    func insert(_ job: RunLoopJob) {
        lock.lock()
        jobs[ObjectIdentifier(job)] = job
        lock.unlock()
    }

    func remove(_ job: RunLoopJob) {
        lock.lock()
        jobs[ObjectIdentifier(job)] = nil
        lock.unlock()
    }

    func cancelAll() {
        lock.lock()
        let cancelled = Array(jobs.values)
        jobs.removeAll()
        lock.unlock()
        for job in cancelled {
            job.cancel()
        }
    }
}

@MainActor
final class MenuBarItemService {
    private var itemThread: Thread?
    private var activationThread: Thread?
    private var hitTestThread: Thread?
    private var watch: MenuBarMenuWatch?
    private var stopped = true
    private var epoch = 0
    private let inFlightJobs = LockedRunLoopJobSet()

    var isRunning: Bool {
        !stopped
    }

    func start() {
        guard stopped else { return }
        stopped = false
        epoch += 1
    }

    func resolveItems(
        candidates: [MenuBarAppCandidate],
        bundleIDs: Set<String>,
        allowEmptyBundleIDs: Set<String>
    ) async -> MenuBarItemResolution {
        guard !stopped else { return .empty }
        let epoch = self.epoch
        nonisolated(unsafe) let worker = menuItemThread()
        let jobs = inFlightJobs
        let resolution = (try? await worker.runInLoop(timeout: .seconds(5)) { job -> MenuBarItemResolution in
            jobs.insert(job)
            defer { jobs.remove(job) }
            return try MenuBarItemLocator.resolveItems(
                candidates: candidates,
                bundleIDs: bundleIDs,
                allowEmptyBundleIDs: allowEmptyBundleIDs,
                job: job
            )
        }) ?? .empty
        guard isCurrent(epoch) else { return .empty }
        return resolution
    }

    func activate(
        candidates: [MenuBarItemActivationCandidate],
        target: ResolvedMenuBarItem,
        settles: Bool = true,
        dispatched: MenuBarItemDispatch? = nil
    ) async -> MenuBarItemActivation {
        guard !stopped else { return .unavailable }
        let epoch = self.epoch
        nonisolated(unsafe) let worker = menuActivationThread()
        let jobs = inFlightJobs
        let activation = (try? await worker.runInLoop(timeout: .milliseconds(2200)) { job -> MenuBarItemActivation in
            jobs.insert(job)
            defer { jobs.remove(job) }
            return try MenuBarItemLocator.activate(
                candidates: candidates, target: target, settles: settles, dispatched: dispatched, job: job
            )
        }) ?? .unavailable
        guard isCurrent(epoch) else { return .unavailable }
        return activation
    }

    func isHitTarget(
        _ target: ResolvedMenuBarItem,
        before deadline: ContinuousClock.Instant,
        retrying: Bool
    ) async -> Bool {
        let timeout = ContinuousClock.now.duration(to: deadline)
        guard !stopped, timeout > .zero else { return false }
        let epoch = self.epoch
        let worker = hitTestThread ?? makeThread(name: "OmniWM-MenuBarHitTest")
        hitTestThread = worker
        let jobs = inFlightJobs
        let retryDeadline = retrying ? deadline : nil
        let matches = (try? await worker.runInLoop(timeout: timeout) { job in
            jobs.insert(job)
            defer { jobs.remove(job) }
            return MenuBarItemLocator.isHitTarget(target, retryingUntil: retryDeadline, job: job)
        }) ?? false
        return matches && ContinuousClock.now < deadline && !Task.isCancelled && isCurrent(epoch)
    }

    func isMenuOpen(ownerPIDs: Set<pid_t>) async -> Bool? {
        guard !stopped else { return nil }
        let epoch = self.epoch
        let menuBarFrames = NSScreen.screens.map { screen in
            Self.menuBarFrame(
                frame: screen.frame, visibleFrame: screen.visibleFrame,
                safeAreaTop: screen.safeAreaInsets.top, thickness: NSStatusBar.system.thickness
            )
        }
        let menuOpen = await Task.detached(priority: .userInitiated) {
            HiddenBarMenuGuard.isAnyMenuOpen(menuOwnerPIDs: ownerPIDs, menuBarFrames: menuBarFrames)
        }.value
        guard !Task.isCancelled, isCurrent(epoch) else { return nil }
        return menuOpen
    }

    func perform<T: Sendable>(
        timeout: Duration = .seconds(2),
        _ body: @Sendable @escaping (RunLoopJob) throws -> T
    ) async -> T? {
        guard !stopped else { return nil }
        let epoch = self.epoch
        let jobs = inFlightJobs
        let value = try? await menuItemThread().runInLoop(timeout: timeout) { job -> T in
            jobs.insert(job)
            defer { jobs.remove(job) }
            return try body(job)
        }
        guard isCurrent(epoch) else { return nil }
        return value
    }

    func watchMenus(
        of pid: pid_t,
        watch: MenuBarMenuWatch,
        arming arm: @escaping @Sendable (MenuBarMenuWatch, pid_t) -> Bool = { $0.arm(pid: $1) }
    ) async -> Bool {
        guard !stopped else { return false }
        let epoch = self.epoch
        self.watch = watch
        let armed = (try? await menuItemThread().runInLoop(
            onUndeliveredSuccess: { if $0 { watch.end() } },
            { _ in arm(watch, pid) }
        )) ?? false
        guard armed, isCurrent(epoch) else {
            end(watch)
            return false
        }
        return true
    }

    func bound(_ watch: MenuBarMenuWatch) {
        onItemThread { watch.bound() }
    }

    func end(_ watch: MenuBarMenuWatch) {
        if self.watch === watch { self.watch = nil }
        onItemThread { watch.end() }
    }

    func post(_ body: @escaping @Sendable () -> Void) {
        guard !stopped else { return }
        menuItemThread().runInLoopAsync { _ in body() }
    }

    private func onItemThread(_ body: @escaping @Sendable () -> Void) {
        guard let itemThread else { return body() }
        itemThread.runInLoopAsync { _ in body() }
    }

    static func menuBarFrame(frame: CGRect, visibleFrame: CGRect, safeAreaTop: CGFloat, thickness: CGFloat) -> CGRect {
        let height = max(thickness, max(safeAreaTop, frame.maxY - visibleFrame.maxY))
        return ScreenCoordinateSpace.toWindowServer(rect: CGRect(
            x: frame.minX, y: frame.maxY - height, width: frame.width, height: height
        ))
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        inFlightJobs.cancelAll()
        let watch = self.watch
        self.watch = nil
        itemThread?.runInLoopAsync { _ in
            watch?.end()
            CFRunLoopStop(CFRunLoopGetCurrent())
        }
        let threads = [activationThread, hitTestThread].compactMap { $0 }
        itemThread = nil
        activationThread = nil
        hitTestThread = nil
        for thread in threads {
            thread.runInLoopAsync { _ in
                CFRunLoopStop(CFRunLoopGetCurrent())
            }
        }
    }

    private func isCurrent(_ epoch: Int) -> Bool {
        !stopped && self.epoch == epoch
    }

    private func menuItemThread() -> Thread {
        if let itemThread {
            return itemThread
        }
        let thread = makeThread(name: "OmniWM-MenuBarItems")
        itemThread = thread
        return thread
    }

    private func menuActivationThread() -> Thread {
        if let activationThread {
            return activationThread
        }
        let thread = makeThread(name: "OmniWM-MenuBarActivation")
        activationThread = thread
        return thread
    }

    private func makeThread(name: String) -> Thread {
        let thread = Thread {
            let port = NSMachPort()
            RunLoop.current.add(port, forMode: .default)
            CFRunLoopRun()
        }
        thread.name = name
        thread.start()
        return thread
    }
}
