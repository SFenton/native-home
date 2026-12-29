#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - What the notice says

/// A problem with a new layout while the last good one stays on screen (`.agents/design/server-ui-boundary.md`, The notice).
///
/// The words are compiled: a layout that could not be used must never be the thing that words its own failure, so nothing here
/// comes from the publication or the Studio.
struct UKServerUILayoutNotice: Equatable {
    let title: String
    let message: String

    static let failedTitle = "Couldn't Update Layout"
    static let offered = "Showing the last layout that worked."
    /// Spoken when Try Again worked; on screen the notice leaves and the layout is simply there.
    static let updated = "Layout updated"

    /// - Parameters:
    ///   - status: How accepting the newest publication went.
    ///   - unanswered: The last Try Again heard nothing back.
    ///   - providerFailure: The house configuration changed and the open pages could not take it yet.
    ///   - routeFailure: A link could not be opened in the layout on screen.
    /// - Returns: `nil` when there is nothing to report.
    init?(status: ServerUIPublicationStatus, unanswered: Bool, providerFailure: Bool, routeFailure: Bool) {
        if unanswered {
            self.init(Self.failedTitle, "Home Assistant didn't answer. Check the connection and try again.")
        } else if case let .failure(error) = status {
            switch error {
            case .composition:
                self.init(Self.failedTitle, "This version of S+H couldn't use the new layout. \(Self.offered)")
            case .subscription:
                self.init(Self.failedTitle, "Home Assistant isn't ready to send it. \(Self.offered)")
            default:
                self.init(Self.failedTitle, Self.offered)
            }
        } else if providerFailure {
            self.init(Self.failedTitle, "Finish what you're doing, then try again.")
        } else if routeFailure {
            self.init("Couldn't Open Page", "Finish what you're doing, then try again.")
        } else {
            return nil
        }
    }

    private init(_ title: String, _ message: String) {
        self.title = title
        self.message = message
    }
}

// MARK: - The card

/// The notice's card: Liquid Glass above the tab bar with a glyph, a title, a message, Close and one Try Again.
///
/// It never blocks the page (HIG, Feedback: show a problem without blocking), so it is not an alert. Try Again answers where it
/// was pressed: the button turns busy until Home Assistant's answer has been accepted or refused.
final class UKServerUILayoutNoticeView: UIView {
    /// The widest the card grows, so it reads as a card and not a bar on iPad and the open Duo.
    static let maximumWidth: CGFloat = 420

    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let close = UIButton(type: .close)
    let retry: UKPrimaryButton

    init(onRetry: @escaping () -> Void, onClose: @escaping () -> Void) {
        retry = UKPrimaryButton(AlertCopy.tryAgain, busyTitle: AlertCopy.tryingAgain, action: onRetry)
        super.init(frame: .zero)
        accessibilityIdentifier = "server-ui.production.status"
        accessibilityContainerType = .semanticGroup

        let glass = UKGlassView(shape: .rounded(HassTokens.Radius.module), material: .systemThickMaterial)
        addSubview(glass)
        glass.ukPin(to: self)

        let glyph = UIImageView(image: UIImage(systemName: "exclamationmark.triangle.fill"))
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
        let scroll = UIScrollView()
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

        let top = UIStackView(arrangedSubviews: [glyph, scroll, close])
        top.alignment = .top
        top.spacing = HassTokens.Spacing.m
        retry.accessibilityIdentifier = "server-ui.production.refresh"
        let column = UIStackView(arrangedSubviews: [top, retry])
        column.axis = .vertical
        column.spacing = HassTokens.Spacing.m
        glass.contentView.addSubview(column)
        column.ukPin(to: glass.contentView, insets: UIEdgeInsets(top: HassTokens.Spacing.l, left: HassTokens.Spacing.l,
                                                                 bottom: HassTokens.Spacing.l, right: HassTokens.Spacing.l))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(_ notice: UKServerUILayoutNotice, isRetrying: Bool) {
        titleLabel.text = notice.title
        messageLabel.text = notice.message
        retry.isBusy = isRetrying
        // Closing mid-retry would hide the only sign of the work the person just asked for.
        close.isEnabled = !isRetrying
    }
}
#endif
