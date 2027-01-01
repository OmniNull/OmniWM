// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMShellCore

extension ShellWidgetSurface {
    @discardableResult
    func updateDisplayContext(scale next: CGFloat) -> Bool {
        guard next.isFinite, next > 0 else { return false }
        var commands: [ShellLayerCommand] = []
        let changed = scale != next
        if changed {
            scale = next
            inputAppearances.removeAll(keepingCapacity: true)
            samples.removeAll(keepingCapacity: true)
            commands.append(.backingScale(next))
            if let text { commands += backingScaleCommands(text: text) }
        }
        if let text, !effects.isEmpty { commands += effectCommands(text: text, refresh: changed) }
        guard !commands.isEmpty else { return false }
        scene.submit(commands, animated: false)
        noteShaderFailure()
        if changed { onShapeChange?() }
        return true
    }

    static func drawable(_ space: CGColorSpace?) -> CGColorSpace? {
        space.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
    }

    func updateColorSpace(_ next: CGColorSpace?) {
        guard let next = Self.drawable(next), next != colorSpace else { return }
        colorSpace = next
        scene.submit(
            [.backingScale(scale, space: next)] + (text.map { backingScaleCommands(text: $0) } ?? []), animated: false
        )
    }

    func backingScaleCommands(text: ShellTextStore) -> [ShellLayerCommand] {
        var commands: [ShellLayerCommand] = []
        for handle in layout.core.elements(matching: { _ in true }) {
            let content = layout.core.content(of: handle)
            let paint = interactionPaint(handle)
            if paint.stroke.isVisible, paint.strokeWidth > 0 { commands.append(paintCommand(handle, paint)) }
            if content.isShaped {
                if let command = shapedTextCommand(handle, text: text, redraws: true) { commands.append(command) }
                continue
            }
            switch layout.core.kind(of: handle) {
            case .label,
                 .symbol,
                 .image:
                commands.append(textCommand(handle, text: text, content: TextPatch(
                    id: content.text, style: content.style, color: content.color,
                    maxWidth: content.maxWidth, lines: content.lines,
                    fontSmoothing: content.fontSmoothing
                )))
            case .bitmap:
                if content.resourceImageRef != 0 {
                    commands.append(resourceImageCommand(handle, content: content, text: text))
                }
            case .input,
                 .group,
                 .box,
                 .shader,
                 .progress,
                 .slider,
                 .path,
                 .glass,
                 .shape:
                break
            }
        }
        return commands + ownedInputCommands()
    }

    func shapedTextCommand(
        _ handle: ElementHandle, text: ShellTextStore, redraws: Bool = false
    ) -> ShellLayerCommand? {
        let content = layout.core.content(of: handle)
        let room = content.textRoom(in: content.wraps ? layout.core.layoutFrame(of: handle).width : .infinity)
        guard let picture = text.picture(
            layout.core.shapedText(of: handle), of: content, in: room, redraws: redraws
        ) else { return nil }
        return .shapedText(
            slot: handle.slot, picture, color: palette.color(content.color, default: .foreground),
            fontSmoothing: content.fontSmoothing, animation: animation(for: handle)
        )
    }
}
