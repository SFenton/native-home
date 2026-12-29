#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - What the notice says

/// A problem with a new layout while the last good one stays on screen (`.agents/design/server-ui-boundary.md`, The notice).
///
/// The words are compiled: a layout that could not be used must never be the thing that words its own failure, so nothing here
/// comes from the publication or the Studio.
///
/// Every message gives a reason, then something the person can do. None names the app.
struct UKServerUILayoutNotice: Equatable {
    let title: String
    let message: String
    /// Whether asking again can help; an update cannot be fetched by asking.
    let canRetry: Bool

    static let failedTitle = "Couldn't Update Layout"
    static let noAnswer = "Home Assistant didn't respond. Check that it's running and that you're connected, then try again."
    static let refused = "Home Assistant may still be starting up. Wait a minute, then try again."
    /// Home Assistant answered a Try Again with the same refusal, so a restart is no longer the likely reason.
    static let refusedAgain = "Home Assistant refused the request. Check that its home layout integration is installed and up to date, then try again."
    /// Spoken when Try Again worked; on screen the notice leaves and the layout is simply there.
    static let updated = "Layout updated"

    /// - Parameters:
    ///   - remote: What the server last said; a layout this build is too old for is reported here.
    ///   - status: How accepting the newest publication went.
    ///   - unanswered: The last Try Again heard nothing back.
    ///   - refusedAgain: The last Try Again was refused by Home Assistant too.
    ///   - providerFailure: The house configuration changed and the layout on screen does not fit it.
    /// - Returns: `nil` when there is nothing to report.
    init?(remote: ServerUIPublicationRemoteState = .published, status: ServerUIPublicationStatus, unanswered: Bool = false,
          refusedAgain: Bool = false, providerFailure: Bool = false) {
        if case .incompatible = remote {
            self.init("Update Required", "Your new layout requires an app update. Install the latest version of the app to use it.", canRetry: false)
        } else if unanswered {
            self.init(Self.failedTitle, Self.noAnswer)
        } else if case let .failure(error) = status {
            self.init(Self.failedTitle, Self.message(for: error, refusedAgain: refusedAgain))
        } else if providerFailure {
            self.init(Self.failedTitle, "Your home's settings changed and no longer match this layout. Publish the layout again from Studio, or contact your Home Assistant administrator.")
        } else {
            return nil
        }
    }

    private static func message(for error: ServerUIStoreError, refusedAgain again: Bool) -> String {
        switch error {
        case .subscription:
            again ? refusedAgain : refused
        case .composition:
            "The new layout has an error, or the app needs an update. Update the app, or fix the layout in Studio and publish it again."
        case .cacheWrite, .asset(.storage):
            "The new layout couldn't be saved. Check that your device has free storage, then try again."
        case .asset:
            "An image in the new layout couldn't be loaded. Try again, or replace it in Studio."
        default:
            "The new layout couldn't be opened. Try again. If that doesn't work, publish it again from Studio."
        }
    }

    private init(_ title: String, _ message: String, canRetry: Bool = true) {
        self.title = title
        self.message = message
        self.canRetry = canRetry
    }
}

// MARK: - The card

/// The notice's card: Liquid Glass above the tab bar with a glyph, a title, a message, Close and, where it can help, one Try Again.
///
/// It never blocks the page (HIG, Feedback: show a problem without blocking), so it is not an alert. Try Again answers where it
/// was pressed: the button turns busy until Home Assistant's answer has been accepted or refused.
final class UKServerUILayoutNoticeView: UIView {
    /// The widest the card grows, so it reads as a card and not a bar on iPad and the open Duo.
    static let maximumWidth: CGFloat = 420

    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let close = UIButton(type: .close)
    private let glyph = UIImageView(image: UIImage(systemName: "exclamationmark.triangle.fill"))
    /// The words, in a scroll view that shrinks when they are taller than the room.
    private let scroll = UIScrollView()
    private let top = UIStackView()
    private let column = UIStackView()
    let retry: UKPrimaryButton

