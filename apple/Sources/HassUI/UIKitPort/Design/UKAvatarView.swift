#if os(iOS)
import HassCore
import HassDesign
import UIKit

/// The configurable avatar disc, with photo, initials and symbol fallbacks.
@MainActor
final class UKAvatarView: UIView {
    private let initials = UILabel()
    private let symbol = UIImageView(image: UIImage(systemName: "person.fill"))
    private let photo = UKProfilePhotoView()
    private let disc = UIView()
    private var size: NSLayoutConstraint!
    private var definition: ServerUICompositionDocument.Avatar.Size = .row
    var onTap: (() -> Void)?
    init() {
        super.init(frame: .zero); clipsToBounds = false; disc.backgroundColor = UKDesignInk.actionFill; disc.clipsToBounds = true
        disc.translatesAutoresizingMaskIntoConstraints = false; addSubview(disc); disc.ukPin(to: self)
        initials.textColor = .white; initials.textAlignment = .center; symbol.tintColor = .white
        for view in [initials, symbol, photo] { view.translatesAutoresizingMaskIntoConstraints = false; disc.addSubview(view); view.ukPin(to: disc) }
        size = widthAnchor.constraint(equalToConstant: 36); NSLayoutConstraint.activate([size, heightAnchor.constraint(equalTo: widthAnchor)])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: UKAvatarView, _) in view.rescale() }
        rescale(); let tap = UITapGestureRecognizer(target: self, action: #selector(tapped)); addGestureRecognizer(tap)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    @objc private func tapped() { onTap?() }
    private func rescale() {
        let base: CGFloat = definition == .large ? 84 : 36
        let value = UKScaled.value(base, relativeTo: definition == .large ? .largeTitle : .body, traits: traitCollection)
        size.constant = value; disc.layer.cornerRadius = value / 2; initials.font = .systemFont(ofSize: value * 0.4, weight: .semibold)
    }
    func apply(_ value: ServerUICompositionDocument.Avatar, name: String?, box: AvatarBox?) {
        definition = value.size; rescale(); if let fill = value.fill { disc.backgroundColor = UIColor(red: CGFloat((fill >> 16) & 255) / 255, green: CGFloat((fill >> 8) & 255) / 255, blue: CGFloat(fill & 255) / 255, alpha: 1) }
        let text = ProfileButton.initials(name); initials.text = text; initials.isHidden = text == nil; symbol.isHidden = text != nil
        photo.bind { value.look == "initials" ? nil : box }
        ukRemeasureContainers(includingSelf: true)
    }
}
#endif
