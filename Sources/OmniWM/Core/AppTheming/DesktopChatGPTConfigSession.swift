// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

actor DesktopChatGPTConfigSession {
    static let shared = DesktopChatGPTConfigSession()

    private struct Key: Equatable {
        let home: URL
        let executable: URL
    }

    private let queue = DispatchSerialQueue(label: "com.barut.OmniWM.chatgpt.config", qos: .userInitiated)
    private let idleTimeout: Duration
    private var connection: (key: Key, server: ChatGPTConfigServer)?
    private var expires: ContinuousClock.Instant?
    private var idleTask: Task<Void, Never>?

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    init(idleTimeout: Duration = .seconds(10)) {
        self.idleTimeout = idleTimeout
    }

    isolated deinit {
        idleTask?.cancel()
        connection?.server.stop()
    }

    func apply(
        _ selection: DesktopThemeSelection, home: URL, executable: URL, expectedManagedDigest: String?
    ) throws -> DesktopChatGPTConfig.Result {
        try Task.checkCancellation()
        let key = Key(home: AppThemeOutputPolicy.resolve(home), executable: AppThemeOutputPolicy.resolve(executable))
        let deadline = ContinuousClock.now + .seconds(15)
        do {
            let (server, snapshot) = try read(key, deadline: deadline)
            let result = try DesktopChatGPTConfig.update(
                selection, home: key.home, expectedManagedDigest: expectedManagedDigest,
                server: server, initial: snapshot, deadline: deadline
            )
            retainUntilIdle()
            return result
        } catch {
            // A canceled read can still have a pending reply. Never reuse that stream.
            close()
            throw error
        }
    }

    private func read(
        _ key: Key, deadline: ContinuousClock.Instant
    ) throws -> (ChatGPTConfigServer, ChatGPTConfigServer.Read) {
        if let connection, connection.key == key, connection.server.isRunning, let expires, .now < expires {
            do {
                return (connection.server, try connection.server.read(deadline: deadline))
            } catch DesktopChatGPTConfig.Failure.unavailable {
                // Only a read was dispatched, so it can be retried on a fresh connection.
            }
        }
        close()
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw DesktopChatGPTConfig.Failure.unavailable }
        let server = try ChatGPTConfigServer(executable: key.executable, home: key.home)
        connection = (key, server)
        try server.initialize(deadline: deadline)
        return (server, try server.read(deadline: deadline))
    }

    private func retainUntilIdle() {
        idleTask?.cancel()
        let deadline = ContinuousClock.now + idleTimeout
        expires = deadline
        idleTask = Task.detached { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            await self?.expire(at: deadline)
        }
    }

    private func expire(at deadline: ContinuousClock.Instant) {
        if expires == deadline { close() }
    }

    private func close() {
        idleTask?.cancel()
        idleTask = nil
        expires = nil
        connection?.server.stop()
        connection = nil
    }
}
