// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMScriptHost
import OmniWMShellCore

extension ShellWidgetSurface {
    func textureURL(_ content: Content) -> URL? {
        guard content.textureRef != 0, let source = text?.string(content.textureRef) else { return nil }
        return assetURL(source) ?? ShellImageLibrary.resolve(source, in: directories)
    }

    func assetURL(_ source: String) -> URL? {
        try? ShellAsset(source, packages: assetFolders).url
    }

    func replaceAssets(_ folders: [String: URL]) {
        assetFolders = folders
        drawing += 1
    }

    func refreshAssets(at url: URL? = nil) {
        var commands: [ShellLayerCommand] = []
        if let text, !effects.isEmpty { commands += effectCommands(text: text, refresh: true) }
        for (slot, binding) in shaders where layout.core.contains(binding.handle)
            && (url == nil || binding.assetURL == url || binding.textureURL == url)
        {
            let content = layout.core.content(of: binding.handle)
            let nextURL = assetURL(binding.source)
            let textureURL = textureURL(content)
            guard url != nil || nextURL != binding.assetURL || textureURL != binding.textureURL else { continue }
            let program = resources.shaders.program(
                source: binding.source,
                directories: shaderDirectories,
                packages: assetFolders
            )
            shaders[slot]?.assetURL = nextURL
            shaders[slot]?.textureURL = textureURL
            guard !program.isCompiling || binding.program.pipeline == nil else { continue }
            shaders[slot]?.program = program
            programsChanged = true
            commands.append(.shader(
                slot: slot,
                program: program,
                input: shaderInput(layout.core.content(of: binding.handle))
            ))
        }
        for (slot, binding) in assetImages where layout.core.contains(binding.handle)
            && (url == nil || binding.url == url)
        {
            let nextURL = assetURL(binding.source)
            guard url != nil || nextURL != binding.url else { continue }
            assetImages[slot]?.url = nextURL
            guard let frames = resources.images.image(binding.source, folders: directories, packages: assetFolders)
            else {
                reportMissingPicture(binding.source)
                continue
            }
            guard frames !== binding.frames else { continue }
            assetImages[slot]?.frames = frames
            commands.append(.image(
                slot: slot,
                image: frames.frames.first,
                animation: animation(for: binding.handle),
                frames: frames
            ))
        }
        if !commands.isEmpty { scene.submit(commands, animated: animates && motionPolicy.animationsEnabled) }
        noteShaderFailure()
    }

    func imageCommand(
        _ handle: ElementHandle,
        _ string: String,
        color: Color,
        style: UInt32,
        text: ShellTextStore
    ) -> ShellLayerCommand? {
        switch layout.core.kind(of: handle) {
        case .symbol:
            return .picture(
                slot: handle.slot,
                symbolPicture(string, color: color, style: style),
                animation: animation(for: handle)
            )
        case .image:
            return .picture(slot: handle.slot, iconPicture(handle, text: text), animation: animation(for: handle))
        case .bitmap:
            let content = layout.core.content(of: handle)
            if content.resourceImageRef != 0 {
                assetImages.removeValue(forKey: handle.slot)
                return resourceImageCommand(handle, content: content, text: text)
            }
            forgetResourceImage(handle)
            if string.hasPrefix(ShellAsset.prefix) {
                let frames = resources.images.image(string, folders: directories, packages: assetFolders)
                if frames == nil { reportMissingPicture(string) }
                let displayed = frames ?? assetImages[handle.slot]?.frames
                assetImages[handle.slot] = AssetImageBinding(
                    handle: handle,
                    source: string,
                    url: assetURL(string),
                    frames: displayed
                )
                return .image(
                    slot: handle.slot,
                    image: displayed?.frames.first,
                    animation: animation(for: handle),
                    frames: displayed
                )
            }
            assetImages.removeValue(forKey: handle.slot)
            if let bitmap = resources.bitmap(string) {
                return .image(slot: handle.slot, image: bitmap, animation: animation(for: handle))
            }
            let frames = resources.images.image(string, folders: directories)
            if frames == nil { reportMissingPicture(string) }
            return .image(
                slot: handle.slot,
                image: frames?.frames.first,
                animation: animation(for: handle),
                frames: frames
            )
        default:
            return nil
        }
    }

    func reportMissingPicture(_ source: String) {
        guard onMissingPicture != nil, !source.hasPrefix(MediaController.artworkPrefix),
              let problem = resources.images.problem(with: source, folders: directories, packages: assetFolders)
        else { return }
        DispatchQueue.main.async { [weak self, drawing] in self?.report(problem, from: drawing) }
    }

    func report(_ problem: String, from source: Int) {
        if source == drawing { onMissingPicture?(problem) }
    }

    private func iconPicture(_ handle: ElementHandle, text: ShellTextStore) -> ShellPicture? {
        let content = layout.core.content(of: handle)
        let key = IconKey(
            source: content.iconSource,
            reference: text.string(content.iconSource == .bundle ? content.text : content.iconRef)
        )
        guard let icon = icons[key] ?? resources.icon(key.source, key.reference) else {
            guard content.placeholder != 0 else { return nil }
            return symbolPicture(text.string(content.placeholder), color: content.color, style: content.style)
        }
        icons[key] = icon
        return ShellPicture(
            source: .icon(icon, revision: resources.iconRevision),
            tint: content.color.isVisible || icon.isTemplate
                ? palette.color(content.color, default: .foreground) : nil
        )
    }

    private func symbolPicture(_ name: String, color: Color, style: UInt32) -> ShellPicture {
        let tint = palette.color(color, default: .foreground)
        switch name {
        case "omniwm":
            return ShellPicture(source: .mark(OmniWMBrandMark.statusTemplateSource), tint: tint)
        case "omniwm.lock":
            return ShellPicture(source: .lockedMark(OmniWMBrandMark.statusTemplateSource, tint: tint))
        default:
            return ShellPicture(source: .symbol(name: name, style: style), tint: tint, drawing: drawing)
        }
    }
}
