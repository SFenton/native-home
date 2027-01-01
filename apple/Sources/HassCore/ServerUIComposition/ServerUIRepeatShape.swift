import Foundation

// MARK: - Closed grammar of the repeat node

/// The closed shape of the `repeat` node (`sh.repeat@1`), kept apart from ``ServerUICompositionShape``'s tables so the lanes that extend those
/// tables do not collide. It is referenced from one line of the table it extends.
extension ServerUICompositionShape {
    private static let repeatPaging: Shape = object([
        "compact": .number(1, 12, integer: true), "regular": .number(1, 12, integer: true),
        // Each factor is above 0 and at most 1; the least positive number stands for "above 0".
        "scaleByTextSize": .optional(array(.number(Double.leastNonzeroMagnitude, 1, integer: false), 4, minimum: 4)),
        "minimum": .optional(.number(1, 12, integer: true)), "indicator": .optional(.bool),
        "buttons": .optional(.choice(ServerUIRepeat.Buttons.allCases.map(\.rawValue))), "label": .optional(title),
        "sizing": .optional(.choice(ServerUIRepeat.PagingSizing.allCases.map(\.rawValue))),
        "buttonPlacement": .optional(.choice(ServerUIRepeat.ButtonPlacement.allCases.map(\.rawValue))),
        "previousLabel": .optional(title), "nextLabel": .optional(title)
    ])

    private static let repeatProps: Shape = object([
        "providerId": id, "axis": .choice(ServerUIRepeat.Axis.allCases.map(\.rawValue)), "spacing": space,
        "recordSet": .optional(.choice(ServerUIRepeat.RecordSet.allCases.map(\.rawValue))),
        "limit": .optional(.number(1, 500, integer: true)),
        "loadMore": .optional(object(["label": .optional(title), "loadingLabel": .optional(title), "retryLabel": .optional(title),
                                      "trigger": .choice(["button", "near-end"])])),
        "truncatedText": .optional(title),
        "paging": .optional(repeatPaging),
        "placeholder": .optional(object([
            "count": .number(1, Double(ServerUIRepeat.maximumPlaceholders), integer: true),
            "presentation": .optional(.choice(ServerUIRepeat.Presentation.Placeholder.allCases.map(\.rawValue)))
        ])),
        "cellMinHeight": repeatMinHeight, "messageMinHeight": repeatMinHeight,
        "messageStyle": .optional(.choice(ServerUIRepeat.Presentation.MessageStyle.allCases.map(\.rawValue))),
        "stalePresentation": .optional(.choice(ServerUIRepeat.Presentation.Stale.allCases.map(\.rawValue))),
        "loadingText": title, "emptyText": title, "unavailableText": title, "errorText": title, "staleText": title
    ].merging(repeatCollectionProps) { _, new in new })

    private static let repeatMinHeight: Shape = .optional(.number(1, Double(ServerUIRepeat.maximumMinimumHeight), integer: true))

    /// The `repeat` node over the fields every node has.
    static func repeatNodes(base: [String: Shape]) -> [String: Shape] {
        ["repeat": object(base.merging(["type": fixed("repeat"), "props": repeatProps, "children": array(.component, 3, minimum: 1)]) { _, rhs in rhs })]
    }
}
