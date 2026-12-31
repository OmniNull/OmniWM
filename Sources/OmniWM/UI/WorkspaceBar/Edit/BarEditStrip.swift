// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class BarEditStrip {
    struct Key: Equatable {
        let trial: String
        let monitor: Monitor
        let dark: Bool
        let generation: UInt64
    }

    let key: Key
    private let registry: OwnedWindowRegistry
    private var task: Task<Void, Never>?
    private var sample: BarStyleSample?
    private var panel: NoticePanel?

    init(key: Key, registry: OwnedWindowRegistry) {
        self.key = key
        self.registry = registry
    }

    func load(for editor: BarEditor, ready: @escaping () -> Void) {
        task = Task { [weak self, key, weak editor] in
            guard let editor else { return }
            do {
                let desktop = editor.desktop
                let config = try await desktop.configuration.previewConfig(profile: key.trial)
                try Task.checkCancellation()
                let sample = try await BarStyleSample.render(
                    config: config, settings: desktop.settings.workspaceBar,
                    monitor: key.monitor, dark: key.dark, generation: key.generation
                )
                guard let self, !Task.isCancelled, editor.trial == key.trial,
                      editor.monitor == key.monitor.id else { return }
                self.sample = sample
                ready()
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, editor.trial == key.trial, editor.monitor == key.monitor.id else { return }
                let problem = (error as? ShellScriptFailure)?.message ?? error.localizedDescription
                editor.desktop.problem = "Couldn’t preview \(editor.desktop.configuration.styleTitle(key.trial)). \(problem)"
            }
        }
    }

    func show(beside bar: PopupAttachment, visible: CGRect) -> BarStyleSample.Placement? {
        guard let sample else { return nil }
        let placement = sample.placed(beside: bar, on: key.monitor.frame, visible: visible)
        if let panel {
            if panel.frame != placement.frame { panel.setFrame(placement.frame, display: true) }
            return placement
        }
        let panel = NoticePanel(
            contentRect: placement.frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.contentView = BarStyleStripView(sample: sample)
        registry.register(panel, surfaceId: "workspace-bar-style-preview", policy: SurfacePolicy(
            kind: .utility, hitTestPolicy: .passthrough, capturePolicy: .excluded,
            suppressesManagedFocusRecovery: false
        ))
        self.panel = panel
        panel.orderFrontRegardless()
        return placement
    }

    func close() {
        task?.cancel()
        task = nil
        if let panel {
            registry.unregister(panel)
            panel.orderOut(nil)
            panel.close()
            self.panel = nil
        }
        sample = nil
    }
}

@MainActor
private final class BarStyleStripView: NSView {
    let sample: BarStyleSample

    init(sample: BarStyleSample) {
        self.sample = sample
        super.init(frame: CGRect(origin: .zero, size: sample.natural.size))
    }

    required init?(coder _: NSCoder) {
        nil
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.draw(sample.image, in: bounds)
        let edge: CGRectEdge = switch sample.edge {
        case .below: .minYEdge
        case .above: .maxYEdge
        case .right: .maxXEdge
        case .left: .minXEdge
        }
        context.setFillColor(NSColor.systemBlue.cgColor)
        context.fill(bounds.divided(atDistance: 2, from: edge).slice)
    }
}

extension BarEditLayer {
    func preview(on monitor: Monitor, beside bar: PopupAttachment, visible: CGRect) -> BarStyleSample.Placement? {
        guard let trial = editor.trial else {
            strip?.close()
            strip = nil
            return nil
        }
        let key = BarEditStrip.Key(
            trial: trial, monitor: monitor,
            dark: WorkspaceBarManager.isDark(NSApplication.shared.effectiveAppearance),
            generation: editor.desktop.configuration.sourceGeneration
        )
        if strip?.key != key {
            strip?.close()
            let next = BarEditStrip(key: key, registry: registry)
            strip = next
            next.load(for: editor) { [weak self] in self?.onReattach?() }
        }
        return strip?.show(beside: bar, visible: visible)
    }
}
