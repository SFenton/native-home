@testable import HassCore
@testable import HassUI
import UIKit
import XCTest

// MARK: - Profile section footer ownership

@MainActor
final class ServerUIProfilePeopleSectionTests: XCTestCase {
    private let familyWidths: [CGFloat] = [390, 466, 834]

    private func definition(footer: String = "") -> ServerUICompositionDocument.Section {
        .init(node: .init(id: "group", title: "Group", span: 1), header: "Group", footer: footer,
              style: .plain, density: .thin, hasGlyphs: false, spacing: .points(8), children: [])
    }

    private func labels(in view: UIView) -> [UILabel] {
        view.subviews.compactMap { $0 as? UILabel } + view.subviews.flatMap { labels(in: $0) }
    }

    func testOrderedRowsAndFooterChangeOnTheSameMountedSection() {
        for width in familyWidths {
            let section = UKServerUISection(), atom = UKServerUISettingsAtom(), slot = UIStackView()
            let parent = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 900))
            parent.addSubview(section)
            section.frame = parent.bounds
            atom.install(slot, identifier: "roster")
            section.apply(definition(), children: [atom], surface: .sheet)
            section.layoutIfNeeded()

            let away = ProfileSummary.Person(id: "sample-b", name: "B", state: "not_home")
            let home = ProfileSummary.Person(id: "sample-a", name: "A", state: "home")
            let phases: [([ProfileSummary.Person], String)] = [
                ([], "0 of 0 Home"), ([away, home], "1 of 2 Home"), ([], "0 of 0 Home"),
                ([away, home], "1 of 2 Home"), ([away], "0 of 1 Home"),
            ]
            var previous: [ProfileSummary.Person]?
            for (people, count) in phases {
                UKServerUIProfileProvider.showPeople(people.map { ($0, nil) }, in: slot, host: atom,
                                                     controlID: "roster", previous: &previous)
                XCTAssertEqual(slot.arrangedSubviews.map(\.accessibilityIdentifier), people.map { "profile.person." + $0.id })
                XCTAssertEqual(slot.arrangedSubviews.map(\.accessibilityLabel), people.map { "\($0.name), \($0.stateText)" })
                XCTAssertEqual(labels(in: section).first { $0.accessibilityIdentifier == "roster.footer" }?.text, count)
                XCTAssertEqual(section.isHidden, people.isEmpty)
                XCTAssertTrue(section.superview === parent)
                XCTAssertTrue(atom.isDescendant(of: section))
                XCTAssertTrue(atom.content === slot)
            }
        }
    }

    func testEmptyContributionYieldsToOtherOwnersAndPresentation() {
        for width in familyWidths {
            let section = UKServerUISection(), atom = UKServerUISettingsAtom()
            section.frame = CGRect(x: 0, y: 0, width: width, height: 900)
            let empty = UKServerUISectionFooterContribution(text: "0 of 0 Home", accessibilityIdentifier: "roster.footer", showsSection: false)
            atom.setSectionFooterContribution(empty)
            let owners: [(String, String?, String?)] = [
                ("Published", nil, "Published"), ("", "Provided", "Provided"), ("", "", nil),
                ("Published", "Provided", "Provided"), ("Published", "", nil),
            ]
            for (authored, provided, expected) in owners {
                section.apply(definition(footer: authored), children: [atom], surface: .sheet, state: .init(footer: provided))
                section.layoutIfNeeded()
                XCTAssertFalse(section.isHidden)
                let ownerText = labels(in: section).compactMap(\.text).filter { ["Provided", "Published", empty.text].contains($0) }
                XCTAssertEqual(ownerText, [expected].compactMap { $0 })
                XCTAssertFalse(labels(in: section).contains { $0.accessibilityIdentifier == "roster.footer" })
            }

            section.apply(definition(), children: [atom], surface: .sheet)
            XCTAssertTrue(section.isHidden)
            let other = UKServerUISettingsAtom()
            other.setSectionFooterContribution(.init(text: "Other", accessibilityIdentifier: "other.footer"))
            section.apply(definition(), children: [atom, other], surface: .sheet)
            atom.setSectionFooterContribution(nil)
            atom.setSectionFooterContribution(empty)
            XCTAssertFalse(section.isHidden)
            XCTAssertTrue(other.isDescendant(of: section))
            XCTAssertFalse(labels(in: section).contains { $0.accessibilityIdentifier?.hasSuffix(".footer") == true })

            section.apply(definition(), children: [other], surface: .sheet)
            XCTAssertFalse(section.isHidden)
            XCTAssertEqual(labels(in: section).first { $0.accessibilityIdentifier == "other.footer" }?.text, "Other")
            section.apply(definition(), children: [atom], surface: .sheet, state: .init(visible: false))
            atom.setSectionFooterContribution(.init(text: "Restored", accessibilityIdentifier: "roster.footer"))
            XCTAssertTrue(section.isHidden)
            section.apply(definition(), children: [atom], surface: .sheet)
            XCTAssertFalse(section.isHidden)
        }
    }
}
