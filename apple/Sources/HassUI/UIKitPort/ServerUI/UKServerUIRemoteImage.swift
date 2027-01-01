#if os(iOS)
import HassCore
import HassDesign
import UIKit

/// A generic broker-backed image; it has no knowledge of a device or a house.
@MainActor
final class UKServerUIRemoteImage: UIControl, UKGridMeasuring {
    private let image = UKRemoteImageView(url: nil)
    private var ratio: CGFloat = 1
    var action: (() -> Void)?
    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(image)
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    func configure(_ value: ServerUIRemoteImage, server: HassServer?, reader: some ServerUIReading, action: (() -> Void)?) {
        ratio = value.aspect.ratio
        layer.cornerRadius = value.corner.radius
        layer.cornerCurve = .continuous
        let params = value.image.params.compactMapValues { $0.evaluate(reader).json }
        let url = server.flatMap { ServerUIHttpImageURL.make(server: $0, requestId: value.image.requestId, params: params) }
        image.configure(url: url, placeholderSymbol: value.placeholderSymbol)
        image.contentMode = value.fit == .cover ? .scaleAspectFill : .scaleAspectFit
        if case .image(let label) = value.a11y {
            isAccessibilityElement = true
            accessibilityLabel = ServerUIStringResolver.resolve(label, read: { reader.read(sourceId: $0.sourceId, path: $0.path) }, in: reader).json?.string
            accessibilityTraits = action == nil ? .image : [.image, .button]
        } else { isAccessibilityElement = false }
        self.action = action
        isUserInteractionEnabled = action != nil
        invalidateIntrinsicContentSize()
    }
    @objc private func tapped() { action?() }
    func gridHeight(forWidth width: CGFloat) -> CGFloat { width / ratio }
    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: bounds.width > 0 ? bounds.width / ratio : UIView.noIntrinsicMetric) }
    override func layoutSubviews() { super.layoutSubviews(); image.frame = bounds }
}
#endif
