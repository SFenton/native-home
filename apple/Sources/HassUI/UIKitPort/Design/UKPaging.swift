#if os(iOS)
import HassDesign
import UIKit

// MARK: - Native paging

extension UIScrollView {
    /// Makes this horizontal scroll view page one viewport at a time (`pagesScrollViewByViewport`). In SwiftUI this reached into
    /// a `ScrollView` to turn `isPagingEnabled` on; here the scroll view is ours, so it is the one flag. Cells must be a whole
    /// fraction of the viewport wide so pages line up.
    func ukPagesByViewport() { isPagingEnabled = true }
}

// MARK: - Page indicator

/// The app's page indicator for every paging row and carousel (`PageIndicator`; `.agents/patterns/page-indicator.md`): a
/// resizing capsule and dots in the card's ink. The full-width 44 pt strip is two tap zones (the leading half goes back one
/// page, the trailing half forward) and one accessibility element with an adjustable action, a "Page 2 of 5" value and a
/// stable identifier. From ``PageIndicator/dotLimit`` + 1 pages up the dots give way to a "4 of 12" label.
///
/// ```swift
/// let dots = UKPageIndicator(page: 0, pageCount: 3, label: "Suggestion page", identifier: "food.suggestions.pages") { row.scroll(toPage: $0) }
/// dots.page = row.currentPage          // when the row settles
/// ```
public final class UKPageIndicator: UIView {
    public var page: Int { didSet { if page != oldValue { updateMarks(animated: true) } } }
    public var pageCount: Int { didSet { rebuildMarks() } }
    public var label: String
    /// The colour of the current dot and the count; the other dots are a fainter tone of it.
    public var ink: UIColor { didSet { updateMarks(animated: false) } }
    public var onSelect: (Int) -> Void
    public var alwaysDots = false { didSet { rebuildMarks() } }

    private let dots = UIStackView()
    private let countLabel = UILabel()
    private var dotViews: [UIView] = []
    private var dotTargets: [UIControl] = []
    private var zones: [UIControl] = []
    private var widthConstraints: [NSLayoutConstraint] = []

    public init(page: Int, pageCount: Int, label: String, identifier: String, ink: UIColor? = nil,
                onSelect: @escaping (Int) -> Void) {
        self.page = page
        self.pageCount = pageCount
        self.label = label
        self.ink = ink ?? UIColor(HassTokens.RGB.Ink.onDark)
        self.onSelect = onSelect
        super.init(frame: .zero)
        dots.axis = .horizontal
        dots.alignment = .center
        dots.spacing = HassTokens.Spacing.xs + 2
        dots.isUserInteractionEnabled = false
        countLabel.font = UKFont.preferred(.footnote, monospacedDigit: true)
        countLabel.adjustsFontForContentSizeCategory = true
        countLabel.isUserInteractionEnabled = false
        [dots, countLabel].forEach { addSubview($0); $0.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            dots.centerXAnchor.constraint(equalTo: centerXAnchor), dots.centerYAnchor.constraint(equalTo: centerYAnchor),
            countLabel.centerXAnchor.constraint(equalTo: centerXAnchor), countLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: HassTokens.minTarget),
        ])
        for forward in [false, true] {
            let zone = UIControl()
            zone.addAction(UIAction { [weak self] _ in self?.select(forward: forward) }, for: .touchUpInside)
            zones.append(zone)
            addSubview(zone)
            zone.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                zone.topAnchor.constraint(equalTo: topAnchor), zone.bottomAnchor.constraint(equalTo: bottomAnchor),
                forward ? zone.trailingAnchor.constraint(equalTo: trailingAnchor) : zone.leadingAnchor.constraint(equalTo: leadingAnchor),
                zone.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.5),
            ])
        }
        isAccessibilityElement = true
        accessibilityLabel = label
        accessibilityIdentifier = identifier
        accessibilityTraits = .adjustable
        rebuildMarks()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// The width the marks take now: the capsule and the dots, or the short count from eleven pages on. A neighbour (the repeat's Previous and
    /// Next buttons) reads it to sit beside the marks without copying their metrics.
    public var marksWidth: CGFloat {
        guard pageCount > 1 else { return 0 }
        if !alwaysDots && PageIndicator.showsCount(pageCount: pageCount) { return ceil(countLabel.intrinsicContentSize.width) }
        return ceil(dots.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width)
    }

    private func rebuildMarks() {
        dotViews.forEach { $0.removeFromSuperview() }
        dotTargets.forEach { $0.removeFromSuperview() }
        dotViews = []
        dotTargets = []
        widthConstraints = []
        let showsCount = !alwaysDots && PageIndicator.showsCount(pageCount: pageCount)
        dots.spacing = alwaysDots ? 0 : HassTokens.Spacing.xs + 2
        zones.forEach { $0.isHidden = alwaysDots }
        dots.isHidden = showsCount
        countLabel.isHidden = !showsCount
        if !showsCount {
            for index in 0..<max(1, pageCount) {
                let dot = UIView()
                dot.layer.cornerRadius = 3.5
                dot.translatesAutoresizingMaskIntoConstraints = false
                let width = dot.widthAnchor.constraint(equalToConstant: 7)
                widthConstraints.append(width)
                dotViews.append(dot)
                if alwaysDots {
                    let target = UIControl()
                    target.isAccessibilityElement = false
                    target.translatesAutoresizingMaskIntoConstraints = false
                    target.widthAnchor.constraint(equalToConstant: 30).isActive = true
                    target.heightAnchor.constraint(equalToConstant: 44).isActive = true
                    target.addSubview(dot)
                    NSLayoutConstraint.activate([dot.centerXAnchor.constraint(equalTo: target.centerXAnchor),
                        dot.centerYAnchor.constraint(equalTo: target.centerYAnchor), width, dot.heightAnchor.constraint(equalToConstant: 7)])
                    target.addAction(UIAction { [weak self] _ in self?.onSelect(index) }, for: .touchUpInside)
                    dotTargets.append(target)
                    dots.addArrangedSubview(target)
                } else {
                    width.isActive = true
                    dot.heightAnchor.constraint(equalToConstant: 7).isActive = true
                    dots.addArrangedSubview(dot)
                }
            }
        }
        updateMarks(animated: false)
    }

    private func updateMarks(animated: Bool) {
        accessibilityValue = PageIndicator.valueDescription(page: page, pageCount: pageCount)
        countLabel.text = PageIndicator.countLabel(page: page, pageCount: pageCount)
        countLabel.textColor = ink
        let apply = { [self] in
            for (index, dot) in dotViews.enumerated() {
                let current = index == page
                widthConstraints[index].constant = current ? 18 : 7
                dot.backgroundColor = current ? ink : ink.withAlphaComponent(0.45)
            }
            layoutIfNeeded()
        }
        if animated, window != nil { UKMotion.animate(.quick, reduced: .quick, animations: apply) } else { apply() }
    }

    private func select(forward: Bool) {
        if let target = PageIndicator.target(from: page, forward: forward, pageCount: pageCount) { onSelect(target) }
    }

    public override func accessibilityIncrement() { select(forward: true) }
    public override func accessibilityDecrement() { select(forward: false) }
}

#endif
