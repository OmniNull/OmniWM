// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import OmniWMScriptHost
import OmniWMShellCore
import QuartzCore

extension ShellWidgetSurface {
    private static let sliderTrack = Color(
        red: 0,
        green: 0,
        blue: 0,
        alpha: 0,
        role: UInt16(ShellRole.foreground.rawValue + 1) | UInt16(51) << 8
    )

    func patchCommands(text: ShellTextStore) -> [ShellLayerCommand] {
        let revealTime = clock()
        var commands = closingReveals(at: revealTime)
        commands.reserveCapacity(layout.patches.count)
        appendLayerPatches(text: text, to: &commands)
        if fileImages.contains(where: { !layout.core.contains($0.value.handle) }) {
            fileImages = fileImages.filter { layout.core.contains($0.value.handle) }
        }
        if shaders.contains(where: { !layout.core.contains($0.value.handle) }) {
            shaders = shaders.filter { layout.core.contains($0.value.handle) }
            programsChanged = true
        }
        commands += revealCommands(at: revealTime)
        commands += ownedContentCommands(text: text)
        return commands
    }

    private func appendLayerPatches(text: ShellTextStore, to commands: inout [ShellLayerCommand]) {
        for index in 0 ..< layout.patches.count {
            switch layout.patches.op(at: index) {
            case let .insert(handle, parent, kind, after):
                if kind == .input { insertTextInput(handle) }
                if kind == .shape { glassShapeHandles.append(handle) }
                commands.append(.insert(
                    slot: handle.slot, parent: parent.slot, kind: kind, after: after.slot,
                    identity: layerIdentity(handle, parent: parent, kind: kind)
                ))
            case let .remove(handle):
                forget(handle)
                commands.append(.remove(slot: handle.slot))
            case let .move(handle, _, after):
                commands.append(.move(slot: handle.slot, after: after.slot))
            case let .setFrame(handle, rect):
                commands.append(frameCommand(handle, rect))
            case let .setPaint(handle, paint):
                trackMask(handle, masks: paint.masks)
                commands.append(paintCommand(handle, paint))
            case let .setText(handle, id, style, color, maxWidth, lines, fontSmoothing):
                appendTextPatch(
                    handle,
                    content: .init(
                        id: id,
                        style: style,
                        color: color,
                        maxWidth: maxWidth,
                        lines: lines,
                        fontSmoothing: fontSmoothing
                    ),
                    text: text, to: &commands
                )
            case let .setShapedText(handle):
                if let command = shapedTextCommand(handle, text: text) {
                    appendGlyphShadowPatch(handle, to: &commands)
                    commands.append(command)
                }
            case let .setScroll(handle, offset, vertical):
                commands.append(.scroll(slot: handle.slot, origin: Self.scrollOrigin(offset, vertical: vertical)))
            case let .setPath(handle):
                commands.append(pathCommand(handle, text: text))
            case let .setShader(handle):
                commands.append(shaderCommand(handle, text: text))
            case let .setGlass(handle):
                commands.append(glassCommand(handle, text: text))
            case let .setValue(handle, value, color):
                commands.append(valueCommand(handle, value: value, color: color))
            }
        }
    }

    private func appendTextPatch(
        _ handle: ElementHandle, content: TextPatch, text: ShellTextStore, to commands: inout [ShellLayerCommand]
    ) {
        guard layout.core.kind(of: handle) != .input else { return }
        appendGlyphShadowPatch(handle, to: &commands)
        commands.append(textCommand(handle, text: text, content: content))
    }

    private func appendGlyphShadowPatch(_ handle: ElementHandle, to commands: inout [ShellLayerCommand]) {
        guard palette.barContrast != nil else { return }
        let paint = interactionPaint(handle)
        if barGlyphShadow(handle, paint: paint) != nil { commands.append(paintCommand(handle, paint)) }
    }

    func layerIdentity(_ handle: ElementHandle, parent: ElementHandle, kind: ElementKind) -> ShellLayerIdentity? {
        let key = layout.core.key(of: handle)
        return key == 0 ? nil : ShellLayerIdentity(parent: parent, key: key, kind: kind)
    }

    private func ownedContentCommands(text: ShellTextStore) -> [ShellLayerCommand] {
        updateTextInputs()
        var commands = ownedInputCommands()
        commands += effectCommands(text: text)
        commands += effectNeutralCommands()
        return commands
    }

    struct TextPatch {
        let id: UInt32
        let style: UInt32
        let color: Color
        let maxWidth: Float
        let lines: UInt8
        let fontSmoothing: Bool
    }

    func textCommand(_ handle: ElementHandle, text: ShellTextStore, content: TextPatch) -> ShellLayerCommand {
        let string = text.string(content.id)
        return imageCommand(handle, string, color: content.color, style: content.style, text: text) ?? .text(
            slot: handle.slot,
            text: string,
            style: content.style,
            color: palette.color(content.color, default: .foreground),
            maxWidth: CGFloat(content.maxWidth),
            lines: Int(content.lines),
            fontSmoothing: content.fontSmoothing,
            animation: animation(for: handle)
        )
    }

