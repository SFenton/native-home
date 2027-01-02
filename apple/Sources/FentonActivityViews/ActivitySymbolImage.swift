import FentonActivityModel
import SwiftUI

/// Draws only SF Symbols that exist on this OS; older devices keep a neutral symbol.
struct ActivitySymbolImage: View {
    let glyph: String
    let size: CGFloat
    let color: Color
    var weight: Font.Weight = .semibold
    var attention = false
    static func isAvailable(_ symbol: String) -> Bool {
        ActivitySymbol.isAvailable(symbol)
    }
    var body: some View {
        Image(systemName: Self.isAvailable(glyph) ? glyph : (attention ? ActivitySymbol.attentionFallback : ActivitySymbol.fallback))
            .font(.system(size: size, weight: weight))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}
