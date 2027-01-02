import Foundation

// MARK: - Saved components (`sh.component-ref@1`)

/// The compile-time expansion of a document's saved components.
///
/// A document may carry a `componentLibrary` (saved nodes with named parameters) and `component-ref` nodes that stand for one entry.
/// This type turns the shape-checked publication into the document the compiler decodes: every reference is replaced by its entry's
/// body, so the pages and the UIKit renderer see plain nodes and nothing is resolved at run time. The same pure rules run in the
/// Studio (`src/shared/composition/components.ts`, `expandRef`).
///
/// - The root of an expansion takes the reference's id and width; every other node is `<reference id>~<its id>`, a character the
///   identifier alphabet excludes, so a derived id never equals an authored one.
/// - Each binding writes the reference's argument into one field of one body node. Nothing else changes: tab, option, source, page
///   and sheet ids are document-level names and stay as written.
/// - An entry may own data sources. Each use adds a copy, a source key of the body that names an owned source is rewritten to it, and a
///   binding may fill a field of the copy (the argument is not rewritten). The copy's id is `tpl-<n>`, not the Studio's
///   `<reference id>~<source id>`: the expression parser reads only identifiers, and nothing outside this file sees the name.
/// - Each library body is also compiled once, at its own pointer, whether or not anything uses it (``bodies``).
/// - Issues the compiler finds in an expansion move back to where the author can fix them: a bound field to `args/<name>`, the root's
///   placement to the reference's `componentId`, a limit to the reference (``remapped(_:)``). Anything else is the body's own fault,
///   found once when the body is compiled at its library pointer, and is not reported again for each use (the Studio does the same).
struct ServerUIComponentExpansion {
    typealias Issue = ServerUICompositionError

    /// A library body the compiler checks once at its own pointer.
    struct Body {
        /// `/document/componentLibrary/<i>/node`.
        let pointer: String
        /// The body with each nested reference replaced by a placeholder (a reference there is reported separately).
        let value: JSONValue
    }

    /// An argument that names a page, a sheet or a data source, checked once the document's catalogs are known.
    struct ArgumentReference {
        /// `page`, `modal` or `source`, a key of the compiler's catalogs.
        let catalog: String
        let id: String
        /// `<reference>/args/<name>`.
        let pointer: String
    }

    /// One use of a component: where the reference sits (and so where its expansion sits), which entry it expands, and which
    /// expansion pointers hold an argument.
    struct Region {
        let pointer: String
        let entry: Int
        /// The pointer inside the expansion of each bound field, to the parameter that filled it.
        let bound: [String: (name: String, values: Bool)]
    }

    /// The publication the compiler decodes: references replaced, `componentLibrary` removed.
    let expanded: JSONValue
    /// Whether the document holds a library or a reference, so it needs `sh.component-ref@1`.
    let usesComponents: Bool
    let usesValues: Bool
    /// Structural issues of the library and of the references, at the document's own pointers.
    let issues: [Issue]
    /// Every library body, in library order.
    let bodies: [Body]
    /// The arguments that name a page, a sheet or a source.
    let argumentReferences: [ArgumentReference]
    /// The data sources the expansion adds after the document's own: stand-ins for the entries' own while their bodies are checked, then
    /// one copy per use (see ``published(_:)``).
    let appendedSources: [AppendedSource]
    /// How many data sources the document itself holds, so which index an appended source has.
    let ownSourceCount: Int
    /// Whether an entry owns a Data Flow, so the document needs `sh.repeat@1`.
    let ownsFlows: Bool
    let ownsStreams: Bool
    private let regions: [Region]
    /// Argument pointers already refused for their value: what the compiler also finds there is the same fault, said twice.
    private let refusedArguments: Set<String>

    /// Expands `publication` (shape-checked already). A document without components is returned as it is.
    init(_ publication: JSONValue) {
        guard case .object(var envelope) = publication, case .object(var document)? = envelope["document"] else {
            self.init(expanded: publication, builder: nil)
            return
        }
        var builder = Builder()
        let uses = builder.run(&document)
        envelope["document"] = .object(document)
        self.init(expanded: uses ? .object(envelope) : publication, builder: uses ? builder : nil)
    }

