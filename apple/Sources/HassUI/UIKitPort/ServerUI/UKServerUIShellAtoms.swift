#if os(iOS)
import HassCore
import HassDesign
import UIKit

// MARK: - Canonical informational atoms

@MainActor
final class UKServerUIInfoBox: UKServerUIFittingView {
    private var key: [String]?
    private var content: UIView?
    func apply(_ value: ServerUICompositionDocument.InfoBox, bindings: UKServerUIBindings, memories: UKServerUITextMemories) {
        let message: String
        if case .ready(let text) = memories.string(value.message, slot: "message", bindings: bindings) { message = text }
        else { message = value.unavailableText }
        let key = [value.node.title, message, value.tone.rawValue]
        guard self.key != key else { return }
        self.key = key
        content?.removeFromSuperview()
        let content = UKInfoBoxView(title: value.node.title, message: message.isEmpty ? nil : message,
                                   tone: value.tone == .success ? .success : .neutral)
        self.content = content
        addSubview(content); content.ukPin(to: self)
        ukRemeasureContainers(includingSelf: true)
    }
}

extension ServerUICompositionDocument.StatusPill.Tone {
    var native: StatusPill.Tone {
        switch self {
        case .neutral: .neutral
        case .ok: .ok
        case .active: .active
        case .warning: .warning
        case .danger: .danger
        case .unavailable: .unavailable
        }
    }
}

#endif
