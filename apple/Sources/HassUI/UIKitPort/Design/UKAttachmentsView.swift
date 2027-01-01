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
    init(config: ServerUIFormFlow.Attachments, identifier: String, add: @escaping (ServerUIUploadPayload) -> Void) {
        self.config = config; self.add = add; self.identifier = identifier; super.init(frame: .zero); axis = .vertical
        let button = UIButton(type: .system); button.setTitle(config.addLabel, for: .normal); button.accessibilityIdentifier = identifier + ".add"
        button.addAction(UIAction { [weak self] _ in self?.pick() }, for: .touchUpInside); addArrangedSubview(button)
    }
    required init(coder: NSCoder) { fatalError() }
    func actions(retry: @escaping (String) -> Void, remove: @escaping (String) -> Void) { self.retry = retry; self.remove = remove }
    func show(_ files: [ServerUIUploadPayload], failed: String?) {
        for (id, view) in rows where !files.contains(where: { $0.id == id }) { view.removeFromSuperview(); rows[id] = nil }
        for file in files where rows[file.id] == nil {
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
        guard let controller = window?.rootViewController else { return }
        if config.sources.contains("photos") && config.sources.contains("files") {
            let alert = UIAlertController(title: config.addLabel, message: nil, preferredStyle: .actionSheet)
            alert.addAction(UIAlertAction(title: "Photos", style: .default) { [weak self] _ in self?.photos(from: controller) })
            alert.addAction(UIAlertAction(title: "Files", style: .default) { [weak self] _ in self?.files(from: controller) })
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel)); controller.present(alert, animated: true)
        } else if config.sources.contains("photos") { photos(from: controller) } else { files(from: controller) }
    }
    private func photos(from controller: UIViewController) {
            var settings = PHPickerConfiguration(photoLibrary: .shared()); settings.filter = .images; settings.selectionLimit = config.maxFiles
            let picker = PHPickerViewController(configuration: settings); picker.delegate = self; controller.present(picker, animated: true)
    }
    private func files(from controller: UIViewController) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true); picker.delegate = self; controller.present(picker, animated: true)
    }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        Task { [weak self] in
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
                self?.add(upload)
            }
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
                self?.add(upload)
            }
        }
    }
}
#endif