    private func forget(_ handle: ElementHandle) {
        glassShapeHandles.removeAll { !layout.core.contains($0) }
        forgetResourceImage(handle)
        removeTextInput(handle)
        if shaders.removeValue(forKey: handle.slot) != nil { programsChanged = true }
        fileImages.removeValue(forKey: handle.slot)
        paths.removeValue(forKey: handle.slot)
        forgetShape(handle)
    }

    private func pathCommand(_ handle: ElementHandle, text: ShellTextStore) -> ShellLayerCommand {
        let path = layerPath(layout.core.content(of: handle), text: text)
        paths[handle.slot] = path
        fittedPaths.removeValue(forKey: handle.slot)
        return .path(slot: handle.slot, path, animation: animation(for: handle))
    }

    private func shaderCommand(_ handle: ElementHandle, text: ShellTextStore) -> ShellLayerCommand {
        let content = layout.core.content(of: handle)
        let source = text.string(content.text)
        let known = shaders[handle.slot].flatMap { $0.source == source ? $0.program : nil }
        if known == nil { programsChanged = true }
        let program = known
            ?? resources.shaders.program(source: source, directories: shaderDirectories, packages: assetFolders)
        shaders[handle.slot] = ShaderBinding(
            handle: handle,
            source: source,
            program: program,
            assetURL: assetURL(source),
            textureURL: textureURL(content)
        )
        return .shader(slot: handle.slot, program: program, input: reportedInput(content))
    }

    private func glassCommand(_ handle: ElementHandle, text: ShellTextStore) -> ShellLayerCommand {
        let content = layout.core.content(of: handle)
        return .glass(
            slot: handle.slot,
            ShellGlassContent(
                kind: layout.core.kind(of: handle),
                recipe: text.string(content.text),
                shape: content.glassShape,
                paint: layerPaint(handle, layout.core.paint(of: handle)),
                params: content.params,
                follow: content.glassFollow == 0 ? nil : content.glassFollowFixedRadius ? .fixed : .scaled,
                spectrumMotion: motionPolicy.snapshot()
            ),
            animation: geometryAnimation(for: handle)
        )
    }

    private func frameCommand(_ handle: ElementHandle, _ rect: OmniWMShellCore.Rect) -> ShellLayerCommand {
        var frame = CGRect(rect)
        if handle == layout.core.rootHandle {
            frame.origin.x -= view.barOffset.x
            frame.origin.y -= view.barOffset.y
        }
        return .frame(slot: handle.slot, rect: frame, animation: geometryAnimation(for: handle))
    }

    private func valueCommand(_ handle: ElementHandle, value: UInt32, color: Color) -> ShellLayerCommand {
        .value(
            slot: handle.slot,
            fraction: CGFloat(value) / 1000,
            color: palette.color(color, default: .accent),
            track: palette.color(Self.sliderTrack),
            animation: animation(for: handle)
        )
    }

    private func geometryAnimation(for handle: ElementHandle) -> ShellAnimation? {
        let inherits = layout.core.kind(of: handle) == .shape && layout.core.content(of: handle).motion == 0
        let owner = reflowedTarget(of: handle) ?? (inherits ? layout.core.parent(of: handle) : handle)
        return layout.core.contains(owner) && !followSuppressesAnimation(of: handle) ? animation(for: owner) : nil
    }

    private func layerPath(_ content: Content, text: ShellTextStore) -> ShellLayerPath {
        let box = content.params
        return ShellLayerPath(
            path: parsedPath(content.text, text: text),
            viewBox: box.z > 0 && box.w > 0
                ? CGRect(x: CGFloat(box.x), y: CGFloat(box.y), width: CGFloat(box.z), height: CGFloat(box.w))
                : nil,
            evenOdd: content.evenOdd
        )
    }

    private func parsedPath(_ id: UInt32, text: ShellTextStore) -> ShellPathData? {
        guard id != 0 else { return nil }
        let source = text.string(id)
        if let cached = pathCache[source] {
            return cached
        }
        let path = ShellPath.parse(source)
        if pathCache.count >= Self.pathCacheLimit {
            pathCache.removeAll()
        }
        pathCache[source] = path
        return path
    }

    var loops: Bool {
        motionPolicy.animationsEnabled && !Self.savesPower
    }

    func playback(_ paint: Paint) -> ShellPlayback? {
        loops || paint.loopPaused ? ShellPlayback(speed: Double(paint.speed), paused: paint.loopPaused) : nil
    }

    func shaderInput(_ content: Content) -> ShellShaderInput {
        let animates = loops
        let rate = content.audio && content.rate == 0 ? 30 : Int(content.rate)
        return ShellShaderInput(
            values: content.params,
            rate: animates ? min(rate, 60) : 0,
            colors: palette.shaderColors,
            audio: content.audio,
            image: content.textureRef == 0 ? nil : text.flatMap {
                resources.images.image($0.string(content.textureRef), folders: directories, packages: assetFolders)?
                    .frames.first
            }
        )
    }

