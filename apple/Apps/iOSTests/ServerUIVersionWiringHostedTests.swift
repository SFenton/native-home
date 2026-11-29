@testable import HassCore
import HassDemoHouse
import HassDesign
import UIKit
import XCTest
@testable import HassUI

// MARK: - The Version row the preferences provider builds

/// The About section of Settings reaches the screen through `UKServerUIPreferencesProvider`. This test builds the row the way the page
/// does, so a change to the provider's wiring (value, spoken value, hint, glyph, copy) fails here and not on a device.
@MainActor
final class ServerUIVersionWiringHostedTests: DemoHouseTestCase {
    private static let foldedWidths: [CGFloat] = [350, 466]

    @MainActor
    private final class ManualSleeper {
        struct Waiter {
            let duration: Duration
            let continuation: CheckedContinuation<Void, Never>
        }

        private(set) var waiting: [Waiter] = []

        func sleep(for duration: Duration) async {
            await withCheckedContinuation { waiting.append(.init(duration: duration, continuation: $0)) }
        }

        func release() {
            let ready = waiting
            waiting.removeAll()
            ready.forEach { $0.continuation.resume() }
        }
    }

    @MainActor
    private struct VersionHost {
        let renderer: UKServerUIRenderer
        let rendererWindow: UIWindow
        let page: UKServerUIPage
        let provider: UKServerUIPreferencesProvider
        let section: UKServerUISection
        let atom: UKServerUISettingsAtom
        let row: UKServerUIPreferenceRow
        let window: UIWindow
    }

    override func tearDown() async throws {
        HostedPage.hideTracked()
        HostedPage.resetGlobals()
        try await super.tearDown()
    }

    /// The version control as a publication authors it.
    private func versionControl() -> ServerUISettingsControl {
        ServerUISettingsControl(node: .init(id: "app-version", title: "Version", span: 1), sourceId: "preferences", kind: .version,
                                item: "", subtitle: "",
                                icon: .init(name: "info.circle", rendering: .canonical, unavailable: .fallback), destination: nil)
    }