    init(onRetry: @escaping () -> Void, onClose: @escaping () -> Void) {
        retry = UKPrimaryButton(AlertCopy.tryAgain, busyTitle: AlertCopy.tryingAgain, action: onRetry)
        super.init(frame: .zero)
        accessibilityIdentifier = "server-ui.production.status"
        accessibilityContainerType = .semanticGroup

        let glass = UKGlassView(shape: .rounded(HassTokens.Radius.module), material: .systemThickMaterial)
        addSubview(glass)
        glass.ukPin(to: self)

        glyph.preferredSymbolConfiguration = .init(textStyle: .title3)
        glyph.tintColor = .systemOrange
        glyph.setContentHuggingPriority(.required, for: .horizontal)
        glyph.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleLabel.font = UKFont.preferred(.headline)
        titleLabel.textColor = UKDesignInk.primary
        titleLabel.accessibilityTraits = .header
        messageLabel.font = UKFont.preferred(.subheadline)
        messageLabel.textColor = UKDesignInk.secondary
        for label in [titleLabel, messageLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            // Too little room shrinks the scroll view, never the text.
            label.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        let words = UIStackView(arrangedSubviews: [titleLabel, messageLabel])
        words.axis = .vertical
        words.spacing = 2

        close.accessibilityLabel = "Close"
        close.accessibilityIdentifier = "server-ui.production.dismiss"
        close.setContentHuggingPriority(.required, for: .horizontal)
        close.setContentCompressionResistancePriority(.required, for: .horizontal)
        close.addAction(UIAction { _ in onClose() }, for: .touchUpInside)

        // Only the words scroll, and only when large text makes them taller than the room: Close and Try Again stay in reach.
        scroll.addSubview(words)
        words.translatesAutoresizingMaskIntoConstraints = false
        let fits = scroll.heightAnchor.constraint(equalTo: words.heightAnchor)
        fits.priority = .defaultHigh
        NSLayoutConstraint.activate([
            words.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            words.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            words.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            words.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            words.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            fits,
        ])

        top.alignment = .top
        top.distribution = .fill
        top.spacing = HassTokens.Spacing.m
        retry.accessibilityIdentifier = "server-ui.production.refresh"
        [top, retry].forEach(column.addArrangedSubview)
        column.axis = .vertical
        column.spacing = HassTokens.Spacing.m
        glass.contentView.addSubview(column)
        column.ukPin(to: glass.contentView, insets: UIEdgeInsets(top: HassTokens.Spacing.l, left: HassTokens.Spacing.l,
                                                                 bottom: HassTokens.Spacing.l, right: HassTokens.Spacing.l))
        arrange()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: Self, _) in view.arrange() }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Beside the glyph and Close the words have a column too narrow for one word at the accessibility sizes, so there they take the
    /// card's full width below them.
    private func arrange() {
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        for view in top.arrangedSubviews { view.removeFromSuperview() }
        scroll.removeFromSuperview()
        [glyph, large ? UIView() : scroll, close].forEach(top.addArrangedSubview)
        if large { column.insertArrangedSubview(scroll, at: 1) }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let large = scroll.superview === column
        // The words wrap at the card's own width less what sits beside them, never at a width they had once.
        UKWrapWidth.set([titleLabel, messageLabel], in: self, reserving: 2 * HassTokens.Spacing.l
            + (large ? 0 : 2 * HassTokens.Spacing.m + glyph.intrinsicContentSize.width + close.intrinsicContentSize.width))
    }

    func update(_ notice: UKServerUILayoutNotice, isRetrying: Bool) {
        titleLabel.text = notice.title
        messageLabel.text = notice.message
        retry.isHidden = !notice.canRetry
        retry.isBusy = isRetrying
        // Closing mid-retry would hide the only sign of the work the person just asked for.
        close.isEnabled = !isRetrying
    }
}
#endif
