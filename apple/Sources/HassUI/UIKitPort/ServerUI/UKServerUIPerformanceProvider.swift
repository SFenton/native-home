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
    enum DiagnosticsScope: Equatable {
        case system
        case preview
    }

    struct Dependencies {
        let scope: DiagnosticsScope
        let isRecording: @MainActor () -> Bool
        let setRecording: @MainActor (Bool) -> Void
        let readReport: @MainActor () -> PerformanceReport
        let clearImages: @MainActor () -> Void
        let reset: @MainActor () -> Void
        let writeExport: @MainActor () async throws -> URL
        let resetConfirmation: AlertCopy.Spec
        let accessibilityHint: String?

        @MainActor
        static var system: Self {
            .init(
                scope: .system,
                isRecording: { Telemetry.isEnabled },
                setRecording: { Telemetry.isEnabled = $0 },
                readReport: { PerformanceReport.current() },
                clearImages: { ImagePipeline.shared.removeAll() },
                reset: { Telemetry.log.reset() },
                writeExport: { try await PerformanceReport.writeExportAsync() },
                resetConfirmation: AlertCopy.resetMeasurements,
                accessibilityHint: nil
            )
        }
    }

    let definition: ServerUISettingsSource
    let collections: [String: ServerUIRowCollection]
    private let current: () -> Bool
    private let dependencies: Dependencies
    private var busy = false
    private var recording: Bool
    private var confirming = false
    private var sharing = false
    var isCurrentSession: Bool { current() }
    var protectsPublication: Bool { busy || confirming || sharing }
    var diagnosticsScope: DiagnosticsScope { dependencies.scope }

    init(id: String, isCurrentSession: @escaping () -> Bool, dependencies: Dependencies = .system) throws {
        definition = .init(providerId: id, domain: .performance)
        current = isCurrentSession
        self.dependencies = dependencies
        recording = dependencies.isRecording()
        collections = Dictionary(uniqueKeysWithValues: ["scrolling", "loading", "navigation", "live", "actions", "images"]
            .map { ($0, ServerUIRowCollection()) })
        try refresh()
    }

    func accepts(_ control: ServerUISettingsControl) -> Bool {
        control.kind.domain == .performance && (control.kind == .performanceRecording
            || ["refresh", "clear-images", "reset", "export"].contains(control.item))
    }

    func refresh() throws {
        for (key, rows) in dependencies.readReport().collectionRows {
            try collections[key]?.apply(rows, phase: .ready)
        }
    }

    func make(_ control: ServerUISettingsControl, host: UKServerUISettingsAtom, page: UKServerUIPage) throws -> UIView {
        guard accepts(control) else { throw UKServerUIRendererError(code: .unavailableSource, pointer: "/document/dataSources") }
        if control.kind == .performanceRecording {
            let toggle = UISwitch()
            toggle.isOn = recording
            toggle.accessibilityLabel = control.node.title
            toggle.accessibilityHint = dependencies.accessibilityHint
            toggle.addAction(UIAction { [weak self, weak host, weak page, weak toggle] _ in
                guard let self, let host, let page, let toggle else { return }
                host.perform(from: page) {
                    try self.setRecording(toggle.isOn)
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
                case "clear-images": try self.clearImages()
                case "reset":
                    self.confirming = true
                    UKAlerts.alert(self.dependencies.resetConfirmation, from: page,
                                   onCancel: { [weak self] in self?.confirming = false }) { [weak self] in
                        guard let self else { return }
                        defer { self.confirming = false }
                        host.perform(from: page) { try self.resetMeasurements() }
                    }
                case "export": self.export(from: page)
                default: throw HouseholdSettingsTarget.Failure.invalidTarget
                }
            }
        }
        host.bag.observe { [weak self, weak button] in button?.isEnabled = self?.busy == false && self?.isCurrentSession == true }
        button.accessibilityHint = dependencies.accessibilityHint
        return button
    }

    func setRecording(_ enabled: Bool) throws {
        try requireCurrent()
        recording = enabled
        dependencies.setRecording(enabled)
    }

    func clearImages() throws {
        try requireCurrent()
        dependencies.clearImages()
        try refresh()
    }

    func resetMeasurements() throws {
        try requireCurrent()
        dependencies.reset()
        try refresh()
    }

    func writeExport() async throws -> URL {
        try requireCurrent()
        let url = try await dependencies.writeExport()
        try requireCurrent()
        return url
    }

    private func export(from page: UKServerUIPage) {
        guard !busy else { return }
        busy = true
        Task { [self] in
            defer { busy = false }
            do {
                let url = try await writeExport()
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
