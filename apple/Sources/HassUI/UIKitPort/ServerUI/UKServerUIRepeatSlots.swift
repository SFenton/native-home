#if os(iOS)
import HassCore
import HassDesign
import UIKit

@MainActor
final class UKServerUIRepeatSlotPool {
    private final class WeakHost { weak var value: UKServerUICellHost?; init(_ value: UKServerUICellHost) { self.value = value } }
    private var slots: [String: WeakHost] = [:]
    private var next = 0
    private(set) var builds = 0
    private(set) var liveSlots = 0
    var readsIndex = false
    private let build: (UKServerUICellScope) -> UIView
    init(build: @escaping (UKServerUICellScope) -> UIView) { self.build = build }
    func bind(_ old: UIView?, row: ServerUIRepeatEvaluation.Row, section: ServerUISectionScope? = nil) -> UIView {
        let cached = slots[row.key ?? "#\(row.baseIndex)"]?.value
        let host = old as? UKServerUICellHost ?? (cached?.superview == nil ? cached : nil) ?? {
            next += 1
            builds += 1
            let scope = UKServerUICellScope(index: row.index)
            scope.slotID = "slot-\(next)"
            let host = UKServerUICellHost(scope: scope, content: build(scope))
            host.minHeight = 44
            return host
        }()
        if host.scope.rowKey != row.key { UIView.performWithoutAnimation { host.scope.rebind(row.row, index: row.index, rowKey: row.key, section: section) } }
        else if host.scope.record != row.row || readsIndex || section != nil { host.scope.rebind(row.row, index: row.index, rowKey: row.key, section: section) }
        if let old = old as? UKServerUICellHost, let prior = old.scope.rowKey, prior != row.key { slots[prior] = nil }
        slots[row.key ?? "#\(row.baseIndex)"] = .init(host)
        liveSlots = slots.values.filter { $0.value != nil }.count
        return host
    }
}
#endif
