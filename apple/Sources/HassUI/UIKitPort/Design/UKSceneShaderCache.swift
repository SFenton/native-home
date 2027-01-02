#if os(iOS)
import HassDesign
import Metal

/// A process-wide, off-main compile. The gradient is shown while this task is pending.
actor UKSceneShaderCache {
    static let shared = UKSceneShaderCache()
    struct Ready: @unchecked Sendable {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let pipeline: MTLRenderPipelineState
    }
    enum Outcome: Sendable { case ready(Ready), noDevice, failed(String) }
    private var task: Task<Outcome, Never>?

    func outcome() async -> Outcome {
        if let task { return await task.value }
        let task = Task.detached(priority: .userInitiated) { await Self.build() }
        self.task = task
        return await task.value
    }

    private static func build() async -> Outcome {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return .noDevice }
        do {
            let library = try await device.makeLibrary(source: SceneShaderSource.metal, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "sceneVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "sceneFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            let pipeline = try await device.makeRenderPipelineState(descriptor: descriptor)
            return .ready(Ready(device: device, queue: queue, pipeline: pipeline))
        } catch { return .failed(String(describing: error)) }
    }
}
#endif
