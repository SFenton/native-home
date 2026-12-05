import Foundation
import HassCore
import HassTelemetry

// MARK: - Read-only performance collections

extension PerformanceReport {
    /// Ordered rows for a single snapshot. Guidance describes missing samples, not an empty section.
    var collectionRows: [(String, [ServerUIRowItem])] {
        func timing(_ id: String, _ title: String, _ stat: TelemetryStats) -> ServerUIRowItem {
            .init(id: id, title: title,
                  subtitle: "median · p95 \(PerformanceScreen.number(stat.p95)) ms · max \(PerformanceScreen.number(stat.max)) ms · \(stat.count) samples",
                  value: "\(PerformanceScreen.number(stat.p50)) ms")
        }

        var scrolling = scroll.map { sample in
            ServerUIRowItem(id: "page." + sample.page, title: sample.page,
                            subtitle: "\(sample.stats.hitches) hitches in \(sample.stats.frames) frames · worst \(Int(sample.stats.worstFrameMs)) ms",
                            value: "\(PerformanceScreen.number(sample.stats.hitchRatio, fraction: 1)) ms/s")
        }
        if scrolling.isEmpty {
            scrolling.append(.init(id: "scroll.empty", title: "Scroll a page to measure it."))
        }
        if let ratio = metricKitHitchRatio {
            scrolling.append(.init(id: "metrickit", title: "MetricKit (last day)", subtitle: "System scroll hitch ratio",
                                   value: "\(PerformanceScreen.number(ratio, fraction: 1)) ms/s"))
        }

        var loading = pages.map { timing("page." + $0.name, $0.name, $0.stats) }
        if loading.isEmpty {
            loading.append(.init(id: "pages.empty", title: "No page has waited for content yet."))
        }
        loading.append(.init(id: "instant", title: "Shown instantly", subtitle: "Pages whose data was already there",
                             value: "\(counter("gate.instant"))"))

        var transitions = navigation.map {
            ServerUIRowItem(id: $0.surface.rawValue, title: $0.surface.title,
                            subtitle: PerformanceScreen.navigationDetail($0), value: PerformanceScreen.navigationValue($0))
        }
        if transitions.isEmpty {
            transitions.append(.init(id: "navigation.empty", title: "Switch tabs and open pages to measure them."))
        }

        var live: [ServerUIRowItem] = []
        if let stat = stats["EntityUpdate"] { live.append(timing("apply", "Apply time", stat)) }
        live.append(.init(id: "deliveries", title: "Deliveries", subtitle: "\(counter("entity.changed")) entity changes",
                          value: "\(counter("entity.deliveries"))"))

        var actions: [ServerUIRowItem] = []
        if let stat = stats["ServiceCall"] { actions.append(timing("call", "Service call", stat)) }
        if let stat = stats["OptimisticConfirm"] { actions.append(timing("confirm", "Confirmed by Home Assistant", stat)) }
        actions.append(.init(id: "rollbacks", title: "Rolled back", subtitle: "Optimistic values undone by failed calls",
                             value: "\(counter("optimistic.rollbacks"))"))

        let memory = counter("image.memoryHits"), disk = counter("image.diskHits")
        var images = [
            ServerUIRowItem(id: "hits", title: "Cache hits", subtitle: "\(memory) memory · \(disk) disk", value: "\(memory + disk)"),
            .init(id: "downloads", title: "Downloads", subtitle: "\(counter("image.notModified")) unchanged (304) · \(counter("image.failures")) failed",
                  value: "\(counter("image.fetches") + counter("image.changed"))"),
        ]
        if let stat = stats["ImageDecode"] { images.append(timing("decode", "Decode", stat)) }
        images.append(.init(id: "disk", title: "On disk", subtitle: "\(diskFiles) images",
                            value: ByteCountFormatter.string(fromByteCount: Int64(diskBytes), countStyle: .file)))

        return [("scrolling", scrolling), ("loading", loading), ("navigation", transitions),
                ("live", live), ("actions", actions), ("images", images)]
    }
}
