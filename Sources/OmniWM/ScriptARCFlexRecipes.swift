// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

#if OMNIWM_SCRIPT_ARC_AUDIT
    import AppKit
    import Foundation
    import OmniWMScriptHost
    import ScriptARCCounters

    private actor FlexRecipeAuditClock {
        private var sleepers: [Duration: CheckedContinuation<Void, Never>] = [:]
        private var observers: [Duration: CheckedContinuation<Void, Never>] = [:]
        private var fired: Set<Duration> = []

        func wait(_ interval: Duration) async throws {
            if fired.contains(interval) {
                script_arc_finish()
                throw CancellationError()
            }
            await withCheckedContinuation { continuation in
                precondition(sleepers.updateValue(continuation, forKey: interval) == nil)
                observers.removeValue(forKey: interval)?.resume()
            }
            script_arc_follow_timer()
        }

        func fire(_ interval: Duration) async {
            if sleepers[interval] == nil {
                await withCheckedContinuation { continuation in
                    precondition(observers.updateValue(continuation, forKey: interval) == nil)
                }
            }
            precondition(fired.insert(interval).inserted)
            sleepers.removeValue(forKey: interval)!.resume()
        }
    }

    @MainActor
    private struct FlexRecipeARCWorkload {
        private static let recipeName = "recipe-arc"
        private static let recipeLoadCommand = "Flex recipe ARC load"
        private static let recipeIdleCommand = "Flex recipe ARC idle"
        private static let chord = "Control+Option+F"
        private static let modeListener = #"omniwm.on("keybinds.submap", function(e) assert(e.name == "normal") end)"#
        private static let sampleCount = 101
        private static let recipeIterations = 64 * 1024
        private static let userTimerSeconds = Double(OMNI_CONFIG_TIMER_MINIMUM_SECONDS)
        private static let recipeTimerSeconds = userTimerSeconds * 2

        let fixture: ScriptARCFixture
        let userQueue: ConfigScriptCallbackQueue
        let recipeQueue: ConfigScriptCallbackQueue?
        let key: HotkeyCommand
        let timerClock: FlexRecipeAuditClock

        init(directory: URL, withRecipe: Bool, latency: Bool) async throws {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let timerClock = FlexRecipeAuditClock()
            let store = FlexRecipeStore(
                configDirectory: directory.appendingPathComponent("config", isDirectory: true),
                stateDirectory: directory
            )
            let fixture = try ScriptARCFixture(
                directory: directory, recipeStore: store, timerSleep: { try await timerClock.wait($0) }
            )
            let source = """
            omniwm.keymap.set("\(Self.chord)", function(c) assert(c.windowId and c.workspace) end)
            \(Self.modeListener)
            \(latency ? "" : Self.timer(seconds: Self.userTimerSeconds))
            """
            let mask = fixture.controller.settings.hyperKeyModifiers.carbonMask
            let evaluation = try await fixture.loader.evaluate(Data(source.utf8), hyperMask: mask)
            let script = fixture.script
            fixture.controller.configScript = script
            precondition(script.apply(.init(versions: [:], result: .success(evaluation)), hyperMask: mask))
            guard let userQueue = script.callbackQueue else { throw ScriptARCError("Missing user audit queue") }
            await userQueue.waitForAuditPark()

            var recipeQueue: ConfigScriptCallbackQueue?
            if withRecipe {
                let recipe = try Self.installRecipe(in: store, latency: latency)
                try script.turnOnRecipe(await script.prepareRecipe(recipe))
                guard let queue = script.recipeCallbackQueue(recipe.name) else {
                    throw ScriptARCError("Missing recipe audit queue")
                }
                await queue.waitForAuditPark()
                recipeQueue = queue
            }
            self.fixture = fixture
            self.userQueue = userQueue
            self.recipeQueue = recipeQueue
            key = try fixture.binding(Self.chord)
            self.timerClock = timerClock
        }

        private static func timer(seconds: Double) -> String {
            "omniwm.timer({everySeconds=\(seconds)}, function() end)"
        }

        private static func installRecipe(in store: FlexRecipeStore, latency: Bool) throws -> FlexRecipe {
            let version = "1.0.0"
            let folder = store.folder(for: recipeName, version: version)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let canonical = folder.resolvingSymlinksInPath().standardizedFileURL
            let source = """
            \(Self.modeListener)
            omniwm.command("\(recipeLoadCommand)", function()
                local sum = 0
                for i = 1, \(recipeIterations) do sum += i end
                assert(sum == \(recipeIterations * (recipeIterations + 1) / 2))
            end)
            \(latency ? "omniwm.command(\"\(recipeIdleCommand)\", function() end)" : timer(seconds: recipeTimerSeconds))
            """
            let entry = FlexRecipeStore.entryName
            let data = Data(source.utf8)
            try data.write(to: canonical.appendingPathComponent(entry))
            let files = [ShellStyleFile(path: entry, data: data, executable: false)]
            let payload = ShellStylePayload(name: recipeName, source: "catalog:audit/\(recipeName)", files: files)
            try ShellStyleInstaller.writeReceipt(
                for: payload, version: version, catalog: nil, hashes: [entry: ShellStyleInstaller.digest(data)],
                to: canonical.appendingPathComponent(ShellStyleInstaller.receiptName)
            )
            guard let receipt = try ShellStyleInstaller.receipt(in: canonical) else {
                throw ScriptARCError("Missing audit recipe receipt")
            }
            let recipe = FlexRecipe(
                name: recipeName,
                version: version,
                folder: canonical,
                receipt: receipt,
                enabled: false
            )
            try store.add(recipe)
            return recipe
        }

        func counts() async throws {
            let scope = recipeQueue == nil ? "user" : "joined"
            for report in [false, true] {
                precondition(fixture.key(key, measured: true) == .executed)
                try await fixture.finishWorker(seed: false)
                if report { script_arc_report("recipe/\(scope)-press", "key/idle", 1) }

                if let recipeQueue {
                    try await measureEvent(
                        userQueue,
                        excluding: recipeQueue,
                        route: "recipe/joined-event-user",
                        report: report
                    )
                    try await measureEvent(
                        recipeQueue,
                        excluding: userQueue,
                        route: "recipe/joined-event-recipe",
                        report: report
                    )
                } else {
                    try await measureEvent(userQueue, route: "recipe/user-event", report: report)
                }
            }
            await timerClock.fire(.seconds(Self.userTimerSeconds))
            await userQueue.generation.waitForTimers()
            if let diagnostic = fixture.script.diagnostic { throw ScriptARCError(diagnostic) }
            script_arc_report("recipe/\(scope)-user-timer", "timer/empty", 1)
            if let recipeQueue {
                await timerClock.fire(.seconds(Self.recipeTimerSeconds))
                await recipeQueue.generation.waitForTimers()
                script_arc_report("recipe/joined-recipe-timer", "timer/empty", 1)
                try await measureEventAfterRecipeTurnsOff()
            }
        }

        private func measureEventAfterRecipeTurnsOff() async throws {
            let mask = fixture.controller.settings.hyperKeyModifiers.carbonMask
            let evaluation = try await fixture.loader.evaluate(Data(Self.modeListener.utf8), hyperMask: mask)
            let script = fixture.script
            precondition(script.apply(.init(versions: [:], result: .success(evaluation)), hyperMask: mask))
            guard let survivingQueue = script.callbackQueue
            else { throw ScriptARCError("Missing reloaded audit queue") }
            await survivingQueue.waitForAuditPark()
            try script.turnOffRecipe(Self.recipeName)
            for report in [false, true] {
                try await measureEvent(survivingQueue, route: "recipe/post-off-event", report: report)
            }
        }

        private func measureEvent(
            _ queue: ConfigScriptCallbackQueue, excluding otherQueue: ConfigScriptCallbackQueue? = nil,
            route: String, report: Bool
        ) async throws {
            script_arc_begin()
            ConfigScriptEventObservers.modeChanged(.normal, controller: fixture.controller)
            script_arc_end()
            precondition(queue.hasPendingWork)
            if let otherQueue { precondition(otherQueue.hasPendingWork) }
            try await fixture.measureWorker(seed: false, queue: queue, excluding: otherQueue)
            if report { script_arc_report(route, "event/keybinds.submap", 1) }
        }

        func latency() async throws {
            let scope = recipeQueue == nil ? "user" : "joined"
            await latencyBatch(scope, load: false)
            if recipeQueue != nil {
                await latencyBatch("recipe-busy", load: true)
                try await reloadBatch()
                try await reloadPressBatch()
            }
        }

        private func reloadPressBatch() async throws {
            let script = fixture.script
            guard let recipe = script.recipeStore?.enabled.first else { throw ScriptARCError("Missing audit recipe") }
            var times: [UInt64] = []
            times.reserveCapacity(Self.sampleCount)
            for _ in 0 ... Self.sampleCount {
                await fixture.holdInFlight(Self.recipeIdleCommand)
                var reload: Task<PreparedFlexRecipe, any Error>?
                await withCheckedContinuation { (started: CheckedContinuation<Void, Never>) in
                    script.onRecipePreparationStarted = { _ in
                        script.onRecipePreparationStarted = nil
                        started.resume()
                    }
                    reload = Task { try await script.prepareInstalledRecipe(recipe, restoring: true) }
                }
                let start = DispatchTime.now().uptimeNanoseconds
                precondition(fixture.key(key, measured: false) == .executed)
                script_arc_release_entry()
                await userQueue.waitForAuditPark()
                times.append(DispatchTime.now().uptimeNanoseconds - start)
                guard let reload else { throw ScriptARCError("Missing audit reload") }
                script.discardRecipe(try await reload.value)
                await recipeQueue?.waitForAuditPark()
                script_arc_finish_entry()
            }
            Self.report("recipe-reload-press", times)
        }

        private func reloadBatch() async throws {
            let script = fixture.script
            guard let recipe = script.recipeStore?.enabled.first else { throw ScriptARCError("Missing audit recipe") }
            var times: [UInt64] = []
            times.reserveCapacity(Self.sampleCount)
            for _ in 0 ... Self.sampleCount {
                let start = DispatchTime.now().uptimeNanoseconds
                let prepared = try await script.prepareInstalledRecipe(recipe, restoring: true)
                times.append(DispatchTime.now().uptimeNanoseconds - start)
                script.discardRecipe(prepared)
            }
            Self.report("recipe-reload", times)
        }

        private static func report(_ scope: String, _ times: [UInt64]) {
            let sorted = times.dropFirst().sorted()
            let p95 = Int((Double(sorted.count) * 0.95).rounded(.up)) - 1
            print(
                "recipe-latency \(scope) samples=\(sorted.count) median-ns=\(sorted[sorted.count / 2]) "
                    + "p95-ns=\(sorted[p95]) max-ns=\(sorted.last!)"
            )
        }

        private func latencyBatch(_ scope: String, load: Bool) async {
            var times: [UInt64] = []
            times.reserveCapacity(Self.sampleCount)
            for _ in 0 ... Self.sampleCount {
                if load { await fixture.holdInFlight(Self.recipeLoadCommand) }
                let start = DispatchTime.now().uptimeNanoseconds
                precondition(fixture.key(key, measured: false) == .executed)
                if load { script_arc_release_entry() }
                await userQueue.waitForAuditPark()
                times.append(DispatchTime.now().uptimeNanoseconds - start)
                if load {
                    await recipeQueue?.waitForAuditPark()
                    script_arc_finish_entry()
                }
            }
            Self.report(scope, times)
        }
    }

    @MainActor
    package func runScriptARCFlexRecipes(in directory: URL, latency: Bool) async throws {
        _ = NSApplication.shared
        if !latency { script_arc_install() }

        for withRecipe in [false, true] {
            let folder = directory.appendingPathComponent(withRecipe ? "joined" : "user", isDirectory: true)
            let workload = try await FlexRecipeARCWorkload(directory: folder, withRecipe: withRecipe, latency: latency)
            defer { workload.fixture.script.stop() }
            if latency {
                try await workload.latency()
                if let diagnostic = workload.fixture.script.diagnostic { throw ScriptARCError(diagnostic) }
            } else {
                try await workload.counts()
            }
        }
    }
#endif
