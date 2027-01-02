import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// An SF Symbol name. The view checks platform availability before drawing it.
public enum ActivitySymbol {
    public static let fallback = "circle.dashed"
    public static let attentionFallback = "exclamationmark"
    public static func isValid(_ value: String) -> Bool {
        value.utf8.count <= 80 && value.range(of: #"^[a-z0-9][a-z0-9.-]{0,79}$"#, options: .regularExpression) == value.startIndex..<value.endIndex
    }
    public static func isAvailable(_ value: String) -> Bool {
        guard isValid(value) else { return false }
        #if canImport(UIKit)
        return UIImage(systemName: value) != nil
        #elseif canImport(AppKit)
        return NSImage(systemSymbolName: value, accessibilityDescription: nil) != nil
        #else
        return true
        #endif
    }
    public static func resolved(_ value: String?, attention: Bool = false) -> String {
        guard let value, isValid(value) else { return attention ? attentionFallback : fallback }
        return value
    }
}
