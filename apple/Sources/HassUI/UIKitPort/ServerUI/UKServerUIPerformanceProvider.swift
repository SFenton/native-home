#if os(iOS)
import HassCore
import HassDesign
import HassTelemetry
import Observation
import UIKit

// MARK: - Local diagnostics

/// Projects the existing telemetry report into shell-owned keyed collections.
@MainActor @Observable
final class UKServerUIPerformanceProvider: UKServerUISettingsProvider {
    let definition: ServerUISettingsSource
    let collections: [String: ServerUIRowCollection]
    private let current: () -> Bool
    private var busy = false
    private var recording: Bool
    private var confirming = false
    private var sharing = false
    var isCurrentSession: Bool { current() }
    var protectsPublication: Bool { busy || confirming || sharing }

    init(id: String, isCurrentSession: @escaping () -> Bool) throws {
        definition = .init(providerId: id, domain: .performance)
        current = isCurrentSession
        recording = Telemetry.isEnabled
        collections = Dictionary(uniqueKeysWithValues: ["scrolling", "loading", "navigation", "live", "actions", "images"]
            .map { ($0, ServerUIRowCollection()) })
        try refresh()
    }

    func accepts(_ control: ServerUISettingsControl) -> Bool {
        control.kind.domain == .performance && (control.kind == .performanceRecording
            || ["refresh", "clear-images", "reset", "export"].contains(control.item))
    }

    func refresh() throws {
        for (key, rows) in PerformanceReport.current().collectionRows {
            try collections[key]?.apply(rows, phase: .ready)
        }
    }

    func make(_ control: ServerUISettingsControl, host: UKServerUISettingsAtom, page: UKServerUIPage) throws -> UIView {
        guard accepts(control) else { throw UKServerUIRendererError(code: .unavailableSource, pointer: "/document/dataSources") }
        if control.kind == .performanceRecording {
            let toggle = UISwitch()
            toggle.isOn = recording
            toggle.accessibilityLabel = control.node.title
            toggle.addAction(UIAction { [weak self, weak host, weak page, weak toggle] _ in
                guard let self, let host, let page, let toggle else { return }
                host.perform(from: page) {
                    try self.requireCurrent()
                    self.recording = toggle.isOn
                    Telemetry.isEnabled = toggle.isOn
                }
            }, for: .valueChanged)
            return UKRowView(.init(control.node.title, subtitle: control.subtitle), accessory: toggle)
        }
        let button = UKPrimaryButton(control.node.title) { [weak self, weak host, weak page] in
            guard let self, let host, let page else { return }
            host.perform(from: page) {
                try self.requireCurrent()
                switch control.item {
                case "refresh": try self.refresh()
                case "clear-images": ImagePipeline.shared.removeAll(); try self.refresh()
                case "reset":
                    self.confirming = true
                    let spec = AlertCopy.resetMeasurements
                    let alert = UIAlertController(title: spec.title, message: spec.message, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: spec.confirm.title, style: .destructive) { [weak self] _ in
                        guard let self else { return }
                        defer { self.confirming = false }
                        host.perform(from: page) { try self.requireCurrent(); Telemetry.log.reset(); try self.refresh() }
                    })
                    alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in self?.confirming = false })
                    page.present(alert, animated: true)
                case "export": self.export(from: page)
                default: throw HouseholdSettingsTarget.Failure.invalidTarget
                }
            }
        }
        host.bag.observe { [weak self, weak button] in button?.isEnabled = self?.busy == false && self?.isCurrentSession == true }
        return button
    }

    private func export(from page: UKServerUIPage) {
        guard !busy else { return }
        busy = true
        Task { [self] in
            defer { busy = false }
            do {
                let url = try await PerformanceReport.writeExportAsync()
                try requireCurrent()
                let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                sharing = true
                sheet.completionWithItemsHandler = { [weak self] _, _, _, _ in
                    Task { @MainActor in self?.sharing = false }
                }
                sheet.popoverPresentationController?.sourceView = page.view
                sheet.popoverPresentationController?.sourceRect = CGRect(x: page.view.bounds.midX, y: page.view.bounds.midY, width: 0, height: 0)
                sheet.popoverPresentationController?.permittedArrowDirections = []
                page.present(sheet, animated: true)
            } catch {
                let alert = UIAlertController(title: "Couldn't Export Telemetry", message: "Try again.", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .cancel))
                page.present(alert, animated: true)
            }
        }
    }
}
#endif
