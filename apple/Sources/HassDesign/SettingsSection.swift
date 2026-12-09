import SwiftUI


/// A warning or error shown inline under the control it concerns (web `InlineAlert`): the one inline alert for every
/// page (pattern: `.agents/patterns/info-box.md`).
///
/// An information status uses the action glyph, a warning is primary ink on an orange wash, and an error is red text with no box.
/// Assistive technology reads "Information:", "Warning:" or "Error:" before the message.
public enum InlineAlert {
    /// How serious the alert is.
    public enum Severity: Sendable {
        case info
        case warning
        case error
    }
}