    private init(expanded: JSONValue, builder: Builder?) {
        self.expanded = expanded
        usesComponents = builder != nil
        usesValues = builder?.usesValues ?? false
        issues = builder?.issues ?? []
        bodies = builder?.bodies ?? []
        argumentReferences = builder?.argumentReferences ?? []
        regions = builder?.regions ?? []
        appendedSources = builder?.appended ?? []
        ownSourceCount = builder?.ownSourceCount ?? 0
        ownsFlows = builder?.ownsFlows ?? false
        ownsStreams = builder?.ownsStreams ?? false
        refusedArguments = builder?.refusedArguments ?? []
    }

    // MARK: - Moving issues back

    /// `issues`, found in the expanded document, at the pointers an author can act on.
    func remapped(_ issues: [Issue]) -> [Issue] {
        guard !regions.isEmpty || !appendedSources.isEmpty else { return issues }
        return issues.compactMap(remap).filter { !($0.code != .invalidValue && refusedArguments.contains($0.pointer)) }
    }

    func remappedWarnings(_ warnings: [ServerUICompositionWarning]) -> [ServerUICompositionWarning] {
        warnings.compactMap { warning in
            let issue = Issue(.invalidCombination, warning.pointer)
            return remap(issue).map { .init(code: warning.code, pointer: $0.pointer) }
        }
    }

    /// Where an author can act on `issue`, or nil when it is the body's own and its library check reports it.
    private func remap(_ issue: Issue) -> Issue? {
        // A copy of an owned source: a bound field is the argument's fault; the stand-in for an entry's own is checked by the library.
        if let (index, relative) = appendedSource(at: issue.pointer) {
            let source = appendedSources[index]
            // A Data Flow's own fault is found once, in the stand-in the library check compiles, and is reported where the flow is written.
            if source.reference == nil { return source.libraryPointer.map { Issue(issue.code, $0 + relative, capability: issue.capability) } }
            guard let reference = source.reference,
                  let parameter = source.bound.first(where: { relative == $0.key || relative.hasPrefix($0.key + "/") })?.value else { return nil }
            return Issue(issue.code, ServerUICompositionJSON.pointer(reference + (parameter.values ? "/values" : "/args"), parameter.name), capability: issue.capability)
        }
        guard let region = regions.first(where: { issue.pointer == $0.pointer || issue.pointer.hasPrefix($0.pointer + "/") }) else { return issue }
        let relative = String(issue.pointer.dropFirst(region.pointer.count))
        func moved(to pointer: String) -> Issue { Issue(issue.code, pointer, capability: issue.capability) }
        if relative == "/args" || relative.hasPrefix("/args/") || relative == "/values" || relative.hasPrefix("/values/") { return issue }
        // The reference's own `componentId` is where the builder reports what is wrong with the use itself.
        if relative == "/componentId" { return issue }
        // The body's root decides where it may stand, so a refusal of its place belongs to the reference's `componentId`.
        let placement = relative.isEmpty || relative == "/type"
            || (issue.code == .invalidCombination && (relative == "/props/scopeProviderId" || relative == "/props/pinned"))
        if placement { return moved(to: region.pointer + "/componentId") }
        if issue.code == .invalidCombination && relative.hasSuffix("/type") {
            return moved(to: region.pointer + "/componentId")
        }
        if relative == "/id" || relative == "/layout" || relative == "/layout/span" || relative == "/layout/foldSide" { return moved(to: region.pointer + relative) }
        // A bound field, or anything inside one, is the argument's fault.
        if let parameter = region.bound.first(where: { relative == $0.key || relative.hasPrefix($0.key + "/") })?.value {
            return moved(to: ServerUICompositionJSON.pointer(region.pointer + (parameter.values ? "/values" : "/args"), parameter.name))
        }
        if issue.code == .limitExceeded { return moved(to: region.pointer) }
        return nil
    }

