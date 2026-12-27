// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Metal
import OmniWMShellCore
import QuartzCore

enum ShellSettingsPreviewResolution {
    static let maximumDimension = 4096
    static let maximumPixels = 4_194_304

    static func scale(size: CGSize, requested: CGFloat) -> CGFloat {
        min(
            requested,
            CGFloat(maximumDimension) / max(size.width, size.height),
            sqrt(CGFloat(maximumPixels) / (size.width * size.height))
        )
    }

    static func width(size: CGSize, scale: CGFloat) -> Int {
        max(1, Int(floor(size.width * scale)))
    }

    static func height(size: CGSize, scale: CGFloat) -> Int {
        max(1, Int(floor(size.height * scale)))
    }
}

actor ShellSettingsPreviewShader {
    static let shared = ShellSettingsPreviewShader()

    func render(
        pipeline: any MTLRenderPipelineState,
        input: ShellShaderInput,
        size: CGSize,
        scale: CGFloat
    ) async throws -> CGImage {
        try Task.checkCancellation()
        let scale = ShellSettingsPreviewResolution.scale(size: size, requested: scale)
        let width = ShellSettingsPreviewResolution.width(size: size, scale: scale)
        let height = ShellSettingsPreviewResolution.height(size: size, scale: scale)
        guard width > 0, height > 0, max(width, height) <= ShellShaderDrawer.maximumPixels,
              let device = ShellShaderGPU.device, let queue = ShellShaderGPU.queue,
              let source = ShellShaderTexture.make(input.image), let buffer = queue.makeCommandBuffer()
        else { throw ShellScriptFailure(kind: .runtime, message: "Metal could not render this preview.") }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw ShellScriptFailure(kind: .memory, message: "The preview shader texture could not be created.")
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw ShellScriptFailure(kind: .runtime, message: "The preview shader could not be encoded.")
        }
        var uniforms = input.uniforms(size: size, scale: scale, elapsed: 0, now: 0, transition: .settled)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ShellShaderUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            buffer.addCompletedHandler { completed in
                if completed.status == .completed {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: ShellScriptFailure(
                        kind: .runtime,
                        message: completed.error?.localizedDescription ?? "The preview GPU render failed."
                    ))
                }
            }
            buffer.commit()
        }
        try Task.checkCancellation()
        return try image(from: texture, width: width, height: height)
    }

    private func image(from texture: any MTLTexture, width: Int, height: Int) throws -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                  space: space, bitmapInfo: CGBitmapInfo(alpha: .premultipliedFirst, byteOrder: .order32Little),
                  provider: provider, decode: nil, shouldInterpolate: true,
                  intent: .defaultIntent
              )
        else { throw ShellScriptFailure(kind: .memory, message: "The preview shader image could not be created.") }
        return image
    }
}

@MainActor
enum ShellSettingsPreviewRaster {
    struct Image {
        let name: String
        let image: CGImage
        let size: CGSize
        var scale: CGFloat = 1
        var parts = ShellWidgetParts()
    }

    private struct Surface {
        let name: String
        let surface: ShellWidgetSurface
        let size: CGSize
    }

    static func render(
        _ trees: [ShellSettingsPreviewRenderer.Tree], theme: ShellTheme,
        dark: Bool, scale: CGFloat, limit: CGSize?, rootMaterial: Bool = true, barPalette: ShellPalette? = nil,
        fit: (([CGSize]) -> CGFloat)? = nil, onMissingPicture: (@MainActor (ShellMissingPicture) -> Void)? = nil
    ) async throws -> [Image] {
        let scale = limit.map { ShellSettingsPreviewResolution.scale(size: $0, requested: scale) } ?? scale
        let resources = ShellResources(
            motion: MotionPolicy(animationsEnabled: false),
            windowIcon: { icon(ShellSettingsPreviewSamples.bundle(ofWindow: $0)) },
            iconOverride: icon
        )
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSApplication.shared.effectiveAppearance
        resources.palette.refresh(theme: theme, appearance: appearance)
        var surfaces: [Surface] = []
        for tree in trees {
            try Task.checkCancellation()
            let text = ShellTextStore()
            text.ingest(tree.strings, count: tree.stringCount)
            let surface = ShellWidgetSurface(scale: scale, resources: resources, directories: tree.directories)
            surface.palette = barPalette ?? resources.palette
            surface.drawsRootMaterial = rootMaterial
            surface.assetFolders = tree.packages
            surface.onMissingPicture = onMissingPicture
            if let limit { surface.layout.setRootLimit(Size2(width: Float(limit.width), height: Float(limit.height))) }
            guard surface.layout.apply(tree.wire, text: text) else {
                throw ShellScriptFailure(kind: .runtime, message: "\(tree.name) has no renderable preview.")
            }
            let scale = ShellSettingsPreviewResolution.scale(size: surface.size, requested: scale)
            surface.updateDisplayContext(scale: scale)
            surface.view.appearance = appearance
            surface.view.setFrameSize(surface.size)
            await loadPictures(of: surface, text: text)
            var commands = surface.commands(text: text)
            let programs = surface.shaders.values.map(\.program) + surface.effects.values.map(\.program)
            await wait(for: programs, in: resources.shaders)
            try Task.checkCancellation()
            try await rasterizeShaders(in: &commands, surface: surface, scale: scale)
            await submit(commands + textInputs(of: surface, scale: scale), to: surface, scale: scale)
            let size = surface.size
            if size.width <= 0 || size.height <= 0 { continue }
            surfaces.append(Surface(name: tree.name, surface: surface, size: size))
        }
        let rasterScale = fit?(surfaces.map(\.size)) ?? scale
        var images: [Image] = []
        for entry in surfaces {
            try Task.checkCancellation()
            let image = try await raster(entry.surface.scene, size: entry.size, scale: scale)
            images.append(Image(
                name: entry.name,
                image: rasterScale < scale ? try reduced(image, size: entry.size, scale: rasterScale) : image,
                size: entry.size, scale: rasterScale, parts: entry.surface.layout.parts
            ))
        }
        return images
    }

