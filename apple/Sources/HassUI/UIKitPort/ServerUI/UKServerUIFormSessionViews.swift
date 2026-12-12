#if os(iOS)
import HassCore
import UIKit

// MARK: - Session-owned form views

/// Camera rows expose the geometry operation the page applies after the collection lays out.
@MainActor
protocol UKFormCameraGeometryHost: AnyObject {
    /// Applies camera geometry in the page's scroller, clearing the current footer when one exists.
    func applyGeometry(in scroller: UIScrollView, before footer: UIView?) -> Bool
}

/// Hooks for sessions with native-only rows or chrome, so the generic host never identifies a feature type.
@MainActor
protocol UKServerUIFormSessionViews: AnyObject {
    /// Whether this session currently owns a camera row outside the ordinary control dictionary.
    var hostsCameraViewfinder: Bool { get }
    /// The accessibility identifier of the step Back item.
    var backIdentifier: String { get }
    /// Whether step Back leaves the modal when a blocking operation is running.
    var backWhileBusyExits: Bool { get }
    /// The identifier of the trailing toolbar submit action.
    var confirmationIdentifier: String? { get }
    /// Whether the step footer remains pinned at accessibility text sizes instead of becoming a lazy collection row.
    var pinsFooterAtAccessibilitySizes: Bool { get }
    /// Whether ``footerView(forwardAction:)`` owns the step footer exclusively, so `nil` hides the footer instead of falling back.
    var ownsStepFooter: Bool { get }
    /// Whether a field needs a session-owned control before the generic registry runs.
    func canRender(_ field: ServerUIFormValue) -> Bool
    /// Whether a session-owned value has a valid native descriptor.
    func isValidDescriptor(_ field: ServerUIFormValue) -> Bool
    /// The stable field identifier the session expects in hosted and UI tests.
    func fieldIdentifier(_ field: ServerUIFormValue) -> String?
    /// The retained control for a session-owned field.
    func control(for field: ServerUIFormValue, identifier: String,
                 report: @escaping (any Error) -> Void) -> UKServerUIFormControl?
    /// The active step footer and the real button camera geometry must clear.
    func footerView(forwardAction: @escaping () -> Void) -> (view: UIView, clearanceAnchor: UIView)?
    /// Sections inserted after the header and status, before authored groups.
    func leadingSections(render: @escaping () -> Void) -> [UKFormSection]
    /// Rows appended to an authored group without rebuilding its retained controls.
    func trailingRows(forGroup groupID: String, render: @escaping () -> Void) -> [UKFormRow]
    /// Sections appended after an authored group.
    func trailingSections(afterGroup groupID: String, render: @escaping () -> Void) -> [UKFormSection]
}

extension UKServerUIFormSessionViews {
    var hostsCameraViewfinder: Bool { false }
    var backIdentifier: String { "sheet.back" }
    var backWhileBusyExits: Bool { false }
    var confirmationIdentifier: String? { nil }
    var pinsFooterAtAccessibilitySizes: Bool { false }
    var ownsStepFooter: Bool { false }
    func canRender(_ field: ServerUIFormValue) -> Bool { false }
    func isValidDescriptor(_ field: ServerUIFormValue) -> Bool { field.isValidDescriptor }
    func fieldIdentifier(_ field: ServerUIFormValue) -> String? { nil }
    func control(for field: ServerUIFormValue, identifier: String,
                 report: @escaping (any Error) -> Void) -> UKServerUIFormControl? { nil }
    func footerView(forwardAction: @escaping () -> Void) -> (view: UIView, clearanceAnchor: UIView)? { nil }
    func leadingSections(render: @escaping () -> Void) -> [UKFormSection] { [] }
    func trailingRows(forGroup groupID: String, render: @escaping () -> Void) -> [UKFormRow] { [] }
    func trailingSections(afterGroup groupID: String, render: @escaping () -> Void) -> [UKFormSection] { [] }
}
#endif
