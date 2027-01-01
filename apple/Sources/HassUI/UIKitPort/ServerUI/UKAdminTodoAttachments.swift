#if os(iOS)
import HassCore
import UIKit

/// Adapts the generic attachment picker to the admin To-Do session's image-only validation and upload boundary.
@MainActor final class UKAdminTodoAttachments: UIView {
    private let picker: UKAttachmentsView
    private let session: any ServerUIAttachmentFormSession
    private let report: (any Error) -> Void
    private var shown: [AdminTodoUpload.Image]?
    private var ids: [String] = []
    static func identifiers(_ images: [AdminTodoUpload.Image], previous: [AdminTodoUpload.Image], ids: [String]) -> [String] {
        var old = previous, oldIDs = ids, next: [String] = []
        for image in images {
            if let index = old.firstIndex(of: image), oldIDs.indices.contains(index) { next.append(oldIDs[index]); old.remove(at: index); oldIDs.remove(at: index) }
            else { next.append(UUID().uuidString) }
        }
        return next
    }
    init(session: any ServerUIAttachmentFormSession, page: UIViewController, report: @escaping (any Error) -> Void) {
        self.session = session; self.report = report
        picker = UKAttachmentsView(config: .init(sources: ["photos"], accept: AdminTodoUpload.mimeTypes.sorted(), maxFiles: AdminTodoUpload.maxImages, maxFileBytes: 15_728_640, addLabel: "Add Images", operation: "upload"), identifier: "adminTodo.images", buttonIdentifier: "adminTodo.images") { _ in }
        super.init(frame: .zero)
        addSubview(picker); picker.ukPin(to: self)
        picker.rows { file, remove in UKAdminTodoImageRowView(image: .init(data: file.data, filename: file.filename, mimeType: file.contentType), onRemove: remove) }
        picker.actions(retry: { _ in }, remove: { [weak self] id in
            guard let self, let index = self.ids.firstIndex(of: id) else { return }
            do { var images = session.images; guard images.indices.contains(index) else { return }; images.remove(at: index); try session.beginReadingImages(); try session.finishReadingImages(images, failure: nil); self.update() } catch { report(error) }
        })
        picker.batch(start: { try session.beginReadingImages() }, end: { [weak self] files, error in
            guard let self else { return }
            do {
                if let error { try session.finishReadingImages(nil, failure: error.localizedDescription); report(error); return }
                if files.isEmpty { try session.finishReadingImages(nil, failure: nil); return }
                let images = files.enumerated().map { index, file in AdminTodoUpload.Image(data: file.data, filename: "image-\(index + 1).\(file.contentType == "image/jpeg" ? "jpg" : file.contentType == "image/png" ? "png" : "webp")", mimeType: file.contentType) }
                try session.finishReadingImages(images, failure: nil); self.update()
            } catch { report(error) }
        })
        update()
    }
    required init?(coder: NSCoder) { fatalError() }
    func update() {
        isUserInteractionEnabled = !session.isBusy
        guard shown != session.images else { return }
        let nextIDs = Self.identifiers(session.images, previous: shown ?? [], ids: ids)
        shown = session.images; ids = nextIDs
        picker.show(session.images.enumerated().map { index, image in .init(id: ids[index], identity: "", data: image.data, contentType: image.mimeType, filename: image.filename) }, failed: nil)
    }
}
#endif