    // MARK: - Shared walks

    /// `node` with each child (and each tab's and area's child) run through `visit`, given the child's pointer. A stack's own names for its
    /// children follow them.
    static func mapChildren(_ node: JSONValue, at pointer: String, _ visit: (JSONValue, String) -> JSONValue) -> JSONValue {
        guard case .object(var object) = node else { return node }
        func list(_ value: JSONValue?, at path: String) -> JSONValue? {
            guard let items = value?.array else { return nil }
            return .array(items.enumerated().map { visit($1, "\(path)/\($0)") })
        }
        if node["type"]?.string == "local-tabs" {
            for key in ["tabs", "blocks"] {
                guard let groups = object[key]?.array else { continue }
                object[key] = .array(groups.enumerated().map { index, group in
                    guard case .object(var entry) = group,
                          let children = list(entry["children"], at: "\(pointer)/\(key)/\(index)/children") else { return group }
                    entry["children"] = children
                    return .object(entry)
                })
            }
        } else if let children = list(object["children"], at: "\(pointer)/children") {
            if node["type"]?.string == "overlay", case .object(var props)? = object["props"], let anchors = props["anchors"]?.array {
                let ids = Dictionary(zip(node["children"]?.array ?? [], children.array ?? []).compactMap { old, new in old["id"]?.string.flatMap { id in new["id"].map { (id, $0) } } }, uniquingKeysWith: { first, _ in first })
                props["anchors"] = .array(anchors.map { anchor in guard case .object(var copy) = anchor, let id = copy["childId"]?.string, let next = ids[id] else { return anchor }; copy["childId"] = next; return .object(copy) })
                object["props"] = .object(props)
            }
            if node["type"]?.string == "stack", let props = object["props"] {
                object["props"] = following(children, from: node["children"]?.array ?? [], in: props)
            }
            object["children"] = children
        }
        return .object(object)
    }

    /// A stack's `props` with the ids that name its children (its groups, and what a collapse measures) following the children from `before`
    /// to `after`.
    private static func following(_ after: JSONValue, from before: [JSONValue], in props: JSONValue) -> JSONValue {
        guard case .object(var changed) = props, changed["groups"] != nil || changed["collapse"] != nil, let after = after.array else { return props }
        let ids = Dictionary(zip(before, after).compactMap { old, new in old["id"]?.string.flatMap { id in new["id"].map { (id, $0) } } }, uniquingKeysWith: { first, _ in first })
        func renamed(_ value: JSONValue, _ key: String) -> JSONValue {
            guard case .object(var object) = value, let listed = object[key]?.array else { return value }
            object[key] = .array(listed.map { $0.string.flatMap { ids[$0] } ?? $0 })
            return .object(object)
        }
        func grouped(_ value: JSONValue) -> JSONValue {
            guard case .object(var object) = value, let groups = object["groups"]?.array else { return value }
            object["groups"] = .array(groups.map { renamed($0, "children") })
            return .object(object)
        }
        if let collapse = changed["collapse"] { changed["collapse"] = grouped(renamed(collapse, "fits")) }
        return grouped(.object(changed))
    }

    /// The node `reference` stands for while it cannot be expanded (a missing entry, or a reference inside a body): a blank text node with
    /// the reference's id and width, so decoding goes on and the reference's own issue is the one reported.
    static func placeholder(for reference: JSONValue) -> JSONValue {
        .object([
            "id": reference["id"] ?? .string(""), "title": .string(""), "type": .string("text"),
            "layout": .object(["span": reference["layout"]?["span"] ?? .number(1)].merging(
                reference["layout"]?["foldSide"].map { ["foldSide": $0] } ?? [:]) { $1 }),
            "props": .object([
                "value": .object(["type": .string("literal"), "value": .string("")]),
                "style": .string("body"), "unavailableText": .string("")
            ])
        ])
    }
}
