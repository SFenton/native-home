#if os(iOS)
import HassCore
import HassDesign
import UIKit

/// Generic action feedback, separate from the layout notice and never stealing focus.
final class UKActionToastView: UIView {
    private let card = UKNoticeCard()
    private let message = UILabel()
    private let button = UIButton(type: .system)
    private let dismissButton = UIButton(type: .system)
    private let icon = UIImageView(image: UIImage(systemName: "exclamationmark.circle.fill"))
    private let stack = UIStackView()
    private var undo: (@MainActor () async -> Void)?
    private var dismiss: (() -> Void)?
    private var isError = false
    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "server-ui.action-toast"
        addSubview(card); card.ukPin(to: self)
        message.font = UKFont.preferred(.subheadline); message.textColor = UKDesignInk.primary
        message.adjustsFontForContentSizeCategory = true; message.numberOfLines = 2
        button.accessibilityIdentifier = "server-ui.action-toast.undo"
        button.titleLabel?.font = UKFont.preferred(.subheadline)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.addAction(UIAction { [weak self] _ in guard let self, let undo = self.undo else { return }; self.undo = nil; self.button.isEnabled = false; Task { @MainActor in await undo(); self.dismiss?() } }, for: .touchUpInside)
        dismissButton.accessibilityIdentifier = "server-ui.action-toast.dismiss"
        dismissButton.accessibilityLabel = "Dismiss"; dismissButton.alpha = 0
        dismissButton.addAction(UIAction { [weak self] _ in self?.dismiss?() }, for: .touchUpInside)
        addSubview(dismissButton); dismissButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([dismissButton.widthAnchor.constraint(equalToConstant: 1), dismissButton.heightAnchor.constraint(equalToConstant: 1),
                                     dismissButton.leadingAnchor.constraint(equalTo: leadingAnchor), dismissButton.topAnchor.constraint(equalTo: topAnchor)])
        icon.tintColor = .systemRed; icon.isHidden = true
        stack.spacing = 8; stack.alignment = .center
        [icon, message, button].forEach(stack.addArrangedSubview)
        card.contentView.addSubview(stack)
        stack.ukPin(to: card.contentView, insets: UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 8))
        NSLayoutConstraint.activate([heightAnchor.constraint(greaterThanOrEqualToConstant: 52), button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44), button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: Self, _) in view.arrange() }
        arrange()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    private func arrange() {
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        stack.axis = large ? .vertical : .horizontal; stack.alignment = large ? .leading : .center
        message.numberOfLines = large ? 0 : 2
    }
    func show(_ text: String, label: String, undo: (@MainActor () async -> Void)?, dismiss: @escaping () -> Void, error: Bool = false) {
        message.text = text; button.setTitle(label, for: .normal); button.isHidden = undo == nil; button.isEnabled = true
        self.undo = undo; self.dismiss = dismiss; isError = error; icon.isHidden = !error
        dismissButton.isAccessibilityElement = !error && (UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning)
        accessibilityIdentifier = "server-ui.action-toast"
        if !error { accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Dismiss", actionHandler: { [weak self] _ in self?.dismiss?(); return true })] }
        Announcer.announce(error ? text : "\(text). \(label) available.")
    }
    override func accessibilityPerformEscape() -> Bool { dismiss?(); return true }
}

@MainActor
final class UKActionToastHost {
    static let shared = UKActionToastHost()
    static let failureDuration = 4_000
    private var view: UKActionToastView?
    private var timer: (any ScheduledWork)?
    private var remaining = 5000
    private var last: Date?
    private var scheduler = TaskRevertScheduler()
    private var key: String?
    private var observers: [NSObjectProtocol] = []
    private init() {}
    func show(_ message: String, label: String = "Undo", duration: Int = 5000, undo: (@MainActor () async -> Void)? = nil, error: Bool = false, key: String? = nil) {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first?.windows.first(where: \.isKeyWindow) else { return }
        view?.removeFromSuperview(); timer?.cancel()
        self.key = key
        let toast = UKActionToastView(); view = toast; window.addSubview(toast)
        toast.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([toast.centerXAnchor.constraint(equalTo: window.centerXAnchor), toast.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
                                     toast.leadingAnchor.constraint(greaterThanOrEqualTo: window.safeAreaLayoutGuide.leadingAnchor, constant: 16),
                                     toast.trailingAnchor.constraint(lessThanOrEqualTo: window.safeAreaLayoutGuide.trailingAnchor, constant: -16),
                                     toast.bottomAnchor.constraint(equalTo: window.safeAreaLayoutGuide.bottomAnchor, constant: -8)])
        toast.show(message, label: label, undo: undo, dismiss: { [weak self, weak toast] in if self?.view === toast { self?.dismiss() } }, error: error)
        toast.alpha = 0
        toast.transform = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(translationX: 0, y: 12)
        UKMotion.animate(.standard, reduced: .reducedMoment) { toast.alpha = 1; toast.transform = .identity }
        remaining = duration; last = Date(); schedule()
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(dismiss)); swipe.direction = .down; toast.addGestureRecognizer(swipe)
        let pause = UILongPressGestureRecognizer(target: self, action: #selector(touch)); pause.minimumPressDuration = 0; toast.addGestureRecognizer(pause)
        pause.cancelsTouchesInView = false; pause.delaysTouchesBegan = false; pause.delaysTouchesEnded = false
        if observers.isEmpty {
            let center = NotificationCenter.default
            observers = [center.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.pause() }
            }, center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resume() }
            }]
        }
    }
    @objc private func touch(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began { pause() } else if gesture.state == .ended || gesture.state == .cancelled { resume() }
    }
    @objc func dismiss() {
        timer?.cancel(); view?.removeFromSuperview(); view = nil; key = nil; last = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }; observers.removeAll()
    }
    func withdraw(_ site: String) { if key == site { dismiss() } }
    private func pause() {
        timer?.cancel(); if let last { remaining = max(0, remaining - Int(Date().timeIntervalSince(last) * 1000)) }; last = nil
    }
    private func resume() { if view != nil, last == nil { remaining = max(1500, remaining); last = Date(); schedule() } }
    private func schedule() {
        guard !UIAccessibility.isVoiceOverRunning, !UIAccessibility.isSwitchControlRunning else { return }
        timer = scheduler.schedule(after: .milliseconds(remaining)) { [weak self] in self?.dismiss() }
    }
}
#endif
