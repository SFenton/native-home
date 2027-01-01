import HassCore
import HassDesign
import ImageIO
import Foundation
#if canImport(Photos) && canImport(UIKit)
import Photos
#endif

enum StreamSnapshotSaver {
    enum Result: String, Equatable { case saved, denied, failed }
    static func save(frame: CGImage?, fallbackURL: URL?, pipeline: ImagePipeline = .shared) async -> Result {
        var data = frame.flatMap(jpeg)
        if data == nil, let url = fallbackURL { for await image in pipeline.images(for: url, maxPixel: 4096) { data = jpeg(image); break } }
        guard let data else { return .failed }
        #if canImport(Photos) && canImport(UIKit)
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return .denied }
        do { try await PHPhotoLibrary.shared().performChanges { PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil) }; return .saved } catch { return .failed }
        #else
        return .failed
        #endif
    }
    static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData(); guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