    private static func reduced(_ image: CGImage, size: CGSize, scale: CGFloat) throws -> CGImage {
        let width = ShellSettingsPreviewResolution.width(size: size, scale: scale)
        let height = ShellSettingsPreviewResolution.height(size: size, scale: scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = ShellPictureStore.bitmap(width: width, height: height, space: space)
        else { throw ShellScriptFailure(kind: .memory, message: "The preview image could not be created.") }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let reduced = context.makeImage() else {
            throw ShellScriptFailure(kind: .memory, message: "The preview image could not be rendered.")
        }
        return reduced
    }

    private static func icon(_ bundle: String?) -> NSImage? {
        let path = switch bundle {
        case "com.apple.Safari": "/Applications/Safari.app"
        case "com.apple.Notes": "/System/Applications/Notes.app"
        case "com.apple.Terminal": "/System/Applications/Utilities/Terminal.app"
        case "com.apple.Music": "/System/Applications/Music.app"
        default: "/System/Library/CoreServices/Finder.app"
        }
        return NSWorkspace.shared.icon(forFile: path)
    }

    private static func rasterizeShaders(
        in commands: inout [ShellLayerCommand], surface: ShellWidgetSurface, scale: CGFloat
    ) async throws {
        for index in commands.indices {
            if case let .effect(_, input?) = commands[index] { _ = try pipeline(of: input.program) }
            guard case let .shader(slot, program?, input) = commands[index],
                  let binding = surface.shaders[slot]
            else { continue }
            let pipeline = try pipeline(of: program)
            let frame = CGRect(surface.layout.core.absoluteFrame(of: binding.handle))
            guard frame.width > 0, frame.height > 0 else {
                commands[index] = .image(slot: slot, image: nil, animation: nil)
                continue
            }
            let image = try await ShellSettingsPreviewShader.shared.render(
                pipeline: pipeline, input: input, size: frame.size, scale: scale
            )
            commands[index] = .image(slot: slot, image: image, animation: nil)
        }
    }

    private static func pipeline(of program: ShellShaderProgram) throws -> any MTLRenderPipelineState {
        guard let pipeline = program.pipeline else {
            throw ShellScriptFailure(kind: .runtime, message: program.failure ?? "The preview shader is unavailable.")
        }
        return pipeline
    }

    private static func loadPictures(of surface: ShellWidgetSurface, text: ShellTextStore) async {
        let library = surface.resources.images
        for handle in surface.layout.core.elements(matching: { $0.text != 0 || $0.textureRef != 0 }) {
            let content = surface.layout.core.content(of: handle)
            for source in [content.text, content.textureRef].map(text.string)
                where source.hasPrefix(ShellAsset.prefix)
                && ShellImageFrames.extensions.contains((source as NSString).pathExtension.lowercased())
            {
                _ = library.image(source, folders: surface.directories, packages: surface.assetFolders)
            }
        }
        guard library.isLoading else { return }
        await withCheckedContinuation { continuation in
            library.onLoad = {
                guard !library.isLoading else { return }
                library.onLoad = nil
                continuation.resume()
            }
        }
    }

    static func textInputs(of surface: ShellWidgetSurface, scale: CGFloat) -> [ShellLayerCommand] {
        surface.textInputs.flatMap { handle, input -> [ShellLayerCommand] in
            let shown = input.view.bounds
            guard !input.view.isHidden, let field = input.view.subviews.first,
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = ShellPictureStore.bitmap(
                      width: ShellSettingsPreviewResolution.width(size: shown.size, scale: scale),
                      height: ShellSettingsPreviewResolution.height(size: shown.size, scale: scale), space: space
                  )
            else { return [] }
            context.scaleBy(x: scale, y: scale)
            input.view.displayIgnoringOpacity(shown, in: NSGraphicsContext(cgContext: context, flipped: false))
            let picture = Int32.max - handle.slot
            return [
                .insert(slot: picture, parent: handle.slot, kind: .input, after: -1),
                .frame(slot: picture, rect: field.convert(shown, from: input.view), animation: nil),
                .image(slot: picture, image: context.makeImage(), animation: nil)
            ]
        }
    }

    private static func submit(
        _ commands: [ShellLayerCommand], to surface: ShellWidgetSurface, scale: CGFloat
    ) async {
        let scene = surface.scene
        guard !surface.effects.isEmpty, ShellShaderGPU.queue != nil else {
            return scene.submit(commands, animated: false)
        }
        let (frames, drawn) = AsyncStream.makeStream(of: ShellShaderDrawer.Frame.self)
        let effects = await withCheckedContinuation { continuation in
            ShellLayerScene.engineQueue.async {
                scene.shaders = ShellShaderDrawer(
                    scale: scale, container: scene.container, queue: ShellLayerScene.engineQueue
                ) { drawn.yield($0) }
            }
            scene.submit(commands, animated: false) {
                continuation.resume(returning: scene.effects.values.count { !$0.failed })
            }
        }
        for await frame in frames.prefix(effects) {
            ShellLayerScene.engineQueue.async { scene.shaders?.finish(frame) }
        }
    }

    static func wait(for programs: [ShellShaderProgram], in library: ShellShaderLibrary) async {
        guard programs.contains(where: \.isCompiling) else { return }
        await withCheckedContinuation { continuation in
            var resumed = false
            let completed: @MainActor () -> Void = {
                guard !resumed, !programs.contains(where: \.isCompiling) else { return }
                resumed = true
                continuation.resume()
            }
            library.onChange = completed
            library.onAssetChange = { _ in completed() }
        }
        library.onChange = nil
        library.onAssetChange = nil
    }

    static func raster(_ scene: ShellLayerScene, size: CGSize, scale: CGFloat) async throws -> CGImage {
        try Task.checkCancellation()
        let scale = ShellSettingsPreviewResolution.scale(size: size, requested: scale)
        let image: CGImage = try await withCheckedThrowingContinuation { continuation in
            ShellLayerScene.engineQueue.async {
                rasterNative(scene, size: size, scale: scale, continuation: continuation)
            }
        }
        try Task.checkCancellation()
        return image
    }

    private nonisolated static func rasterNative(
        _ scene: ShellLayerScene, size: CGSize, scale: CGFloat,
        continuation: CheckedContinuation<CGImage, any Error>
    ) {
        let width = ShellSettingsPreviewResolution.width(size: size, scale: scale)
        let height = ShellSettingsPreviewResolution.height(size: size, scale: scale)
        let layer = scene.container
        let previous = layer.superlayer
        let index = previous?.sublayers?.firstIndex(of: layer) ?? 0
        let restore = {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.removeFromSuperlayer()
            previous?.insertSublayer(layer, at: UInt32(index))
            CATransaction.commit()
        }
        do {
            let root = rasterRoot(layer, size: size, scale: scale)
            let raster = try ShellLayerRaster(root: root, width: width, height: height)
            scene.rasterKeptForNextPicture = raster
            let marker = try raster.encode()
            let id = UUID()
            scene.rasterCompletions[id] = { failure in
                let result: Result<CGImage, any Error>
                do {
                    if let failure { throw failure }
                    result = .success(try raster.image())
                } catch {
                    result = .failure(error)
                }
                restore()
                continuation.resume(with: result)
            }
            marker.addCompletedHandler { completed in
                let failure = completed.status == .completed ? nil : ShellScriptFailure(
                    kind: .runtime, message: completed.error?.localizedDescription ?? "The preview GPU render failed."
                )
                ShellLayerScene.engineQueue.async {
                    scene.rasterCompletions.removeValue(forKey: id)?(failure)
                }
            }
            marker.commit()
        } catch {
            restore()
            continuation.resume(throwing: error)
        }
    }

    private nonisolated static func rasterRoot(_ layer: CALayer, size: CGSize, scale: CGFloat) -> CALayer {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let root = CALayer()
        root.frame = CGRect(
            x: 0, y: 0, width: ShellSettingsPreviewResolution.width(size: size, scale: scale),
            height: ShellSettingsPreviewResolution.height(size: size, scale: scale)
        )
        root.isGeometryFlipped = true
        let holder = CALayer()
        holder.anchorPoint = .zero
        holder.bounds = CGRect(origin: .zero, size: size)
        holder.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        root.addSublayer(holder)
        holder.addSublayer(layer)
        return root
    }
}