    static func motion(of content: Content, hover: Bool) -> ShellMotion? {
        ShellMotion(wire: hover && content.hoverMotion != 0 ? content.hoverMotion : content.motion)
    }

    var rootAnimation: ShellAnimation? {
        let root = layout.core.rootHandle
        guard motionPolicy.animationsEnabled, root != .none else { return nil }
        return animation(for: root)
    }

    func animation(for handle: ElementHandle, hover: Bool = false, press: Bool = false) -> ShellAnimation? {
        let content = layout.core.content(of: handle)
        let pressed = press && content.pressMotion != 0
        let hovered = !pressed && hover && content.hoverMotion != 0
        let wire = pressed ? content.pressMotion : hovered ? content.hoverMotion : content.motion
        let reference = pressed ? content.pressMotionCurveRef : hovered ? 0 : content.motionCurveRef
        guard wire != 0 || reference != 0, manipulation?.target != handle,
              !followSuppressesAnimation(of: handle) else { return nil }
        let curveWire = pressed ? content.pressMotionCurve : hovered ? 0 : content.motionCurve
        let motion: ShellMotion?
        let curve: ShellCurve?
        switch curveWire == ShellCurve.custom && reference != 0 ? text?.motion(reference) : nil {
        case let .spring(spring):
            motion = spring
            curve = nil
        case let .curve(custom):
            motion = ShellMotion(wire: wire)
            curve = custom
        case nil:
            motion = ShellMotion(wire: wire)
            curve = ShellCurve(wire: curveWire, custom: nil)
        }
        return motion.map {
            ShellAnimation(
                motion: $0,
                speed: motionPolicy.animationSpeed,
                curve: curve,
                trails: !hover && !press && content.trail
            )
        }
    }

    func paintCommand(
        _ handle: ElementHandle,
        _ paint: Paint,
        hover: Bool = false,
        press: Bool = false
    ) -> ShellLayerCommand {
        .paint(
            slot: handle.slot,
            layerPaint(handle, paint),
            animation: animation(for: handle, hover: hover, press: press)
        )
    }

    private func layerPaint(_ handle: ElementHandle, _ paint: Paint) -> ShellLayerPaint {
        var paint = handle == pressed && pressInside ? Self
            .pressedPaint(paint, by: layout.core.content(of: handle)) : paint
        if paint.material >= OMNI_MATERIAL_POPOVER,
           (handle == layout.core.rootHandle && !drawsRootMaterial) || paint.material == OMNI_MATERIAL_CLEAR
        {
            paint.material = 0
        }
        let opaque = paint.material > 0 && Self.reducesTransparency
        let glass = layout.core.kind(of: handle) == .glass
        let glyphShadow = barGlyphShadow(handle, paint: paint)
        return ShellLayerPaint(
            fill: opaque ? palette.color(paint.fill, default: .surface) : palette.color(paint.fill)
                ?? (glass ? ShellLayerScene.clear : nil),
            border: palette.color(paint.stroke),
            borderWidth: CGFloat(paint.strokeWidth),
            radius: CGFloat(paint.cornerRadius),
            opacity: paint.opacity,
            scale: CGFloat(paint.scale),
            shadow: palette.color(paint.shadow) ?? glyphShadow ?? (glass ? ShellLayerScene.clear : nil),
            shadowRadius: glyphShadow == nil ? CGFloat(paint.shadowRadius) : ShellBarContrast.shadowRadius,
            material: opaque ? 0 : paint.material,
            blurRadius: CGFloat(paint.blurRadius),
            saturation: CGFloat(paint.saturation),
            enter: ShellEnter(
                paint.enter,
                path: text.flatMap { parsedPath(paint.enter.path, text: $0) },
                curve: paint.enter.curveRef == 0 ? nil : text?.string(paint.enter.curveRef)
            ),
            masks: paint.masks,
            rotation: CGFloat(paint.rotate) * .pi / 180,
            quarter: layout.core.content(of: handle).style & OMNI_STYLE_QUARTER != 0,
            loop: loops && !paint.loopPaused && paint.loop != 0 ? text
                .flatMap { ShellLoop($0.string(paint.loop)) } : nil,
            playback: playback(paint),
            appear: presence(paint.appear, for: handle),
            exit: presence(paint.exit, for: handle),
            reveal: reveal(paint.reveal),
            morph: morph(paint.morph),
            frameSize: CGRect(layout.core.layoutFrame(of: handle)).size,
            marquee: layout.core.content(of: handle).marquee && loops,
            pulse: paint.pulse == 0 ? nil : text.flatMap { ShellPulseRecipe($0.string(paint.pulse)) },
            shadowOffset: CGSize(width: CGFloat(paint.shadowOffsetX), height: CGFloat(paint.shadowOffsetY)),
            gradient: paint.gradientSpecified
                ? [paint.gradientFrom, paint.gradientTo].map { palette.color($0) ?? $0.cgColor } : nil
        )
    }
}
