import MetalKit

@MainActor
final class Renderer: NSObject, MTKViewDelegate {
    let model: Controls
    let queue: MTLCommandQueue
    let kernels: [MTLComputePipelineState]
    let sprites, resolve: MTLRenderPipelineState
    let gridA, gridB, particles: MTLBuffer
    let linearSampler: MTLSamplerState
    let blueNoise: MTLTexture
    var cloud: MTLTexture?
    var state = [Float](repeating: 0, count: 16)
    var previous = CACurrentMediaTime()
    var lastReport = CACurrentMediaTime()
    var frames = 0
    var generation = 0
    let benchmark = Benchmark.enabled ? Benchmark() : nil
    let testing = CommandLine.arguments.contains("--smoke-test")

    init(device: MTLDevice, model: Controls, format: MTLPixelFormat) throws {
        self.model = model
        let url = Bundle.main.url(forResource: "Plume", withExtension: "metal")!
        let map = try Data(contentsOf: Bundle.main.url(forResource: "blue-noise", withExtension: "r8")!)
        guard map.count == 64*64 else { throw CocoaError(.fileReadCorruptFile) }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 64, height: 64, mipmapped: false)
        desc.usage = .shaderRead
        let noise = device.makeTexture(descriptor: desc)!
        map.withUnsafeBytes {
            noise.replace(region: MTLRegionMake2D(0,0,64,64), mipmapLevel: 0,
                          withBytes: $0.baseAddress!, bytesPerRow: 64)
        }
        blueNoise = noise
        let filter = MTLSamplerDescriptor()
        filter.minFilter = .linear
        filter.magFilter = .linear
        linearSampler = device.makeSamplerState(descriptor: filter)!
        let library = try device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)
        queue = device.makeCommandQueue()!
        kernels = try ["advect", "pressure", "projectField", "transport"].map {
            try device.makeComputePipelineState(function: library.makeFunction(name: $0)!)
        }
        func pipeline(_ vertex: String, _ fragment: String, additive: Bool) throws -> MTLRenderPipelineState {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: vertex)
            desc.fragmentFunction = library.makeFunction(name: fragment)
            let color = desc.colorAttachments[0]!
            color.pixelFormat = additive ? .rgba16Float : format
            color.isBlendingEnabled = additive
            color.destinationRGBBlendFactor = .one
            color.destinationAlphaBlendFactor = .one
            return try device.makeRenderPipelineState(descriptor: desc)
        }
        sprites = try pipeline("billboard", "deposit", additive: true)
        resolve = try pipeline("fullscreen", "resolveSmoke", additive: false)
        gridA = device.makeBuffer(length: 37632*16, options: .storageModePrivate)!
        gridB = device.makeBuffer(length: gridA.length, options: .storageModePrivate)!
        particles = device.makeBuffer(length: 70000*32, options: .storageModePrivate)!
        state[14] = 210
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { cloud = nil }

    func advance(_ command: MTLCommandBuffer, passes: Int) {
        let encoder = command.makeComputeCommandEncoder()!
        encoder.setBytes(state, length: 64, index: 0)
        encoder.setBuffer(particles, offset: 0, index: 3)
        func dispatch(_ kernel: Int, reverse: Bool = false) {
            encoder.setComputePipelineState(kernels[kernel])
            encoder.setBuffer(reverse ? gridB : gridA, offset: 0, index: 1)
            encoder.setBuffer(reverse ? gridA : gridB, offset: 0, index: 2)
            encoder.dispatchThreads(MTLSize(width: kernel == 3 ? 70000 : 37632, height: 1, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 128, height: 1, depth: 1))
        }
        dispatch(0)
        for i in 0..<passes { dispatch(1, reverse: i.isMultiple(of: 2)) }
        dispatch(2, reverse: true)
        dispatch(3)
        encoder.endEncoding()
    }

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable, let command = queue.makeCommandBuffer() else { return }
        let w = drawable.texture.width, h = drawable.texture.height
        // Soft billboards overlap heavily. Limit their raster cost independently
        // of the native drawable used for the grid, lighting and 10-bit output.
        let ratio = min(1.0, 1080.0 / Double(h))
        let sw = max(1, Int((Double(w)*ratio).rounded()))
        let sh = max(1, Int((Double(h)*ratio).rounded()))
        if cloud?.width != sw || cloud?.height != sh {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: sw, height: sh, mipmapped: false)
            desc.usage = [.renderTarget, .shaderRead]
            desc.storageMode = .private
            cloud = queue.device.makeTexture(descriptor: desc)
        }
        let now = CACurrentMediaTime()
        if generation != model.generation {
            generation = model.generation
            state = [Float](repeating: 0, count: 16)
        }
        let scale = min(Float(w)/29,Float(h)/68)*model.zoom
        state[1...9] = [model.lift,model.curl,model.wind,model.yaw,model.pitch,scale,model.density,Float(w),Float(h)]
        let passes = plume_frame(&state,16,Float(now-previous),!model.paused)
        previous = now
        let start = state[0]
        for i in 0..<Int(state[15]) {
            state[0] = start + Float(i)*state[10]
            advance(command, passes: Int(passes))
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = cloud
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0)
        pass.colorAttachments[0].storeAction = .store
        let smoke = command.makeRenderCommandEncoder(descriptor: pass)!
        smoke.setRenderPipelineState(sprites)
        smoke.setVertexBytes(state, length: 64, index: 0)
        smoke.setVertexBuffer(particles, offset: 0, index: 4)
        smoke.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 70000)
        smoke.endEncoding()
        pass.colorAttachments[0].texture = drawable.texture
        let screen = command.makeRenderCommandEncoder(descriptor: pass)!
        screen.setRenderPipelineState(resolve)
        screen.setFragmentBytes(state, length: 64, index: 0)
        screen.setFragmentSamplerState(linearSampler, index: 0)
        screen.setFragmentTexture(cloud, index: 0)
        screen.setFragmentTexture(blueNoise, index: 1)
        var step: Float = 1.0 / 1023.0
        screen.setFragmentBytes(&step, length: 4, index: 7)
        screen.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        screen.endEncoding()
        if testing && state[12] >= 240 { verify(command, drawable.texture) }
        benchmark?.record(drawable, command)
        command.present(drawable)
        command.commit()
        frames += 1
        if now-lastReport > 0.6 {
            model.fps = Int((Double(frames)/(now-lastReport)).rounded())
            frames = 0
            lastReport = now
        }
    }

    // Only runs invoked with --smoke-test read the GPU buffers back.
    func verify(_ command: MTLCommandBuffer, _ image: MTLTexture) -> Never {
        let row = (image.width*4 + 255) & ~255
        let pixels = queue.device.makeBuffer(length: row*image.height, options: .storageModeShared)!
        let readback = queue.device.makeBuffer(length: particles.length, options: .storageModeShared)!
        let blit = command.makeBlitCommandEncoder()!
        blit.copy(from: particles, sourceOffset: 0, to: readback, destinationOffset: 0, size: particles.length)
        blit.copy(from: image, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: image.width, height: image.height, depth: 1),
                  to: pixels, destinationOffset: 0, destinationBytesPerRow: row,
                  destinationBytesPerImage: pixels.length)
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { print(String(describing: command.error)); exit(1) }
        let points = readback.contents().bindMemory(to: SIMD4<Float>.self, capacity: 140000)
        var elevated = 0
        for i in 0..<70000 {
            let p = points[2*i]
            guard p.x.isFinite && p.y.isFinite && p.z.isFinite && p.w.isFinite else { exit(1) }
            if p.y > 10 { elevated += 1 }
        }
        // Sample the upper two thirds, away from the glowing emitter.
        guard image.pixelFormat == .bgr10a2Unorm else { exit(1) }
        let words = pixels.contents().bindMemory(to: UInt32.self, capacity: pixels.length/4)
        var levels = Set<UInt32>()
        var bright = 0
        for y in stride(from: 0,to: image.height*2/3,by: 4) {
            for x in stride(from: 0,to: image.width,by: 4) {
                let green = (words[y*(row/4)+x] >> 10) & 1023
                levels.insert(green)
                if green > 361 { bright += 1 }
            }
        }
        print("BGR10A2 · \(levels.count) green levels · \(bright) bright samples · \(queue.device.name) · \(elevated) elevated particles · \(model.fps) FPS")
        exit(elevated > 10000 && bright > 50 && levels.count > 256 ? 0 : 1)
    }
}
