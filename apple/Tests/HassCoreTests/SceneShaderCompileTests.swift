import Foundation
import HassDesign
import Metal
import Testing

struct SceneShaderCompileTests {
    private struct Uniforms {
        var size: SIMD2<Float>; var time: Float; var from: Int32; var to: Int32; var mixing: Float
        var fromTop: SIMD3<Float>; var fromBottom: SIMD3<Float>; var toTop: SIMD3<Float>; var toBottom: SIMD3<Float>
    }
    @Test func metalCompilesAllPresets() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            withKnownIssue("Metal is unavailable on this host; the scene shader render check cannot run.") {
                Issue.record("No Metal device")
            }
            return
        }
        let library = try await device.makeLibrary(source: SceneShaderSource.metal, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "sceneVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "sceneFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        let pipeline = try await device.makeRenderPipelineState(descriptor: descriptor)
        #expect(pipeline.maxTotalThreadsPerThreadgroup >= 0)
        let queue = try #require(device.makeCommandQueue())
        let texture = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 32, height: 32, mipmapped: false)
        texture.usage = [.renderTarget]
        texture.storageMode = .shared
        let target = try #require(device.makeTexture(descriptor: texture))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        func rgb(_ value: HassRGB) -> SIMD3<Float> { let c = value.dark; return SIMD3(Float(c.red), Float(c.green), Float(c.blue)) }
        for kind in Int32(0)..<10 {
            var frames: [[UInt8]] = []
            for time in [Float(0), 4, 9, 244] {
                let command = try #require(queue.makeCommandBuffer()), encoder = try #require(command.makeRenderCommandEncoder(descriptor: pass))
                let palette = ScenePalette.palette(kind: kind)
                var uniforms = Uniforms(size: SIMD2(32, 32), time: time, from: kind, to: kind, mixing: 1,
                    fromTop: rgb(palette.top), fromBottom: rgb(palette.bottom), toTop: rgb(palette.top), toBottom: rgb(palette.bottom))
                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding(); command.commit(); await command.completed()
                var bytes = [UInt8](repeating: 0, count: 32 * 32 * 4)
                target.getBytes(&bytes, bytesPerRow: 32 * 4, from: MTLRegionMake2D(0, 0, 32, 32), mipmapLevel: 0)
                let luminance = stride(from: 0, to: bytes.count, by: 4).map { index -> Double in
                    let b = Double(bytes[index]) / 255, g = Double(bytes[index + 1]) / 255, r = Double(bytes[index + 2]) / 255
                    return 0.2126 * pow(r, 2.2) + 0.7152 * pow(g, 2.2) + 0.0722 * pow(b, 2.2)
                }.max() ?? 0
                #expect(luminance <= 0.18)
                frames.append(bytes)
            }
            let difference = zip(frames[0], frames[3]).map { abs(Int($0) - Int($1)) }.max() ?? 0
            #expect(difference <= 1)
        }
    }
}
