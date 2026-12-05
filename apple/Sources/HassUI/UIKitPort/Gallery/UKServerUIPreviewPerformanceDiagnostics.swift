#if os(iOS) && DEBUG
import Foundation
import HassDesign
import HassTelemetry

// MARK: - Preview diagnostics

/// Preview-owned diagnostics: in-memory samples and a temporary image/MetricKit store, never the app's globals.
@MainActor
final class UKServerUIPreviewPerformanceDiagnostics {
    private let directory: URL
    private let log = TelemetryLog()
    private let pipeline: ImagePipeline
    private let metricKit: MetricKitCollector
    private var recording = false

    init() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("UKServerUIPreviewPerformanceDiagnostics-\(UUID().uuidString)", isDirectory: true)
        pipeline = ImagePipeline(directory: directory.appendingPathComponent("images", isDirectory: true))
        metricKit = MetricKitCollector(directory: directory.appendingPathComponent("metrickit", isDirectory: true))
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    var dependencies: UKServerUIPerformanceProvider.Dependencies {
        .init(
            scope: .preview,
            isRecording: { [self] in recording },
            setRecording: { [self] in recording = $0 },
            readReport: { [self] in
                PerformanceReport.current(log: log, pipeline: pipeline, metricKit: metricKit)
            },
            clearImages: { [self] in pipeline.removeAll() },
            reset: { [self] in log.reset() },
            writeExport: { [self] in try await writeExport() },
            resetConfirmation: AlertCopy.resetPreviewMeasurements,
            accessibilityHint: "Preview only. This changes fixture diagnostics, not the app's local diagnostics."
        )
    }

    private func writeExport() async throws -> URL {
        let telemetry = try JSONSerialization.jsonObject(
            with: log.exportJSON(environment: [
                "source": "isolated-preview",
                "recording": recording ? "enabled" : "disabled",
            ])
        )
        let data = try JSONSerialization.data(withJSONObject: [
            "source": "isolated-preview",
            "telemetry": telemetry,
            "metricKit": [],
        ], options: [.prettyPrinted, .sortedKeys])
        let url = directory.appendingPathComponent("FentonHome-preview-fixture-\(UUID().uuidString).json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try await Task.detached { try data.write(to: url, options: .atomic) }.value
        return url
    }
}

// MARK: - Preview provider

extension UKServerUIPerformanceProvider.Dependencies {
    @MainActor
    static var preview: Self {
        UKServerUIPreviewPerformanceDiagnostics().dependencies
    }
}
#endif
