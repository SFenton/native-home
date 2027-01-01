#if os(iOS)
import HassCore
import HassDesign
import UIKit

@MainActor
final class UKServerUIRepeatStrip: UIView, UICollectionViewDataSource, UICollectionViewDelegate, UKGridMeasuring {
    private var rows: [ServerUIRepeatEvaluation.Row] = []
    private var pool: UKServerUIRepeatSlotPool?
    private var layout = UICollectionViewFlowLayout()
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let indicator = UKPageIndicator(page: 0, pageCount: 1, label: "Pages", identifier: "repeat.pages") { _ in }
    private let previous = UIButton(type: .system), forward = UIButton(type: .system)
    private(set) var itemWidth: CGFloat = 160
    private(set) var columns = 1
    private var gap: CGFloat = 8
    private var activeRows = 1
    private var pages = 1
    var props: ServerUIRepeatCollection?
    var height: CGFloat = 120
    init() {
        super.init(frame: .zero); layout.scrollDirection = .horizontal; layout.minimumLineSpacing = gap
        collection.alwaysBounceVertical = false; collection.isPagingEnabled = true; collection.backgroundColor = .clear
        collection.dataSource = self; collection.delegate = self
        collection.register(UKRecordCardCell.self, forCellWithReuseIdentifier: "card")
        collection.accessibilityIdentifier = "repeat.strip"
        addSubview(collection); addSubview(indicator)
        previous.setImage(UIImage(systemName: "chevron.left"), for: .normal); forward.setImage(UIImage(systemName: "chevron.right"), for: .normal)
        previous.addAction(UIAction { [weak self] _ in self?.move(-1) }, for: .touchUpInside)
        forward.addAction(UIAction { [weak self] _ in self?.move(1) }, for: .touchUpInside)
        addSubview(previous); addSubview(forward)
        indicator.onSelect = { [weak self] page in self?.scroll(to: page) }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    func configure(_ props: ServerUIRepeatCollection, build: @escaping (UKServerUICellScope) -> UIView) {
        self.props = props; if pool == nil { pool = .init(build: build) }
        collection.isPagingEnabled = props.snap == "page"; indicator.isHidden = props.indicator == "none"
        indicator.alwaysDots = props.indicator == "pill-dots"
        previous.accessibilityLabel = props.previousLabel ?? "Previous"; forward.accessibilityLabel = props.nextLabel ?? "Next"
        previous.isHidden = props.buttons != "regular-width"; forward.isHidden = props.buttons != "regular-width"
    }
    func apply(_ rows: [ServerUIRepeatEvaluation.Row]) {
        self.rows = rows; collection.reloadData(); setNeedsLayout()
    }
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { rows.count }
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "card", for: indexPath) as! UKRecordCardCell
        cell.configure(pool?.bind(cell.hosted, row: rows[indexPath.item])); return cell
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView.bounds.width > 0 else { return }
        let step = props?.snap == "page" ? scrollView.bounds.width : itemWidth + gap
        indicator.page = max(0, min(pages - 1, Int(round(scrollView.contentOffset.x / step))))
        previous.isEnabled = indicator.page > 0; forward.isEnabled = indicator.page < pages - 1
    }
    func scroll(to index: Int) {
        let step = props?.snap == "page" ? collection.bounds.width : itemWidth + gap
        collection.setContentOffset(.init(x: CGFloat(max(0, min(pages - 1, index))) * step, y: 0), animated: true)
    }
    func move(_ delta: Int) { scroll(to: indicator.page + delta) }
    var mountedPages: Int { max(1, Int(ceil(Double(collection.visibleCells.count) / Double(max(1, columns * activeRows))))) }
    var visibleCount: Int { collection.visibleCells.count }
    var scroller: UICollectionView { collection }
    var page: Int { indicator.page }
    func gridHeight(forWidth width: CGFloat) -> CGFloat { height + (indicator.isHidden ? 0 : 44) }
    override func layoutSubviews() {
        super.layoutSubviews()
        let width = max(1, bounds.width - CGFloat(props?.peek ?? 0)), minimum = max(1, CGFloat(props?.minItemWidth ?? 160))
        columns = max(1, min(8, Int(floor((width + gap) / (minimum + gap)))))
        itemWidth = min(CGFloat(props?.maxItemWidth ?? 600), (width - CGFloat(columns - 1) * gap) / CGFloat(columns))
        activeRows = bounds.width >= 600 ? (props?.regularRows ?? props?.rows ?? 1) : (props?.rows ?? 1)
        let count = max(1, columns * activeRows)
        pages = max(1, Int(ceil(Double(rows.count) / Double(count))))
        indicator.pageCount = props?.snap == "page" ? pages : max(1, rows.count)
        layout.minimumInteritemSpacing = gap
        layout.itemSize = .init(width: itemWidth, height: (height - CGFloat(activeRows - 1) * 8) / CGFloat(activeRows))
        collection.frame = .init(x: 0, y: 0, width: bounds.width, height: height)
        indicator.frame = .init(x: 0, y: height, width: bounds.width, height: 44)
        let regular = bounds.width >= 600 && props?.buttons == "regular-width"
        previous.isHidden = !regular; forward.isHidden = !regular
        previous.frame = .init(x: 0, y: height, width: 44, height: 44); forward.frame = .init(x: max(0, bounds.width - 44), y: height, width: 44, height: 44)
        previous.isEnabled = indicator.page > 0; forward.isEnabled = indicator.page < pages - 1
    }
}
#endif
