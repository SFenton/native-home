#if os(iOS)
import HassCore
import HassDesign
import UIKit

/// A generic avatar node and its optional title/action, independent of a profile provider.
@MainActor
final class UKServerUIAvatar: UIView, UKGridMeasuring {
    private let disc = UKAvatarView()
    private let title = UILabel.uk(.title2, weight: .bold, ink: UKDesignInk.primary, alignment: .center)
    private let badge = UKSegmentBadge()
    private let stack = UIStackView()
    var onTap: (() -> Void)? { didSet { disc.onTap = onTap; isUserInteractionEnabled = onTap != nil } }
    init() {
        super.init(frame: .zero); stack.axis = .vertical; stack.alignment = .center; stack.spacing = HassTokens.Spacing.s
        stack.addArrangedSubview(disc); stack.addArrangedSubview(title); stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack); stack.ukPin(to: self); addSubview(badge); badge.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([badge.topAnchor.constraint(equalTo: disc.topAnchor, constant: -5), badge.trailingAnchor.constraint(equalTo: disc.trailingAnchor, constant: 7)])
        clipsToBounds = false
        isUserInteractionEnabled = false
        widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    func apply(_ value: ServerUICompositionDocument.Avatar, viewer: ServerUIViewer?, store: EntityStore, avatar: UKServerUIAccountValue?, avatars: PersonAvatars? = nil) {
        let id: String?; let name: String?; let box: AvatarBox?
        switch value.person {
        case .viewer: id = viewer?.personEntityId; name = viewer?.name; if case .ready(_, _, let avatar) = avatar { box = avatar } else { box = nil }
        case .person(let entity): id = entity; name = store.entity(entity).state?.friendlyName; box = avatars?.box(for: entity)
        }
        disc.apply(value, name: name, box: ScreenshotPrivacy.isRedacting ? nil : box)
        title.text = value.node.title; title.isHidden = value.size != .large || value.node.title.isEmpty
        accessibilityIdentifier = value.node.id; accessibilityLabel = value.node.title; accessibilityTraits = value.action == nil ? .image : .button
        isAccessibilityElement = !value.node.title.isEmpty
        _ = id
    }
    var badgeView: UKSegmentBadge { badge }
    var avatarContainer: UIView { disc }
    func setBadge(_ text: String?, _ spoken: String?) { badge.update(text); accessibilityValue = spoken ?? text }
    func gridHeight(forWidth width: CGFloat) -> CGFloat { systemLayoutSizeFitting(CGSize(width: width, height: UIView.layoutFittingCompressedSize.height), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height }
}
#endif
