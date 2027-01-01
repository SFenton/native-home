#if os(iOS)
import HassCore
import PhotosUI
import UIKit
import UniformTypeIdentifiers

@MainActor
final class UKAttachmentsView: UIStackView, PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
    private let config: ServerUIFormFlow.Attachments
    private let add: (ServerUIUploadPayload) -> Void
    private let identifier: String
    private var rows: [String: UIView] = [:]
    private var retry: ((String) -> Void)?
    private var remove: ((String) -> Void)?
    private var pickStart: (() throws -> Void)?
    private var pickEnd: (([ServerUIUploadPayload], (any Error)?) -> Void)?
    private var pending: [ServerUIUploadPayload] = []
    private weak var button: UIButton?
    private var rowRenderer: ((ServerUIUploadPayload, @escaping () -> Void) -> UIView)?
    private(set) var rowFiles: [String: ServerUIUploadPayload] = [:]
    init(config: ServerUIFormFlow.Attachments, identifier: String, buttonIdentifier: String? = nil, add: @escaping (ServerUIUploadPayload) -> Void) {
        self.config = config; self.add = add; self.identifier = identifier; super.init(frame: .zero); axis = .vertical
        let button = UIButton(type: .system); button.setTitle(config.addLabel, for: .normal); button.accessibilityIdentifier = buttonIdentifier ?? identifier + ".add"
        self.button = button
        button.addAction(UIAction { [weak self] _ in self?.pick() }, for: .touchUpInside); addArrangedSubview(button)
    }
    required init(coder: NSCoder) { fatalError() }
    func actions(retry: @escaping (String) -> Void, remove: @escaping (String) -> Void) { self.retry = retry; self.remove = remove }
    func rows(_ renderer: @escaping (ServerUIUploadPayload, @escaping () -> Void) -> UIView) { rowRenderer = renderer }
    func batch(start: @escaping () throws -> Void, end: @escaping ([ServerUIUploadPayload], (any Error)?) -> Void) { pickStart = start; pickEnd = end }
    func picked(_ upload: ServerUIUploadPayload) { add(upload) }
    func show(_ files: [ServerUIUploadPayload], failed: String?) {
        let keep = Set(files.map(\.id))
        rowFiles = rowFiles.filter { keep.contains($0.key) }
        for (id, view) in rows where !keep.contains(id) { view.removeFromSuperview(); rows[id] = nil }
        for file in files where rows[file.id] != nil && rowFiles[file.id] != file {
            rows[file.id]?.removeFromSuperview(); rows[file.id] = nil
        }
        for file in files where rows[file.id] == nil {
            rowFiles[file.id] = file
            if let rowRenderer {
                let row = rowRenderer(file) { [weak self] in self?.remove?(file.id) }
                addArrangedSubview(row); rows[file.id] = row; continue
            }
            let row = UIStackView(); row.axis = .horizontal; row.spacing = 8
            let title = UILabel(); title.text = file.filename; title.accessibilityIdentifier = identifier + "." + file.id
            let remove = UIButton(type: .system); remove.setTitle("Remove", for: .normal)
            remove.addAction(UIAction { [weak self] _ in self?.remove?(file.id) }, for: .touchUpInside)
            row.addArrangedSubview(title); row.addArrangedSubview(remove); addArrangedSubview(row); rows[file.id] = row
        }
        for file in files {
            guard let row = rows[file.id] as? UIStackView else { continue }
            if let retry = row.arrangedSubviews.first(where: { $0.accessibilityIdentifier == identifier + "." + file.id + ".retry" }) { retry.removeFromSuperview() }
            if failed == file.id {
                let button = UIButton(type: .system); button.setTitle("Retry", for: .normal); button.accessibilityIdentifier = identifier + "." + file.id + ".retry"
                button.addAction(UIAction { [weak self] _ in self?.retry?(file.id) }, for: .touchUpInside); row.addArrangedSubview(button)
            }
        }
    }
    private func pick() {
        guard let controller = presenter() else { return }
        do { try pickStart?() } catch { finish(error); return }
        if config.sources.contains("photos") && config.sources.contains("files") {
            let alert = UIAlertController(title: config.addLabel, message: nil, preferredStyle: .actionSheet)
            alert.addAction(UIAlertAction(title: "Photos", style: .default) { [weak self] _ in self?.photos(from: controller) })
            alert.addAction(UIAlertAction(title: "Files", style: .default) { [weak self] _ in self?.files(from: controller) })
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in self?.finish() }); anchor(alert); controller.present(alert, animated: true)
        } else if config.sources.contains("photos") { photos(from: controller) } else { files(from: controller) }
    }
    private func finish(_ error: (any Error)? = nil) {
        let files = pending; pending.removeAll()
        pickEnd?(error == nil ? files : [], error)
    }
    private func photos(from controller: UIViewController) {
            var settings = PHPickerConfiguration(photoLibrary: .shared()); settings.filter = .images; settings.selectionLimit = config.maxFiles
            let picker = PHPickerViewController(configuration: settings); picker.delegate = self; anchor(picker); controller.present(picker, animated: true)
    }
    private func files(from controller: UIViewController) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true); picker.delegate = self; anchor(picker); controller.present(picker, animated: true)
    }
    private func presenter() -> UIViewController? {
        var next = next
        while let responder = next { if let controller = responder as? UIViewController { var top = controller; while let presented = top.presentedViewController { top = presented }; return top }; next = responder.next }
        var top = window?.rootViewController; while let presented = top?.presentedViewController { top = presented }; return top
    }
    private func anchor(_ controller: UIViewController) { controller.popoverPresentationController?.sourceView = button ?? self; controller.popoverPresentationController?.sourceRect = (button ?? self).bounds }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        pending = []
        Task { [weak self] in
            do {
            for result in results {
                let provider = result.itemProvider
                guard let type = provider.registeredTypeIdentifiers.compactMap(UTType.init).first(where: { type in
                    guard let mime = type.preferredMIMEType else { return false }
                    return self?.config.accept.contains(where: { $0 == mime || $0.hasSuffix("/*") && mime.hasPrefix(String($0.dropLast())) }) == true
                }) ?? provider.registeredTypeIdentifiers.compactMap(UTType.init).first(where: { $0.conforms(to: .heic) }) else { continue }
                let data = try await withCheckedThrowingContinuation { continuation in provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in if let data { continuation.resume(returning: data) } else { continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown)) } } } as Data
                var mime = type.preferredMIMEType ?? "application/octet-stream"; var bytes = data
                if type.conforms(to: .heic), self?.config.accept.contains("image/jpeg") == true, let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.9) { bytes = jpeg; mime = "image/jpeg" }
                let upload = await ServerUIUploadPayload.make(id: UUID().uuidString, data: bytes, contentType: mime, filename: mime == "image/jpeg" ? "image.jpg" : "image.\(type.preferredFilenameExtension ?? "dat")")
                if let self { self.pending.append(upload); self.picked(upload) }
            }
            self?.finish()
            } catch { self?.finish(error) }
        }
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task { [weak self] in
            for url in urls {
                guard url.startAccessingSecurityScopedResource() else { continue }; defer { url.stopAccessingSecurityScopedResource() }
                guard let data = try? Data(contentsOf: url) else { continue }
                let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                guard self?.config.accept.contains(where: { $0 == mime || $0.hasSuffix("/*") && mime.hasPrefix(String($0.dropLast())) }) == true else { continue }
                let upload = await ServerUIUploadPayload.make(id: UUID().uuidString, data: data, contentType: mime, filename: url.lastPathComponent)
                if let self { self.pending.append(upload); self.picked(upload) }
            }
            self?.finish()
        }
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish() }
}
#endif
