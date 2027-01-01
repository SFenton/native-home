#if os(iOS)
import HassDesign
import UIKit

/// Shared Liquid Glass notice surface; opaque when transparency is reduced.
final class UKNoticeCard: UIView {
    let glass = UKGlassView(shape: .rounded(HassTokens.Radius.module), material: .systemThickMaterial)
    private var accessibilityObserver: UKObserverTokens?
    var contentView: UIView { glass.contentView }
    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(glass); glass.ukPin(to: self)
        registerForTraitChanges([UITraitAccessibilityContrast.self]) { (view: Self, _) in view.updateMaterial() }
        accessibilityObserver = NotificationCenter.default.ukObserveAccessibility { [weak self] in self?.updateMaterial() }
        updateMaterial()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    private func updateMaterial() {
        glass.backgroundColor = UIAccessibility.isReduceTransparencyEnabled ? .secondarySystemBackground : .clear
        glass.layer.cornerRadius = HassTokens.Radius.module
        glass.layer.cornerCurve = .continuous
    }
}
#endif