    private func versionHost(about: AboutSettingsModel, width: CGFloat, authoredFooter: String = "",
                              state: UKServerUISectionState = .init(), mixed: Bool = false) throws -> VersionHost {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "version-footer-\(UUID().uuidString)"))
        let icons = AppIconPlatform(supportsAlternateIcons: { false }, currentName: { nil }, setName: { _ in })
        let provider = UKServerUIPreferencesProvider(
            id: "preferences", blur: BackdropBlurSettings(defaults: defaults),
            icons: AppIconPickerModel(platform: icons), about: about, defaults: defaults, isCurrentSession: { true })
        let (renderer, rendererWindow, _) = try ServerUIRendererFixture.host()
        rendererWindow.isHidden = true
        let page = try ServerUIRendererFixture.root(renderer)
        let atom = UKServerUISettingsAtom()
        try atom.bind(versionControl(), provider: provider, page: page)
        let row = try XCTUnwrap(atom.content as? UKServerUIPreferenceRow)
        var children: [UIView] = [atom]
        if mixed {
            let reset = ServerUISettingsControl(
                node: .init(id: "reset-background-blur", title: "Reset to Default", span: 1),
                sourceId: "preferences", kind: .resetBlur, item: "", subtitle: "",
                icon: .init(name: "arrow.counterclockwise", rendering: .canonical, unavailable: .fallback),
                destination: nil)
            let resetAtom = UKServerUISettingsAtom()
            try resetAtom.bind(reset, provider: provider, page: page)
            children.append(resetAtom)
        }
        let value = ServerUICompositionDocument.Section(
            node: .init(id: "about", title: "About", span: 1), header: "About", footer: authoredFooter,
            style: .moduleList, density: .thin, hasGlyphs: true, spacing: .points(8), children: [])
        let section = UKServerUISection()
        section.apply(value, children: children, surface: .page, state: state)
        let controller = UIViewController()
        let column = UKColumnView(spacing: 0,
                                  insets: UIEdgeInsets(top: 0, left: HassTokens.Spacing.l, bottom: 0, right: HassTokens.Spacing.l))
        column.setViews([section])
        controller.view.addSubview(column)
        let window = HostedPage.show(controller, size: CGSize(width: width, height: 800), inScene: false)
        column.frame = controller.view.bounds
        for _ in 0..<3 { HostedPage.wait(0.05); window.layoutIfNeeded() }
        return .init(renderer: renderer, rendererWindow: rendererWindow, page: page, provider: provider,
                     section: section, atom: atom, row: row, window: window)
    }

    private func footerLabel(in section: UKServerUISection, identifier: String) -> UILabel? {
        HostedPage.descendants(of: section).compactMap { $0 as? UILabel }.first {
            $0.accessibilityIdentifier == identifier
        }
    }

    private func box(_ view: UIView, in window: UIWindow) -> CGRect {
        view.convert(view.bounds, to: window)
    }

    /// UX and accessibility: the provider's Version row shows the build text, reads the spoken version, carries the copy hint and the
    /// `info.circle` glyph with no chevron, and a tap copies the build text.
    func testThePreferencesProviderBuildsTheVersionRowFromTheAboutModel() throws {
        var copied: [String] = []
        let about = AboutSettingsModel(info: ["CFBundleShortVersionString": "1.4.2", "CFBundleVersion": "318"], pasteboard: { copied.append($0) })
        let icons = AppIconPlatform(supportsAlternateIcons: { false }, currentName: { nil }, setName: { _ in })
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "version-wiring-\(UUID().uuidString)"))
        let provider = UKServerUIPreferencesProvider(id: "preferences", blur: BackdropBlurSettings(defaults: defaults),
                                                     icons: AppIconPickerModel(platform: icons), about: about, defaults: defaults,
                                                     isCurrentSession: { true })
        let (renderer, window, _) = try ServerUIRendererFixture.host()
        defer { window.isHidden = true }
        let page = try ServerUIRendererFixture.root(renderer)
        let atom = UKServerUISettingsAtom()
        let made = try provider.make(versionControl(), host: atom, page: page)
        let row = try XCTUnwrap(made as? UKServerUIPreferenceRow)
        atom.install(row, identifier: "app-version")
        HostedPage.wait(0.05)
        XCTAssertEqual(row.value, about.text)
        XCTAssertEqual(row.accessibilityValue, about.spokenText, "VoiceOver reads the spoken version")
        XCTAssertEqual(row.accessibilityHint, AboutSettingsModel.copyHint)
        XCTAssertEqual(row.row.rowContent.symbol, "info.circle")
        XCTAssertFalse(row.row.rowContent.showsChevron)
        XCTAssertTrue(row.accessibilityTraits.contains(.button))
        row.onTap?()
        XCTAssertEqual(copied, [about.text], "a tap copies the build text, not the spoken form")
    }

    /// UX and accessibility: one folded-Duo Version row contributes its model's footer, confirms immediately, returns after the model's
    /// injected two-second wait and keeps the same mounted row and geometry.
    func testVersionFooterConfirmsInPlaceAndReturnsToIdleAtFoldedDuoWidths() async throws {
        for width in Self.foldedWidths {
            let sleeper = ManualSleeper()
            var copied: [String] = []
            var spoken: [String] = []
            let about = AboutSettingsModel(
                info: ["CFBundleShortVersionString": "1.4.2", "CFBundleVersion": "318"],
                pasteboard: { copied.append($0) }, sleeper: { await sleeper.sleep(for: $0) })
            let host = try versionHost(about: about, width: width)
            defer { host.window.isHidden = true; host.rendererWindow.isHidden = true }
            Announcer.sink = { spoken.append($0) }
            defer { Announcer.sink = nil }
            let mountedRow = try XCTUnwrap(host.atom.content as? UKServerUIPreferenceRow)
            let geometry = box(mountedRow, in: host.window)
            let identifier = versionControl().node.id + ".footer"
            XCTAssertEqual(footerLabel(in: host.section, identifier: identifier)?.text, AboutSettingsModel.tapToCopyText)

            host.row.onTap?()

            XCTAssertEqual(copied, [about.text], "\(width): one tap performs one clipboard write")
            let confirmed = await HostedPage.settle {
                sleeper.waiting.count == 1
                    && self.footerLabel(in: host.section, identifier: identifier)?.text == AboutSettingsModel.copiedText
            }
            XCTAssertTrue(confirmed, "\(width): confirmation follows the tap")
            XCTAssertEqual(sleeper.waiting.map(\.duration), [AboutSettingsModel.copiedDuration])
            XCTAssertEqual(spoken, [AboutSettingsModel.copiedText], "\(width): VoiceOver announces the copy")
            XCTAssertTrue(host.atom.content === mountedRow, "\(width): copy feedback does not rebuild the action row")
            XCTAssertEqual(box(mountedRow, in: host.window), geometry, "\(width): copy feedback preserves Version geometry")

            sleeper.release()

            let reset = await HostedPage.settle {
                self.footerLabel(in: host.section, identifier: identifier)?.text == AboutSettingsModel.tapToCopyText
            }
            XCTAssertTrue(reset, "\(width): the model's manual wait returns the footer to idle")
            XCTAssertTrue(host.atom.content === mountedRow)
            XCTAssertTrue(HostedPage.descendants(of: host.section).contains { $0 === mountedRow })
            XCTAssertEqual(box(mountedRow, in: host.window), geometry)
            XCTAssertEqual(copied, [about.text], "\(width): resetting feedback writes the clipboard zero additional times")
        }
    }

    /// An authored section/footer provider owns its text, and a configured mixed group is too ambiguous for native copy feedback.
    func testVersionFooterDefersToAuthoredFootersAndDoesNotLeakIntoMixedGroups() async throws {
        for width in Self.foldedWidths {
            for owner in ["Published copy", "Provider copy"] {
                let sleeper = ManualSleeper()
                var copied = 0
                let about = AboutSettingsModel(pasteboard: { _ in copied += 1 }, sleeper: { await sleeper.sleep(for: $0) })
                let state = owner == "Provider copy" ? UKServerUISectionState(footer: owner) : .init()
                let authored = owner == "Published copy" ? owner : ""
                let host = try versionHost(about: about, width: width, authoredFooter: authored, state: state)
                defer { host.window.isHidden = true; host.rendererWindow.isHidden = true }
                XCTAssertTrue(HostedPage.descendants(of: host.section).compactMap { $0 as? UILabel }.contains { $0.text == owner })
                host.row.onTap?()
                let tapped = await HostedPage.settle { copied == 1 && sleeper.waiting.count == 1 }
                XCTAssertTrue(tapped)
                XCTAssertTrue(HostedPage.descendants(of: host.section).compactMap { $0 as? UILabel }.contains { $0.text == owner },
                              "\(width): \(owner) keeps ownership before and after a tap")
                XCTAssertNil(footerLabel(in: host.section, identifier: versionControl().node.id + ".footer"))
                sleeper.release()
                let reset = await HostedPage.settle { !about.didCopy }
                XCTAssertTrue(reset)
            }

            let sleeper = ManualSleeper()
            var copied = 0
            let about = AboutSettingsModel(pasteboard: { _ in copied += 1 }, sleeper: { await sleeper.sleep(for: $0) })
            let host = try versionHost(about: about, width: width, mixed: true)
            defer { host.window.isHidden = true; host.rendererWindow.isHidden = true }
            let identifier = versionControl().node.id + ".footer"
            XCTAssertNil(footerLabel(in: host.section, identifier: identifier))
            host.row.onTap?()
            let tapped = await HostedPage.settle { copied == 1 && sleeper.waiting.count == 1 }
            XCTAssertTrue(tapped)
            XCTAssertNil(footerLabel(in: host.section, identifier: identifier),
                         "\(width): a configured mixed group gets no native copy footer")
            sleeper.release()
            let reset = await HostedPage.settle { !about.didCopy }
            XCTAssertTrue(reset)
        }
    }
}
