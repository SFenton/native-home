import AppKit
import FentonActivityModel
@testable import FentonActivityViews
import SwiftUI
import Testing

/// The Live Activity problem card with and without a one-update failure notice, on the Mac test host
/// (`.agents/design/live-activity-attention-notice.md`). The macOS host has no accessibility tree, so which lines the card
/// draws and in what order is read from its view value with ``ControlProbe`` (every string in declaration order, which is
/// reading order), and its height from a hosted layout at each text size. The journeys (`LiveActivityJourneyTests`) check the
/// same on devices.
@MainActor
struct AttentionCardNoticeTests {
    private static let now = Date(timeIntervalSince1970: 1_792_249_200)

    private func card(_ name: String) throws -> ActivityCard {
        let fixture = try #require(HomeActivityFixtures.fixture(name, now: Self.now))
        return ActivityCard(attributes: fixture.attributes, state: fixture.state, now: Self.now)
    }

    private func problemCard(_ card: ActivityCard, showsMark: Bool = true) throws -> AttentionCardView {
        AttentionCardView(card: card, problem: try #require(card.attention), showsMark: showsMark)
    }

    /// The strings the card's own lines hold, in reading order: its text, identifiers and labels, up to where the buttons
    /// start carrying the whole card (they begin with its tag).
    private func strings(_ card: ActivityCard) throws -> [String] {
        let all = ControlProbe.all(String.self, in: try problemCard(card).body)
        return Array(all.prefix { $0 != card.attributes.tag })
    }

    /// The card's height when laid out 370 pt wide at a text size.
    private func height(_ card: ActivityCard, size: DynamicTypeSize = .large, showsMark: Bool = true) throws -> CGFloat {
        _ = NSApplication.shared
        let view = HomeActivityLockScreenView(card: card, isFullscreen: !showsMark)
            .environment(\.dynamicTypeSize, size)
            .frame(width: 370)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: 370, height: 10)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    @Test func criticalOctagonDrawsAWhiteExclamationAtLockScreenAndIslandSizes() throws {
        _ = NSApplication.shared
        for size: CGFloat in [24, 28, 44] {
            let view = SeverityCircle(glyph: "exclamationmark", severity: .critical, diameter: size)
            let renderer = ImageRenderer(content: view.frame(width: size, height: size))
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            let bitmap = NSBitmapImageRep(cgImage: image)
            let middle = Int(size)
            let white = (0..<Int(size * 2)).filter { y in
                let color = bitmap.colorAt(x: middle, y: y)
                return (color?.redComponent ?? 0) > 0.9 && (color?.greenComponent ?? 0) > 0.9 && (color?.blueComponent ?? 0) > 0.9
            }
            #expect(white.count >= 3, "the symbol is white at \(size) pt")
            #expect(white.min().map { $0 > 3 } == true)
            #expect(white.max().map { $0 < Int(size * 2) - 3 } == true)
            let edge = try #require(bitmap.colorAt(x: 3, y: middle))
            #expect(edge.redComponent > edge.greenComponent + 0.2)
        }
    }

    /// Fails if: a problem card with a notice does not draw the notice words, or draws the instruction beside them.
    @Test func aNoticeStandsInPlaceOfTheInstruction() throws {
        let plain = try card("attention-warning")
        let amber = try card("attention-notice")
        let instruction = try #require(plain.attention?.message)
        #expect(try strings(plain).contains(instruction))
        #expect(!(try strings(plain).contains("Couldn't resume. Try again.")))
        let drawn = try strings(amber)
        #expect(drawn.contains("Couldn't resume. Try again."))
        #expect(!drawn.contains(instruction), "the instruction is not drawn while a notice stands")
        let stuck = try card("attention-notice")
        #expect(try strings(stuck).contains("Couldn't resume. Try again."))
        #expect(!(try strings(stuck).contains(try #require(stuck.attention?.message))))
    }

    /// Fails if: the notice is read before the problem line or the notice element loses its identifier, or the phrase stops
    /// speaking the instruction.
    @Test func theNoticeIsReadAfterTheProblemAndBeforeTheButtons() throws {
        let noticed = try card("attention-notice")
        let drawn = try strings(noticed)
        let problem = try #require(drawn.firstIndex(of: "liveactivity.attention"))
        let notice = try #require(drawn.firstIndex(of: "liveactivity.notice"))
        #expect(problem < notice)
        #expect(drawn.contains(noticed.spokenSummary), "the phrase still speaks the instruction")
        #expect(noticed.spokenSummary.contains(try #require(noticed.attention?.message)))
        #expect(!(try strings(card("attention-warning")).contains("liveactivity.notice")), "no notice element without a notice")
    }

    /// Fails if: either notice fixture grows past the 160 pt Lock Screen limit at the default size, or the card no longer
    /// has room for the buttons under the notice.
    @Test func theNoticeCardsFitTheLockScreenLimit() throws {
        for name in ["attention-notice", "attention-notice"] {
            let fitted = try height(try card(name))
            #expect(fitted <= 160 && fitted > 84, Comment(rawValue: "\(name) is \(fitted) pt tall"))
        }
        let plainFitted = try height(try card("attention-warning"))
        #expect(try height(try card("attention-notice")) <= plainFitted, "the notice replaces the instruction's lines, so the card is shorter")
    }

    /// Fails if: laying the card out at the largest text size (where the notice has no line limit) or in the StandBy form (no
    /// corner mark) draws a card shorter than the default one or taller than the Lock Screen form. The Mac host does not scale
    /// text with the size, so the wrapping itself is checked by the journeys at accessibility 5.
    @Test func theLargestTextSizeAndStandByLayOutTheNoticeCard() throws {
        let amber = try card("attention-notice")
        let normal = try height(amber)
        #expect(try height(amber, size: .accessibility5) >= normal)
        #expect(try height(amber, showsMark: false) <= normal)
        #expect(try height(try card("attention-notice"), size: .accessibility5) > 84)
    }
}
