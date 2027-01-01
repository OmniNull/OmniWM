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
            let input = reportedInput(content)
            guard !program.isCompiling || binding.program.pipeline == nil else { continue }
            shaders[slot]?.program = program
            programsChanged = true
            commands.append(.shader(slot: slot, program: program, input: input))
        }
        commands += fileImageCommands {
            url == nil ? $0.isAsset && assetURL($0.source) != $0.url : $0.url == url
        }
        if !commands.isEmpty { scene.submit(commands, animated: animates && motionPolicy.animationsEnabled) }
        noteShaderFailure()
    }

    func retryMissingFiles() {
        let missesTexture = shaders.values.contains {
            $0.textureURL == nil && layout.core.contains($0.handle) && layout.core.content(of: $0.handle)
                .textureRef != 0
        }
        if missesTexture { refreshAssets() }
        let commands = fileImageCommands { $0.frames == nil && !$0.isAsset }
        if !commands.isEmpty { scene.submit(commands, animated: animates && motionPolicy.animationsEnabled) }
    }

    private func fileImageCommands(where isOutdated: (FileImageBinding) -> Bool) -> [ShellLayerCommand] {
        var commands: [ShellLayerCommand] = []
        for (slot, binding) in fileImages where layout.core.contains(binding.handle) && isOutdated(binding) {
            let next = fileImage(binding.source, on: binding.handle, showing: binding.frames)
            fileImages[slot] = next
            guard next.frames !== binding.frames else { continue }
            commands.append(imageCommand(next))
        }
        return commands
    }

    private func imageCommand(_ binding: FileImageBinding) -> ShellLayerCommand {
        .image(
            slot: binding.handle.slot, image: binding.frames?.frames.first, animation: animation(for: binding.handle),
            frames: binding.frames, playback: playback(layout.core.paint(of: binding.handle))
        )
    }

    func shows(_ picture: ShellMissingPicture) -> Bool {
        guard let text else { return false }
        return layout.core.elements(matching: { _ in true }).contains { handle in
            let content = layout.core.content(of: handle)
            let source: UInt32? = switch layout.core.kind(of: handle) {
            case .symbol: picture.isSymbol ? content.text : nil
            case .image: picture.isSymbol ? content.placeholder : nil
            case .bitmap: picture.isSymbol ? nil : content.text
            case .shader: picture.isSymbol ? nil : content.textureRef
            default: nil
            }
            return source.map { text.string($0) == picture.source } == true
        }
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
            let previous = fileImages.removeValue(forKey: handle.slot)
            if content.resourceImageRef != 0 { return resourceImageCommand(handle, content: content, text: text) }
            forgetResourceImage(handle)
            if let bitmap = resources.bitmap(string) {
                return .image(slot: handle.slot, image: bitmap, animation: animation(for: handle))
            }
            let binding = fileImage(string, on: handle, showing: previous?.handle == handle ? previous?.frames : nil)
            fileImages[handle.slot] = binding
            return imageCommand(binding)
        default:
            return nil
        }
    }

    private func fileImage(
        _ source: String, on handle: ElementHandle, showing shown: ShellImageFrames?
    ) -> FileImageBinding {
        let picture = resources.images.picture(source, folders: directories, packages: assetFolders)
        let isAsset = source.hasPrefix(ShellAsset.prefix)
        if isAsset || picture.frames == nil { reportMissingPicture(source) }
        let kept = isAsset ? shown : nil
        return FileImageBinding(handle: handle, source: source, url: picture.url, frames: picture.frames ?? kept)
    }

    func reportedInput(_ content: Content) -> ShellShaderInput {
        let input = shaderInput(content)
        if content.textureRef != 0, let source = text?.string(content.textureRef),
           input.image == nil || source.hasPrefix(ShellAsset.prefix)
        {
            reportMissingPicture(source)
        }
        return input
    }

    private func reportMissingPicture(_ source: String) {
        guard onMissingPicture != nil, !source.hasPrefix(MediaController.artworkPrefix),
              pictureProblem(source) != nil
        else { return }
        DispatchQueue.main.async { [weak self, drawing] in
            guard let self, let problem = pictureProblem(source) else { return }
            report(ShellMissingPicture(file: source, problem: problem), from: drawing)
        }
    }

    private func pictureProblem(_ source: String) -> String? {
        resources.images.problem(with: source, folders: directories, packages: assetFolders)
    }

    func report(_ picture: ShellMissingPicture, from source: Int) {
        if source == drawing { onMissingPicture?(picture) }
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
