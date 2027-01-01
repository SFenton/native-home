import CryptoKit
import Foundation
import FentonActivityModel

// MARK: - Form-flow capability helpers

/// Mirrors Studio `formFlowCapabilities`'s `hasPredicate`, reporting whether a flow JSON tree contains a predicate node.
private func formFlowContainsPredicate(_ value: JSONValue) -> Bool {
    let predicateTypes = Set(["state", "numeric", "viewer", "viewer-person", "all", "any", "not",
                              "compare", "in", "exists", "touched", "operation"])
    switch value {
    case .array(let values):
        return values.contains(where: formFlowContainsPredicate)
    case .object(let object):
        if object["type"] == .string("literal") { return false }
        if let type = object["type"]?.string,
           predicateTypes.contains(type), !(type == "viewer" && object["field"] != nil) {
            return true
        }
        return object.values.contains(where: formFlowContainsPredicate)
    default:
        return false
    }
}

// MARK: - Pure compilation

struct ServerUICompositionCompiler {
    typealias D = ServerUICompositionDocument
    typealias Issue = ServerUICompositionError
    var issues: [Issue] = []
    var warnings: [ServerUICompositionWarning] = []
    var requirements: Set<String> = ["sh.composition@1"]
    private var catalogs: [String: [String: String]] = [:]
    private var pageRefs: [(String, String)] = []
    private var modalRefs: [(String, String)] = []
    private var presentRefs: [(String, String, [String: ServerUIOperand], ServerUIExpressionParser.Scope?, SurfaceKind, String?)] = []
    private var tabRefs: [(String, String)] = []
    /// What kind of surface the walk is inside: a push to a level of a sheet is valid only from a modal or a level (`sh.sheet-levels@1`).
    private enum SurfaceKind { case page, modal, level, leavingSheet, library }
    private var surfaceKind = SurfaceKind.page
    private var surfaceID: String?
    /// Every `push`: its target, pointer, surface kind and originating surface ID.
    private var pushRefs: [(String, String, SurfaceKind, String?)] = []
    private var reads: [(D.Read, String)] = []
    private var forecastSurfaceIDs: [String: String] = [:]
    private var forecastSourcesBySurface: [String: Set<String>] = [:]
    var weatherRecordRefs: [(recordSet: ServerUIRepeat.RecordSet, sourceID: String, pointer: String)] = []
    private var powerRefs: [(String, String, Issue.Code, Bool)] = []
    private var homeRefs: [(String, String, String)] = []
    private var homePowerRefs: [(String, String, String)] = []
    private var climateRefs: [(control: ServerUIClimateControl, propsAt: String, sourceAt: String, menusAt: String?)] = []
    private var dialTemperatureRefs: [(String, String)] = []
    private var roomRefs: [(String, String, Bool)] = []
    private var visibilityRefs: [(String, String)] = []
    private var deviceRefs: [(ServerUIRoomDeviceControl, String)] = []
    private var providerControlRefs: [(ServerUIDeviceControl, String)] = []
    private var bedroomRefs: [(String, [ServerUIBedroomControl.ProviderKind], String)] = []
    private var titleSourceRefs: [(String, String)] = []
    private var remoteRefs: [(String, String)] = []
    private var vacuumRefs: [(D.VacuumControl, String)] = []
    private var profileRefs: [(String, String)] = []
    private var settingsRefs: [(ServerUISettingsControl, String)] = []
    private var cameraRefs: [(String, String, Bool)] = []
    private var cameraPresentations: [(String, String, String)] = []
    var dependencies: [(String, String, String)] = []
    /// The Data Flows compiled so far, and the nodes that name a flow (or any source) as the provider of their rows (`sh.pipeline@1`).
    var flowCount = 0
    var providerRefs: [ServerUIFlowProviderRef] = []
    /// Form-flow refresh targets, checked once every collection and pipeline is known.
    var formFlowRefreshRefs: [(id: String, pointer: String, isSource: Bool)] = []
    /// Tolerates evaluation-corpus subjects that Studio's runner never validates.
    var formFlowEvaluationOnly = false
    private var nodeCount = 0
    private var localFields: [D.LocalField] = []
    /// The document's decoded style library, which `state-tile` nodes check their bindings against.
    private var stateLibrary: ServerUIStateStyleLibrary?
    private var localActions: [(String, D.LocalValue, String)] = []
    private var actionLocalRefs: [(id: String, raw: JSONValue, pointer: String)] = []
    var continuousLocalRefs: [(String, String, (Double, Double, Double)?)] = []
    var continuousLiterals: [(String, D.LocalValue, String)] = []
    /// Expressions' source references, checked once every source is known.
    var expressionRefs: [ServerUIExpressionParser.Reference] = []
    private var optimisticRefs: [(sourceId: String, pointer: String)] = []
    private var actionOptimisticTargets: [(id: String, kind: String, key: String?, pointer: String)] = []
    /// Whether `control` operands are valid where the action being compiled sits (a bound control's own calls).
    var controlContext = false
    /// Stopper ids for the one call owned by a dial control; `nil` keeps the plain control dialect.
    var controlStoppers: [String]?
    /// Swipe, words and group checks that wait for the sources (`sh.state-words@1`).
    var tileContract = ServerUITileContractRefs()
    /// The document's saved components, expanded before decoding (`sh.component-ref@1`).
    private(set) var components = ServerUIComponentExpansion(.null)
    /// The record shape the walk is inside while it decodes the template of a `repeat` (`sh.repeat@1`); `item` and `index` mean something only there.
    var repeatScope: ServerUIExpressionParser.Scope?
    var repeatSiblings: [JSONValue] = []
    var collectionLocalFields: [D.LocalField]? { localFields }
    var repeatConsumers: [String: [Bool]] = [:]
    /// The document's data sources as written (after the components expanded), by id: a `repeat` reads the shape of its flow's records from here, since
    /// the pages are compiled before the sources are.
    var rawSources: [String: JSONValue] = [:]
    /// What the repeats of this compile found out about each flow they name, so a flow is decoded once.
    var repeatFlows: [String: ServerUIFlow?] = [:]
    /// What a stack with an action holds that takes a tap, found in the document as written (``ServerUIStackTapCheck``).
    private var stackTapIssues: [Issue] = []

    static func decode(_ bytes: Data, accepting known: Set<String>) throws -> ServerUICompositionPublication {
        var parser = try ServerUICompositionJSON(bytes)
        let json = try parser.parse()
        let versionIssues = [(json["envelopeVersion"], "/envelopeVersion"),
                             (json["document"]?["schemaVersion"], "/document/schemaVersion")].compactMap { value, pointer in
            value != nil && value != .string("2.0") ? Issue(.unsupportedSchema, pointer) : nil
        }
        if let first = ServerUICompositionShape.first(versionIssues) { throw first }
        // The document is serialized once: its size, the envelope overhead and its digest all derive from it.
        var documentCanonical: String?
        if let document = json["document"], case .object(var envelope) = json {
            let canonical = ServerUICompositionJSON.canonical(document)
            envelope["document"] = .null
            let overhead = ServerUICompositionJSON.canonical(.object(envelope)).utf8.count - "null".utf8.count
            guard canonical.utf8.count <= ServerUICompositionJSON.maximumDocumentBytes else { throw Issue(.limitExceeded, "/document") }
            guard overhead <= ServerUICompositionJSON.maximumOverheadBytes else { throw Issue(.limitExceeded, "") }
            documentCanonical = canonical
        }
        // A declared capability the app does not ship refuses the whole document before its shape is read.
        if let declared = json["capabilities"]?.array {
            try Self.refuseUnshippedCapabilities(declared.compactMap(\.string), accepting: known)
        }
        var unsupported = try ServerUICompositionShape.validate(json)
        if let tabs = json["document"]?["navigation"]?["tabs"]?.array, tabs.count > 5 {
            unsupported.append(Issue(.unsupportedCapability, "/document/navigation/tabs", capability: "sh.extended-tabs@1"))
        }
        let expansion = ServerUIComponentExpansion(json)
        let root = Cursor(expansion.expanded, "")
        let capabilities = try root.field("capabilities").array().map { try $0.string() }
        // A declared unknown requirement wins over equality or unsupported-profile diagnostics.
        // Unsupported variants cannot produce a typed first-slice plan.
        if let first = ServerUICompositionShape.first(unsupported) {
            try checkKnownCapabilities(capabilities, accepting: known)
            throw first
        }
        if let first = ServerUICompositionShape.first(ServerUIHttpComposition.issues(json)) { throw first }
        var compiler = Self()
        compiler.components = expansion
        compiler.stackTapIssues = ServerUIStackTapCheck.issues(in: json) + ServerUIRepeatCheck.issues(in: json)
        return try compiler.compile(root, capabilities: capabilities, accepting: known, documentCanonical: documentCanonical)
    }

    private mutating func compile(_ root: Cursor, capabilities: [String], accepting known: Set<String>,
                                  documentCanonical: String?) throws -> ServerUICompositionPublication {
        for source in root.value["document"]?["dataSources"]?.array ?? [] {
            if let id = source["id"]?.string, rawSources[id] == nil { rawSources[id] = source }
        }
        if components.ownsFlows { require("repeat") }
        var document = try document(root.field("document"))
        checkContinuousFollow(in: try root.field("document").value)
        if let held = root.value["document"], ServerUIAppearanceScan.holdsPair(held) { require(ServerUIAppearanceScan.capability) }
        if let held = root.value["document"], ServerUIInkScan.holdsRGBA(held) { require("text-style") }
        if let held = root.value["document"], ServerUIInkScan.holdsDialSystemInk(held) { require("dial-system-ink") }
        compileComponents()
        let updatedAt = try root.s("updatedAt"), publishedAt = try root.s("publishedAt")
        let updated = timestamp(updatedAt, at: "/updatedAt")
        let published = timestamp(publishedAt, at: "/publishedAt")
        if let updated, let published, updated > published { add(.invalidValue, "/updatedAt") }
        for (kind, ids) in [("pages", document.pages.map(\.id)), ("modals", document.modals.map(\.id)),
                            ("levels", document.levels.map(\.id))] {
            for (index, id) in ids.enumerated() { forecastSurfaceIDs["\(kind)/\(index)"] = id }
        }
        for ref in weatherRecordRefs {
            requireRead(ref.recordSet.capability, sourceID: ref.sourceID, at: ref.pointer)
        }
        validateReferences(document)
        document.forecastSourcesBySurface = forecastSourcesBySurface
        validateRouteArguments(try root.field("document").value, document: &document)
        validateChromeContexts(document)
        validateHides(document)
        // The tap check reads the document as written, so it joins after the expansion's issues are moved back.
        if let first = ServerUICompositionShape.first(components.remapped(issues) + stackTapIssues) { throw first }
        document.dataSources = components.published(document.dataSources)
        // The vacuum kinds the generic parts can draw become those parts here, after the document was checked as written.
        document = ServerUIVacuumLowering.lower(document)
        try Self.checkKnownCapabilities(capabilities, accepting: known)
        guard ServerUITileInkDefault.matches(capabilities, requirements: requirements) else {
            throw Issue(.capabilityManifestMismatch, "/capabilities")
        }
        let manifest = try root.field("document").field("assets")
        let digest = SHA256.hash(data: Data(ServerUICompositionJSON.canonical(manifest.value).utf8))
            .map { String(format: "%02x", $0) }.joined()
        guard try root.s("assetManifestSha256") == digest else { throw Issue(.assetIntegrity, "/assetManifestSha256") }
        let documentDigest = try SHA256.hash(data: Data((documentCanonical ?? ServerUICompositionJSON.canonical(root.field("document").value)).utf8))
            .map { String(format: "%02x", $0) }.joined()
        return try ServerUICompositionPublication(
            envelopeVersion: root.s("envelopeVersion"), publisherId: root.s("publisherId"),
            revision: root.i("revision"), updatedAt: updatedAt, publishedAt: publishedAt,
            capabilities: capabilities, assetManifestSha256: digest, document: document,
            documentSha256: documentDigest, warnings: components.remappedWarnings(warnings)
        )
    }

    /// Saved components (`sh.component-ref@1`): each library body is compiled once at its own pointer (its nodes stay out of the total), and an
    /// argument that names a page, a sheet or a source must find it.
    private mutating func compileComponents() {
        if components.usesComponents { require("component-ref") }
        if components.usesValues { require("component-values") }
        issues += components.issues
        // A library body has no surface of its own: the push check runs where it is used.
        surfaceKind = .library
        defer { surfaceKind = .page }
        for body in components.bodies {
            let outside = nodeCount
            nodeCount = 0
            do { _ = try component(Cursor(body.value, body.pointer), depth: 1, gridChild: false) } catch let issue as Issue { issues.append(issue) } catch {}
            nodeCount = outside
        }
        // A `page-id` argument may name a sheet's level or another modal; the push it fills carries the context check where it is used.
        for argument in components.argumentReferences where catalogs[argument.catalog]?[argument.id] == nil {
            if argument.catalog == "page" && catalogs["level"]?[argument.id] != nil { continue }
            if argument.catalog == "page" && catalogs["modal"]?[argument.id] != nil {
                requirements.insert(ServerUIIngestedCapabilities.sheetModalPush)
                continue
            }
            add(.invalidReference, argument.pointer)
        }
    }

    /// Throws the first `unsupported_capability` issue, in declaration order, among the declared capabilities, ignoring malformed ones.
    private static func refuseUnshippedCapabilities(_ capabilities: [String], accepting known: Set<String>) throws {
        for (index, capability) in capabilities.enumerated() where !known.contains(capability) {
            guard ServerUICompositionShape.matches(capability, "^[a-z][a-z0-9]*(\\.[a-z][a-z0-9-]*)+@[1-9][0-9]*$") else { continue }
            // Declaration order, so the lowest index is first (the Studio's order; a string sort would put 10 before 6).
            throw Issue(.unsupportedCapability, "/capabilities/\(index)", capability: capability)
        }
    }

    private static func checkKnownCapabilities(_ capabilities: [String], accepting known: Set<String>) throws {
        var issues: [Issue] = []
        for (index, capability) in capabilities.enumerated() {
            let pointer = "/capabilities/\(index)"
            if !ServerUICompositionShape.matches(capability, "^[a-z][a-z0-9]*(\\.[a-z][a-z0-9-]*)+@[1-9][0-9]*$") {
                issues.append(Issue(.invalidValue, pointer))
            } else if !known.contains(capability) {
                issues.append(Issue(.unsupportedCapability, pointer, capability: capability))
            }
        }
        if let first = ServerUICompositionShape.first(issues) { throw first }
    }

    private mutating func document(_ c: Cursor) throws -> D {
        if let value = c.value["stateStyles"] {
            require("state-style")
            let decoded = ServerUIStateStyles.decodeLibrary(value, at: c.path("stateStyles"))
            for (index, entry) in decoded.library.entries.enumerated() {
                register(entry.style.id, catalog: "state-style", at: c.path("stateStyles") + "/styles/\(index)/id")
            }
            issues.append(contentsOf: decoded.issues)
            stateLibrary = decoded.library
            if decoded.library.usesFills { require("state-style-fills") }
            if decoded.library.usesFillInk { require("tile-ink") }
            if decoded.library.usesGlyphTint { require("state-style-glyph-tint") }
        }
        if c.value["localState"] != nil {
            require("local-state")
            localFields = try c.field("localState").array().map { try localField($0) }
        }
        let pages = try c.field("pages").array().map { p -> D.Page in
            let surface = try surface(p)
            let chrome = try pageChrome(p)
            register(surface.id, catalog: "surface", at: p.path("id"))
            register(surface.id, catalog: "page", at: p.path("id"))
            let route: D.RouteLayout = try p.field("navigation").e("type")
            if route == .columns { require("navigation-columns") }
            return D.Page(surface: surface, navigation: route,
                columnPlaceholder: try p.field("navigation").optionalString("placeholder"),
                standaloneColumns: try route == .columns ? p.field("navigation").b("standalone") : false,
                columnsOnDemand: p.value["navigation"]?["onDemand"]?.bool ?? false,
                hides: chrome.hides, wideOpen: chrome.wideOpen)
        }
        surfaceKind = .modal
        let modals = try c.field("modals").array().map { m -> D.Modal in
            let surface = try surface(m)
            register(surface.id, catalog: "surface", at: m.path("id"))
            register(surface.id, catalog: "modal", at: m.path("id"))
            if case .inherit = surface.toolbar { add(.invalidCombination, m.path("toolbar")) }
            let presentation = try sheet(m.field("presentation"))
            if case .weatherAtmosphere = surface.layout.ground,
               presentation.appearance != .dark || presentation.adaptive || presentation.fullScreen {
                add(.invalidCombination, m.path("layout") + "/ground")
            }
            return D.Modal(surface: surface, presentation: presentation)
        }
        var levels: [D.Level] = []
        if c.value["levels"] != nil {
            require("sheet-levels")
            surfaceKind = .level
            levels = try c.field("levels").array().map { l -> D.Level in
                let surface = try surface(l)
                register(surface.id, catalog: "surface", at: l.path("id"))
                register(surface.id, catalog: "level", at: l.path("id"))
                if case .inherit = surface.toolbar { add(.invalidCombination, l.path("toolbar")) }
                return D.Level(surface: surface)
            }
        }
        surfaceKind = .page
        if pages.count + modals.count + levels.count > 512 { add(.limitExceeded, c.path("pages")) }
        let sources = try c.field("dataSources").array().map { try source($0) }
        let assets = try c.field("assets").array().map { try asset($0) }
        if assets.map(\.id) != assets.map(\.id).sorted() { add(.invalidValue, c.path("assets")) }
        let activities = try c.field("liveActivities").array().map { item -> ActivityPresentation in
            register(try item.s("id"), catalog: "activity", at: item.path("id"))
            register(try item.s("jobId"), catalog: "activity-job", at: item.path("jobId"))
            do { return try JSONDecoder().decode(ActivityPresentation.self, from: Data(ServerUICompositionJSON.canonical(item.value).utf8)) }
            catch { throw Issue(.invalidValue, item.pointer) }
        }
        if !activities.isEmpty { require("activity-presentation") }
        let extensions: NativeExtensionPresentation?
        if let value = c.value["extensions"] {
            require("native-extensions")
            // A route's `visibleWhen` may ask about the viewer only: the catalog is built without entity state.
            var named: [String: String] = [:]
            for route in try c.field("extensions").field("routes").array() {
                // A path or alias names one route only; the earlier pointer of a pair is the one reported.
                var names = [(try route.s("path"), route.path("path"))]
                if route.value["aliases"] != nil {
                    names += try route.field("aliases").array().map { (try $0.string(), $0.pointer) }
                }
                for (name, pointer) in names {
                    if let previous = named[name] { throw Issue(.duplicateID, min(previous, pointer)) }
                    named[name] = pointer
                }
                guard let rule = route.value["visibleWhen"] else { continue }
                require("visible-when")
                if !Self.asksOnlyAboutViewer(rule) { throw Issue(.invalidCombination, route.path("visibleWhen")) }
            }
            do { extensions = try NativeExtensionPresentation.decode(Data(ServerUICompositionJSON.canonical(value).utf8)) }
            catch { throw Issue(.invalidValue, c.path("extensions")) }
            if extensions?.linkPrefixes != nil || (extensions?.routes ?? []).contains(where: {
                !$0.aliases.isEmpty || !$0.keywords.isEmpty || $0.siri
            }) { require("route-links") }
            for (index, route) in (extensions?.routes ?? []).enumerated() {
                pageRefs.append((route.pageId, c.path("extensions") + "/routes/\(index)/pageId"))
                if let tab = route.tabId { tabRefs.append((tab, c.path("extensions") + "/routes/\(index)/tabId")) }
                for (offset, anchor) in (route.anchors ?? []).enumerated() {
                    modalRefs.append((anchor.modalId, c.path("extensions") + "/routes/\(index)/anchors/\(offset)/modalId"))
                }
            }
        } else { extensions = nil }
        return try D(
            schemaVersion: c.s("schemaVersion"), id: c.s("id"), name: c.s("name"),
            theme: theme(c.field("theme")), navigation: navigation(c.field("navigation")),
            pages: pages, modals: modals, dataSources: sources, variables: .init(),
            assets: assets, liveActivities: activities, localState: localFields,
            bootstrap: c.value["bootstrap"].map { try bootstrap(Cursor($0, c.path("bootstrap"))) },
            extensions: extensions,
            stateStyles: stateLibrary,
            levels: levels, declaresSheetLevels: c.value["levels"] != nil
        )
    }

    private mutating func bootstrap(_ c: Cursor) throws -> ServerUIBootstrapPolicy {
        require("bootstrap-policy")
        let steps = try c.field("setup").array().map {
            try ServerUIBootstrapPolicy.PermissionExplanation(permission: $0.e("permission"),
                                                               explanation: $0.value["explanation"]?.string)
        }
        let permissions = steps.map(\.permission)
        if Set(permissions).count != 3 ||
            (permissions.firstIndex(of: .notifications) ?? 3) > (permissions.firstIndex(of: .timeSensitive) ?? 0) {
            add(.invalidCombination, c.path("setup"))
        }
        return try .init(arrivalAnnouncement: c.s("arrivalAnnouncement"), setup: steps)
    }

    // MARK: - Policies, geometry and symbols

    private mutating func theme(_ c: Cursor) throws -> D.Theme {
        require("backdrop")
        return try D.Theme(appearance: c.e("appearance"), tokens: c.e("tokens"),
                           typography: c.e("typography"), background: background(c.field("background")))
    }
    private mutating func background(_ c: Cursor) throws -> D.Background {
        if try c.s("type") == "solid" { return try .solid(token: c.e("token")) }
        let blur = try c.field("blur")
        let blurPolicy: D.Blur
        if try blur.s("type") == "fixed" {
            blurPolicy = try .fixed(percent: blur.i("percent"))
        } else {
            blurPolicy = try .preference(key: blur.e("key"), initialPercent: blur.i("initialPercent"))
        }
        let scrim = try c.field("scrim")
        let scrimPolicy: D.Scrim
        if try scrim.s("type") == "canonical@1" {
            scrimPolicy = .canonical
        } else {
            let stops = try scrim.field("stops").array().map {
                try D.GradientStop(location: $0.n("location"), opacity: $0.n("opacity"))
            }
            let boost = try scrim.n("increasedContrastBoost")
            for index in stops.indices {
                if index > 0, stops[index].location <= stops[index - 1].location {
                    add(.invalidValue, scrim.path("stops") + "/\(index)/location")
                }
                if stops[index].opacity + boost > 1 { add(.invalidValue, scrim.path("stops") + "/\(index)/opacity") }
            }
            scrimPolicy = .gradient(stops: stops, increasedContrastBoost: boost)
        }
        require("assets.publisher")
        return try .downloaded(assetId: c.s("assetId"), recipe: c.e("recipe"), blur: blurPolicy,
                               scrim: scrimPolicy, motion: c.e("motion"), reducedTransparency: c.e("reducedTransparency"))
    }
    mutating func symbol(_ c: Cursor) throws -> D.Symbol {
        require("symbols")
        return try .init(name: c.s("name"), rendering: c.e("rendering"), unavailable: c.e("unavailable"))
    }
    func space(_ c: Cursor) throws -> D.Space {
        if try c.s("type") == "points" { return try .points(c.n("value")) }
        return try .token(c.e("name"))
    }
    private func insets(_ c: Cursor) throws -> D.Insets {
        try .init(top: space(c.field("top")), leading: space(c.field("leading")),
                  bottom: space(c.field("bottom")), trailing: space(c.field("trailing")))
    }
    private func width(_ c: Cursor) throws -> D.Width {
        if try c.s("type") == "unbounded" { return .unbounded }
        return try .points(c.n("value"))
    }
    private mutating func body(_ c: Cursor) throws -> D.BodyLayout {
        let ground = try c.field("ground")
        let groundPolicy: D.SurfaceGround
        if ground.value.string == "host" {
            groundPolicy = .host
        } else {
            require("surface-ground")
            let source = try ground.s("sourceId")
            homeRefs.append((source, "home-weather@1", ground.path("sourceId")))
            groundPolicy = .weatherAtmosphere(sourceId: source)
        }
        var layout = try D.BodyLayout(padding: insets(c.field("padding")), spacing: space(c.field("spacing")),
                                      maxWidth: width(c.field("maxWidth")), scroll: c.e("scroll"),
                                      chrome: c.e("chrome"), ground: groundPolicy)
        if c.value["foldSides"] != nil {
            require("fold-sides")
            layout.foldSides = true
        }
        return layout
    }

    // MARK: - Shell and presentation

    private mutating func navigation(_ c: Cursor) throws -> D.Navigation {
        require("shell")
        let tabs = try c.field("tabs").array().map { t -> D.Tab in
            let id = try t.s("id"), pageId = try t.s("pageId")
            register(id, catalog: "tab", at: t.path("id"))
            pageRefs.append((pageId, t.path("pageId")))
            var tab = try D.Tab(id: id, label: t.s("label"), icon: symbol(t.field("icon")), pageId: pageId, arguments: .init(),
                                visibleWhen: visibility(t))
            tab.badgeValue = try badgeValue(in: t)
            return tab
        }
        let pageId = try c.s("initialPageId")
        pageRefs.append((pageId, c.path("initialPageId")))
        let tab = try c.field("initialTabId")
        let tabId: String? = tab.value == .null ? nil : try tab.string()
        if let tabId {
            tabRefs.append((tabId, tab.pointer))
            if let selected = tabs.first(where: { $0.id == tabId }), selected.pageId != pageId {
                add(.invalidCombination, tab.pointer)
            }
        }
        let policy = try c.field("policy")
        var visibility: D.TabsVisibility?
        if c.value["tabsVisibility"] != nil {
            require("tabs-visibility")
            visibility = try c.e("tabsVisibility")
        }
        return try D.Navigation(
            initialPageId: pageId, initialTabId: tabId, initialArguments: .init(), tabs: tabs,
            policy: .init(type: policy.e("type"), tabSwitch: policy.e("tabSwitch"), reselect: policy.e("reselect"),
                          stackMotion: policy.e("stackMotion"), restoration: policy.e("restoration"),
                          selectionWhileModal: policy.e("selectionWhileModal")),
            chrome: .init(groups: groups(c.field("chrome").field("groups"))),
            tabsVisibility: visibility
        )
    }
    private mutating func groups(_ c: Cursor) throws -> [D.ChromeGroup] {
        require("chrome")
        return try c.array().map { group in
            let id = try group.s("id")
            register(id, catalog: "group", at: group.path("id"))
            let items = try group.field("items").array().map { try chromeItem($0) }
            if items.contains(where: { if case .shellHeader = $0 { true } else { false } }),
               (try group.s("placement") != "trailing" || items.count != 1 ||
                c.array().filter { $0.value["placement"]?.string == "trailing" }.count != 1) {
                add(.invalidCombination, group.pointer)
            }
            return try D.ChromeGroup(id: id, placement: group.e("placement"), horizontal: group.e("horizontal"),
                                     vertical: group.e("vertical"), items: items)
        }
    }
    private mutating func chromeItem(_ c: Cursor) throws -> D.ChromeItem {
        let id = try c.s("id")
        register(id, catalog: "item", at: c.path("id"))
        if try c.s("type") == "shell-header" {
            require("shell-header")
            for key in ["quickLinksAction", "profileAction"] where c.value[key]?["type"]?.string != "present" {
                add(.invalidCombination, c.path(key))
            }
            return try .shellHeader(.init(id: id, visibility: c.e("visibility"),
                quickLinksAction: action(c.field("quickLinksAction")), profileAction: action(c.field("profileAction"))))
        }
        let icon = try symbol(c.field("icon"))
        if try c.s("type") == "shell-menu" {
            return try .shellMenu(.init(id: id, label: c.s("label"), icon: icon, visibility: c.e("visibility")))
        }
        var button = try D.ChromeButton(
            id: id, label: c.s("label"), menuLabel: c.s("menuLabel"), icon: icon,
            visibility: c.e("visibility"), priority: c.e("priority"), rail: c.e("rail"),
            badge: c.field("badge").e("type"), action: action(c.field("action"))
        )
        button.badgeValue = try badgeValue(in: c, noneNeedsCapability: false)
        return .button(button)
    }
    private mutating func toolbar(_ c: Cursor) throws -> D.Toolbar {
        require("chrome")
        if try c.s("type") == "inherit" { return .inherit }
        return try .replace(groups: groups(c.field("groups")))
    }
    private mutating func surface(_ c: Cursor) throws -> D.Surface {
        require("page")
        surfaceID = try c.s("id")
        let titleSource = try c.optionalString("titleSourceId")
        let children = try components(c.field("components"), depth: 1, gridChild: false)
        if surfaceKind == .page {
            // `span` is Across the Top: it has to come before the first component that takes a side.
            let inputs = children.map { ServerUIFoldSides.Input(kind: $0.foldKind, said: $0.node.foldSide) }
            for late in ServerUIFoldSides.lateSpans(inputs) { add(.invalidCombination, c.path("components") + "/\(late)/layout/foldSide") }
        }
        func containsSource(_ nodes: [D.Component], id: String) -> Bool {
            nodes.contains {
                if case .bedroom(let value) = $0, value.sourceId == id { return true }
                return containsSource($0.childComponents, id: id)
            }
        }
        if let titleSource {
            require("surface-title-source")
            titleSourceRefs.append((titleSource, c.path("titleSourceId")))
            if !containsSource(children, id: titleSource) { add(.invalidCombination, c.path("titleSourceId")) }
        }
        if surfaceKind == .modal, let fields = c.value["parameters"]?.objectValue, !fields.isEmpty {
            require("route-arguments")
            for (name, raw) in fields.sorted(by: { $0.key < $1.key }) {
                let type = raw["type"]?.string, shape = raw["shape"].flatMap(ServerUIFlowShape.init(json:))
                let own = c.path("parameters") + "/\(name)"
                if (type == "record" || type == "list") ? (shape == nil || (type == "record" ? !shape!.hasObject : shape!.element == nil)) : shape != nil {
                    add(.invalidCombination, own)
                }
                if raw["optional"] == .bool(true), raw["default"] != nil { add(.invalidCombination, own) }
                if let value = raw["default"], let parameter = ServerUIPresentArguments.decode(.object([name: raw]))[name],
                   !ServerUIPresentArguments.fits(value, parameter) { add(.invalidValue, own + "/default") }
                if let value = raw["sample"], let parameter = ServerUIPresentArguments.decode(.object([name: raw]))[name],
                   !ServerUIPresentArguments.fits(value, parameter) { add(.invalidValue, own + "/sample") }
            }
        }
        return try .init(
            id: c.s("id"), title: c.s("title"), icon: symbol(c.field("icon")),
            parameters: surfaceKind == .modal ? ServerUIPresentArguments.decode(c.value["parameters"] ?? .null) : [:],
            layout: body(c.field("layout")), toolbar: toolbar(c.field("toolbar")),
            components: children, titleSourceId: titleSource
        )
    }
    private mutating func sheet(_ c: Cursor) throws -> D.Sheet {
        require("sheet")
        let adaptive = c.value["adaptive"]?.bool ?? false
        if adaptive { require("adaptive-presentation") }
        let fullScreen = c.value["fullScreen"]?.bool ?? false
        if fullScreen { require("full-screen-modal") }
        let groupedReveal = c.value["reveal"] != nil
        if groupedReveal { require("sheet-reveal") }
        let scopesWeatherMode = c.value["weatherModeScope"] != nil
        if scopesWeatherMode { require("weather-mode-scope") }
        let subtitle: D.StringValue?
        if c.value["subtitle"] != nil {
            require("sheet-subtitle")
            subtitle = try stringValue(c.field("subtitle"))
        } else { subtitle = nil }
        let close = try c.field("close")
        let selection = try c.field("height")
        let height: D.SheetHeight
        if try selection.s("type") == "full" {
            height = .full
        } else {
            require("sheet-fit")
            height = try .fitted(follows: selection.e("follows"), firstOpen: selection.e("firstOpen"))
        }
        if fullScreen && (adaptive || height != .full) { add(.invalidCombination, c.path("fullScreen")) }
        if groupedReveal && (adaptive || fullScreen || height != .full) { add(.invalidCombination, c.path("reveal")) }
        return try .init(
            width: c.e("width"), height: height, appearance: c.e("appearance"),
            placement: c.e("placement"), grabber: c.e("grabber"), navigation: c.e("navigation"),
            close: .init(visibility: close.e("visibility"), placement: close.e("placement"),
                         rail: close.e("rail"), guardPolicy: close.field("guard").e("type")), adaptive: adaptive, fullScreen: fullScreen,
            groupedReveal: groupedReveal, scopesWeatherMode: scopesWeatherMode, subtitle: subtitle
        )
    }

    // MARK: - Reads and model dependencies

    private mutating func localField(_ c: Cursor) throws -> D.LocalField {
        let id = try c.s("id")
        register(id, catalog: "local-state", at: c.path("id"))
        let field: D.LocalField
        switch try c.s("type") {
        case "string":
            field = try .init(id: id, initial: .string(c.s("initial")), rule: .string(maxLength: c.i("maxLength")))
        case "boolean":
            field = try .init(id: id, initial: .boolean(c.b("initial")), rule: .boolean)
        case "number":
            let minimum = try c.n("minimum"), maximum = try c.n("maximum"), step = try c.n("step")
            if minimum > maximum { add(.invalidCombination, c.path("maximum")) }
            field = try .init(id: id, initial: .number(c.n("initial")),
                              rule: .number(minimum: minimum, maximum: maximum, step: step))
        case "choice":
            let options = try choiceOptions(c.field("options"))
            if Set(options.map(\.id)).count != options.count { add(.duplicateID, c.path("options")) }
            field = try .init(id: id, initial: .string(c.s("initial")), rule: .choice(options: options))
        default: throw Issue(.unknownVariant, c.path("type"))
        }
        if !field.accepts(field.initial) { add(.invalidValue, c.path("initial")) }
        return field
    }

    private func localValue(_ c: Cursor) throws -> D.LocalValue {
        switch try c.s("type") {
        case "string": return try .string(c.s("value"))
        case "number": return try .number(c.n("value"))
        case "boolean": return try .boolean(c.b("value"))
        default: throw Issue(.unknownVariant, c.path("type"))
        }
    }

    private mutating func source(_ c: Cursor) throws -> D.Source {
        require("bindings")
        let id = try c.s("id")
        register(id, catalog: "source", at: c.path("id"))
        let model = try c.s("kind") == "model" ? c.s("model") : nil
        if let model, ServerUICompositionShape.providerModels.contains(model) {
            require(String(model.dropLast(2)))
            let inputs = try c.field("inputs")
            if model == "media-remote-config@1", ServerUICompositionShape.remoteUsesSpeakerTargets(inputs.value) {
                require("remote-speaker-targets")
            }
            let descriptor: ServerUIDeviceProviderDescriptor
            do {
                descriptor = try .decode(model: model, data: Data(ServerUICompositionJSON.canonical(inputs.value).utf8))
            } catch { throw Issue(.invalidValue, inputs.pointer) }
            issues += ServerUIDeviceProviderValidation.validate(descriptor, at: inputs.pointer)
            return .deviceProvider(id: id, descriptor: descriptor)
        }
        if model == "home-status@1" {
            require("home-status")
            let inputs = try c.field("inputs"), labels = try c.field("labels")
            let projection: D.HomeStatus.Projection = try inputs.e("projection")
            let format: D.HomeStatus.Format = try inputs.e("format")
            let ids = try inputs.field("entityIds").array().map { try homeEntity($0) }
            if Set(ids).count != ids.count { add(.invalidCombination, inputs.path("entityIds")) }
            if projection == .entity || format == .item, ids.count != 1 { add(.invalidCombination, inputs.path("entityIds")) }
            return try .homeStatus(id: id, configuration: .init(
                projection: projection, format: format, entityIds: ids,
                rangeEntityId: optionalHomeEntity(inputs, "rangeEntityId"),
                labels: .init(idle: labels.s("idle"), active: labels.s("active"), countSuffix: labels.s("countSuffix"),
                              loading: labels.s("loading"), unavailable: labels.s("unavailable"),
                              empty: labels.s("empty"), hidden: labels.s("hidden"))
            ))
        }
        if model == "home-weather@1" {
            require("home-weather")
            let inputs = try c.field("inputs")
            return try .homeWeather(id: id, configuration: .init(
                weatherEntityId: homeEntity(inputs.field("weatherEntityId"), domains: ["weather"]),
                sunEntityId: optionalHomeEntity(inputs, "sunEntityId", domains: ["sun"]),
                airQualityEntityId: optionalHomeEntity(inputs, "airQualityEntityId", domains: ["sensor"])
            ))
        }
        if model == "home-light@1" {
            require("home-light")
            let inputs = try c.field("inputs")
            let members = try inputs.value["memberEntityIds"].map { _ in
                try inputs.field("memberEntityIds").array().map { try homeEntity($0, domains: ["light", "switch", "input_boolean"]) }
            } ?? []
            if Set(members).count != members.count { add(.invalidCombination, inputs.path("memberEntityIds")) }
            return try .homeLight(id: id, entityId: homeEntity(inputs.field("entityId"), domains: ["light", "switch", "input_boolean"]),
                                  memberEntityIds: members)
        }
        if model == "climate@1" {
            require("climate-source")
            let inputs = try c.field("inputs")
            let configuration = try JSONDecoder().decode(ServerUIClimateSource.self, from: JSONEncoder().encode(inputs.value))
            issues += ServerUIClimateValidation.source(configuration, at: inputs.pointer)
            return .climate(id: id, configuration: configuration)
        }
        if model == "room-navigation@1" {
            require("room-navigation")
            let ranking: D.RoomRanking = try c.e("ranking")
            let script = try c.value["visitScriptEntityId"].map { _ in
                try literalEntity(c.field("visitScriptEntityId"), domain: "script")
            }
            var ids: Set<String> = []
            let items = try c.field("items").array().map { item -> D.RoomDestination in
                let id = try item.s("id")
                if !ids.insert(id).inserted { add(.duplicateID, item.path("id")) }
                let counter = try item.value["counterEntityId"].map { _ in
                    try literalEntity(item.field("counterEntityId"), domain: "counter")
                }
                if ranking == .visits, counter == nil { add(.invalidCombination, item.path("counterEntityId")) }
                let key = try item.optionalString("visitKey")
                if (script == nil) != (key == nil) { add(.invalidCombination, item.path("visitKey")) }
                let intent = try navigationAction(item.field("action"))
                let fill = try item.field("fill")
                return try .init(id: id, title: item.s("title"), icon: symbol(item.field("icon")),
                                 fill: .solidRGB(red: fill.i("red"), green: fill.i("green"), blue: fill.i("blue")),
                                 counterEntityId: counter, visibility: roomVisibility(item, key: "visibility"),
                                 visitKey: key, action: intent, bodyHint: item.s("bodyHint"))
            }
            return .roomNavigation(id: id, configuration: .init(items: items, ranking: ranking, visitScriptEntityId: script))
        }
        if let model, !ServerUIRoomDeviceDescriptor.domains(model).isEmpty {
            require(String(model.dropLast(2)))
            return try .roomDevice(id: id, descriptor: roomDevice(c.field("inputs"), model: model))
        }
        if model == "bedroom-provider@1" {
            require("bedroom-sources")
            let inputs = try c.field("inputs")
            return try .bedroom(id: id, providerId: inputs.s("providerId"), kind: inputs.e("kind"))
        }
        if model == "media-remote@1" {
            require("media-remote")
            return try .mediaRemote(id: id, providerId: c.field("inputs").s("providerId"))
        }
        if model == "vacuum@1" {
            require("vacuum")
            let inputs = try c.field("inputs")
            if inputs.value["orientation"] != nil { require("surface-orientation") }
            let descriptor: ServerUIVacuumDescriptor
            do {
                descriptor = try JSONDecoder().decode(ServerUIVacuumDescriptor.self,
                    from: Data(ServerUICompositionJSON.canonical(inputs.value).utf8))
            } catch { throw Issue(.invalidValue, inputs.pointer) }
            issues += ServerUIVacuumValidation.validate(descriptor, at: inputs.pointer)
            return .vacuum(id: id, descriptor: descriptor)
        }
        if model == "profile-account@1" {
            require("profile-account")
            return .profileAccount(id: id)
        }
        if model == "settings-provider@1" {
            require("settings-controls")
            let inputs = try c.field("inputs")
            return try .settingsProvider(id: id, configuration: .init(providerId: inputs.s("providerId"),
                                                                      domain: inputs.e("domain")))
        }
        if model == "app-state@1" {
            require("app-state")
            return try .appState(id: id, topic: c.field("inputs").e("topic"))
        }
        if model == "camera-stream@1" {
            require("camera-stream")
            let inputs = try c.field("inputs"), labels = try c.field("labels"), recording = try inputs.field("recording")
            let record: ServerUICameraDescriptor.Recording
            if try recording.s("type") == "disabled" { record = .disabled }
            else {
                record = try .script(stateEntityId: literalEntity(recording.field("stateEntityId"), domain: "input_boolean"),
                                     scriptEntityId: literalEntity(recording.field("scriptEntityId"), domain: "script"))
            }
            let stream = try inputs.s("rtcStreamId")
            if !ServerUICompositionShape.matches(stream, "^[A-Za-z0-9_][A-Za-z0-9_.-]*$") {
                add(.invalidValue, inputs.path("rtcStreamId"))
            }
            return try .camera(id: id, configuration: .init(
                entityId: literalEntity(inputs.field("entityId"), domain: "camera"),
                snapshotEntityId: literalEntity(inputs.field("snapshotEntityId"), domain: "camera"),
                rtcStreamId: stream, aspectRatio: inputs.n("aspectRatio"), recording: record,
                labels: .init(loading: labels.s("loading"), unavailable: labels.s("unavailable"), hidden: labels.s("hidden"),
                              connecting: labels.s("connecting"), live: labels.s("live"), delayed: labels.s("delayed"),
                              snapshot: labels.s("snapshot"), retry: labels.s("retry"), recordFailed: labels.s("recordFailed"),
                              photosTitle: labels.s("photosTitle"), photosMessage: labels.s("photosMessage"),
                              settings: labels.s("settings"), cancel: labels.s("cancel"))
            ))
        }
        if model == "sprinkler-state@1" {
            require("sprinkler-state")
            let input = try c.field("inputs")
            let zones = try input.field("zones").array().map { zone in
                try SprinklersConfig.Zone(historyEntityId: literalEntity(zone.field("historyEntityId"), domain: "sensor"),
                    programEntityId: literalEntity(zone.field("programEntityId"), domain: "switch"),
                    valveEntityId: literalEntity(zone.field("valveEntityId"), domain: "valve"))
            }
            let controller = try SprinklersConfig.Controller(
                id: id, title: input.s("title"),
                batteryEntityId: literalEntity(input.field("batteryEntityId"), domain: "sensor"),
                faultEntityId: literalEntity(input.field("faultEntityId"), domain: "binary_sensor"),
                hubConnectedEntityId: literalEntity(input.field("hubConnectedEntityId"), domain: "binary_sensor"),
                modeEntityId: literalEntity(input.field("modeEntityId"), domain: "select"),
                nextWateringEntityId: literalEntity(input.field("nextWateringEntityId"), domain: "sensor"),
                rainDelayEntityId: literalEntity(input.field("rainDelayEntityId"), domain: "switch"),
                smartWateringEntityId: literalEntity(input.field("smartWateringEntityId"), domain: "switch"),
                stateEntityId: literalEntity(input.field("stateEntityId"), domain: "sensor"), zones: zones)
            return try .sprinklerState(id: id, configuration: .init(controller: controller, lowBatteryPercent: input.n("lowBatteryPercent")))
        }
        if model == "household-away-status@1" {
            require("household-away-status")
            return try .householdAwayStatus(id: id, entityId: literalEntity(c.field("inputs").field("entityId"), domain: "sensor"))
        }
        if model == "inventory-summary@1" {
            require("inventory-summary")
            let inputs = try c.field("inputs"), labels = try c.field("labels")
            if inputs.value["expiringLocation"] != nil, inputs.value["expiringEntityId"] == nil {
                add(.invalidCombination, inputs.path("expiringLocation"))
            }
            return try .inventorySummary(id: id, configuration: .init(
                totalEntityId: literalEntity(inputs.field("totalEntityId"), domain: "sensor"),
                expiringEntityId: inputs.value["expiringEntityId"] == nil ? nil : literalEntity(inputs.field("expiringEntityId"), domain: "sensor"),
                spaceEntityIds: inputs.field("spaceEntityIds").array().map { try literalEntity($0, domain: "sensor") },
                singular: labels.s("singular"), plural: labels.s("plural"), expiringSuffix: labels.s("expiringSuffix"),
                separator: labels.s("separator"), loadingText: labels.s("loadingText"), unavailableText: labels.s("unavailableText"),
                expiringLocation: inputs.value["expiringLocation"]?.string
            ))
        }
        if model == "todo-counts@1" {
            require("todo-counts")
            let inputs = try c.field("inputs"), labels = try c.field("labels")
            var seen: Set<String> = []
            let lists = try inputs.field("lists").array().map { entry -> D.TodoCounts.List in
                let entity = try literalEntity(entry.field("entityId"), domain: "todo")
                if !seen.insert(entity).inserted { add(.invalidCombination, entry.path("entityId") + "/value") }
                return try .init(entityId: entity, overdue: entry.b("overdue"))
            }
            return try .todoCounts(id: id, configuration: .init(
                lists: lists, openSuffix: labels.s("openSuffix"), overdueSuffix: labels.s("overdueSuffix"),
                separator: labels.s("separator"), zeroText: labels.s("zeroText"),
                loadingText: labels.s("loadingText"), unavailableText: labels.s("unavailableText")))
        }
        if model == "inventory-list@1" {
            require("inventory-list")
            return try .inventoryList(id: id, space: c.field("inputs").e("space"))
        }
        if model == "pipeline@1" { return try flowSource(id: id, c) }
        if model == "todo-collection@1" {
            require("todo-collection")
            return try .todoCollection(id: id, configuration: todoCollection(c.field("inputs")))
        }
        let power = model == "power-toggle@1"
        let value = try power ? c.field("inputs").field("entityId") : c.field("entityId")
        let entity = try entityValue(value, power: power)
        if case .read(let read) = entity { dependencies.append((id, read.sourceId, value.path("from") + "/sourceId")) }
        if power { require("power-toggle"); return .powerToggle(id: id, entityId: entity) }
        return .haEntity(id: id, entityId: entity)
    }
    /// The inputs of a `todo-collection@1` source: lists in order, each unique and a `todo` entity, an Add action over one of
    /// them, and a list rule that may name only user ids (a list is read where only the user id is known).
    private mutating func todoCollection(_ c: Cursor) throws -> D.TodoCollection {
        var seen: Set<String> = []
        let lists = try c.field("lists").array().map { entry -> D.TodoCollection.List in
            let entity = try literalEntity(entry.field("entityId"), domain: "todo")
            if !seen.insert(entity).inserted { add(.invalidCombination, entry.path("entityId") + "/value") }
            var script: String?
            if entry.value["completionScript"] != nil { script = try literalEntity(entry.field("completionScript"), domain: "script") }
            let rule = try visibility(entry)
            if let rule {
                if case .viewer(nil, let ids?) = rule.predicate, !ids.isEmpty {} else { add(.invalidCombination, entry.path("visibleWhen")) }
                // A restricted list stays hidden until the user is known, as it always did.
                if rule.whenUnknown != .hide { add(.invalidCombination, entry.path("whenUnknown")) }
            }
            return try .init(title: entry.s("title"), entityId: entity, completionScript: script,
                             hideCompleted: entry.b("hideCompleted"), hideWhenNoOpenItems: entry.b("hideWhenNoOpenItems"), visibility: rule)
        }
        let action = try c.field("addAction")
        let kind: String = try action.s("type")
        let addAction: D.TodoCollection.AddAction
        switch kind {
        case "task": addAction = .task(defaultAssignee: try action.s("defaultAssignee"))
        case "grocery", "admin":
            let entity = try literalEntity(action.field("entityId"), domain: "todo")
            if !seen.contains(entity) { add(.invalidReference, action.path("entityId") + "/value") }
            addAction = kind == "grocery" ? .grocery(entityId: entity) : .admin(entityId: entity)
        default: throw Issue(.unknownVariant, action.path("type"))
        }
        var personalization: D.TodoCollection.Personalization?
        if c.value["personalization"] != nil {
            let p = try c.field("personalization")
            personalization = try .init(residentId: p.s("residentId"), ownTitle: p.s("ownTitle"), otherTitle: p.s("otherTitle"),
                                        ownEmptyDescription: p.value["ownEmptyDescription"] == nil ? nil : p.s("ownEmptyDescription"))
        }
        return try .init(title: c.s("title"), lists: lists, addAction: addAction, hideListHeaders: c.b("hideListHeaders"),
                         hiddenByVacation: c.b("hiddenByVacation"), emptyTitle: c.field("empty").s("title"),
                         emptyDescription: c.field("empty").s("description"), personalization: personalization)
    }
    private mutating func literalEntity(_ c: Cursor, domain: String) throws -> String {
        let value = try c.s("value")
        if !ServerUICompositionShape.matches(value, "^[a-z][a-z0-9_]*\\.[a-z0-9_]+$") {
            add(.invalidValue, c.path("value"))
        } else if !value.hasPrefix(domain + ".") {
            add(.invalidCombination, c.path("value"))
        }
        return value
    }
    private mutating func homeEntity(_ c: Cursor, domains: [String] = []) throws -> String {
        let value = try c.s("value")
        if !ServerUICompositionShape.matches(value, "^[a-z][a-z0-9_]*\\.[a-z0-9_]+$") {
            add(.invalidValue, c.path("value"))
        } else if !domains.isEmpty, !domains.contains(String(value.prefix(while: { $0 != "." }))) {
            add(.invalidCombination, c.path("value"))
        }
        return value
    }
    private mutating func optionalHomeEntity(_ c: Cursor, _ key: String, domains: [String] = []) throws -> String? {
        guard c.value[key] != nil else { return nil }
        return try homeEntity(c.field(key), domains: domains)
    }

    private mutating func roomDevice(_ c: Cursor, model: String) throws -> ServerUIRoomDeviceDescriptor {
        for (field, domain) in ServerUIRoomDeviceDescriptor.domains(model).sorted(by: { $0.key < $1.key }) {
            let value = try c.s(field)
            if !ServerUICompositionShape.matches(value, "^[a-z][a-z0-9_]*\\.[a-z0-9_]+$") {
                add(.invalidValue, c.path(field))
            } else if !value.hasPrefix(domain + ".") { add(.invalidCombination, c.path(field)) }
        }
        for field in ["scriptService", "applyProfileScriptService", "setLevelScriptService", "scheduleId"] where c.value[field] != nil {
            if !ServerUICompositionShape.matches(try c.s(field), "^[a-z0-9_]+$") { add(.invalidValue, c.path(field)) }
        }
        if model == "grill@1" {
            var targets: Set<String> = []
            for detail in try c.field("details").array() {
                let id = try detail.s("entityId")
                if !ServerUICompositionShape.matches(id, "^(sensor|switch)\\.[a-z0-9_]+$") {
                    add(.invalidCombination, detail.path("entityId"))
                }
                if !targets.insert(id).inserted { add(.invalidCombination, detail.path("entityId")) }
            }
        }
        let data = try JSONEncoder().encode(c.value)
        let decoder = JSONDecoder()
        switch model {
        case "bathroom-fan@1": return try .fan(decoder.decode(BathroomFanConfig.self, from: data))
        default: return try .grill(decoder.decode(GrillConfig.self, from: data))
        }
    }

    private mutating func deviceControl(_ c: Cursor, node: D.Node) throws -> ServerUIRoomDeviceControl {
        let props = try c.field("props")
        let kind: ServerUIRoomDeviceControl.Kind = try props.e("control")
        require(String(kind.model.dropLast(2))); require("bindings")
        let options: [ServerUIRoomDeviceControl.Option] = try props.field("options").array().map {
            try .init(value: $0.s("value"), label: $0.s("label"), actionLabel: $0.optionalString("actionLabel"))
        }
        validateDeviceOptions(options, kind: kind, at: props.path("options"))
        for (field, present) in [("detailEntityId", kind == .grillDetail), ("initialMinutes", kind == .fanTimer),
                                  ("modalId", kind == .fanRoom), ("fanRail", kind == .fanRoom)] {
            if (props.value[field] != nil) != present { add(.invalidCombination, props.path(field)) }
        }
        let initial = try props.value["initialMinutes"] == nil ? nil : props.i("initialMinutes")
        if let initial, !options.contains(where: { $0.value == String(initial) }) { add(.invalidCombination, props.path("initialMinutes")) }
        let labels = try props.field("labels")
        let rail: ServerUIRoomDeviceControl.FanRail?
        if props.value["fanRail"] != nil {
            let r = try props.field("fanRail")
            let order = try r.field("order").array().map { try $0.string() }
            if Set(order) != Set(["lock", "power"]) { add(.invalidCombination, r.path("order")) }
            rail = try .init(order: order, powerIcon: symbol(r.field("powerIcon")), lockedIcon: symbol(r.field("lockedIcon")),
                             unlockedIcon: symbol(r.field("unlockedIcon")), powerOn: r.s("powerOn"), powerOff: r.s("powerOff"),
                             lock: r.s("lock"), unlock: r.s("unlock"), locked: r.s("locked"))
        } else { rail = nil }
        let control = try ServerUIRoomDeviceControl(
            node: node, sourceId: c.field("binding").s("sourceId"), icon: symbol(c.field("icon")),
            control: kind, family: props.e("family"), options: options,
            labels: .init(loading: labels.s("loading"), unavailable: labels.s("unavailable"), failed: labels.s("failed"),
                          on: labels.s("on"), off: labels.s("off"), action: labels.s("action"),
                          cancel: labels.s("cancel"), footnote: labels.s("footnote")),
            detailEntityId: props.optionalString("detailEntityId"),
            initialMinutes: initial,
            modalId: props.optionalString("modalId"), fanRail: rail
        )
        if let id = control.modalId { modalRefs.append((id, props.path("modalId"))); require("actions.navigation") }
        deviceRefs.append((control, c.pointer))
        return control
    }

    private mutating func validateDeviceOptions(
        _ options: [ServerUIRoomDeviceControl.Option], kind: ServerUIRoomDeviceControl.Kind, at pointer: String
    ) {
        let allowed = kind == .fanTimer ? ["5", "10", "15", "20", "30", "60"] : []
        if kind.hasOptions == options.isEmpty { add(.invalidCombination, pointer) }
        var seen: Set<String> = []
        for (index, option) in options.enumerated() {
            if !allowed.contains(option.value) || !seen.insert(option.value).inserted {
                add(.invalidCombination, pointer + "/\(index)/value")
            }
            if (kind == .fanTimer) != (option.actionLabel != nil) {
                add(.invalidCombination, pointer + "/\(index)/actionLabel")
            }
        }
    }

    private mutating func projectedClimate(_ c: Cursor, node: D.Node, props: Cursor, kind: ServerUIClimateControl.Kind) throws -> D.Component {
        require("bindings"); require("climate-source")
        let binding = try c.field("binding")
        let icon = try symbol(c.field("icon"))
        let hub: ServerUIClimateControl.Hub?, notice: ServerUIClimateControl.Notice?
        switch kind {
        case .toggle:
            require("bound-control"); require("bound-climate-toggle")
            hub = nil; notice = nil
        case .hub:
            require("bound-control"); require("bound-climate-menus")
            hub = try JSONDecoder().decode(ServerUIClimateControl.Hub.self, from: JSONEncoder().encode(props.field("menus").value))
            notice = nil
        case .notice:
            require("inline-alert-climate-away")
            hub = nil
            notice = try JSONDecoder().decode(ServerUIClimateControl.Notice.self, from: JSONEncoder().encode(props.field("notice").value))
        default: throw Issue(.unknownVariant, binding.path("projection"))
        }
        let control = try ServerUIClimateControl(node: node, props: .init(
            kind: kind, sourceId: binding.s("sourceId"), icon: icon.name, hint: props.s("hint"),
            loadingText: props.s("loadingText"), unavailableText: props.s("unavailableText"),
            errorText: props.s("errorText"), dial: nil, choices: nil, status: nil, hub: hub,
            notice: notice, paletteIndex: nil, presentation: nil
        ))
        climateRefs.append((control, props.pointer, binding.path("sourceId"), hub == nil ? nil : props.path("menus")))
        return .climate(control)
    }

    private mutating func entityValue(_ c: Cursor, power: Bool) throws -> D.EntityValue {
        if try c.s("type") == "read" { return try .read(read(c, expected: .entityID)) }
        if try c.s("type") == "present-arg" {
            if power { add(.invalidCombination, c.path("type")) }
            require("route-arguments")
            let name = try c.s("name")
            let path = c.value["path"]?.array?.compactMap(\.string) ?? []
            return .presentArg(name, path)
        }
        let value = try c.s("value")
        if !ServerUICompositionShape.matches(value, "^[a-z][a-z0-9_]*\\.[a-z0-9_]+$") {
            add(.invalidValue, c.path("value"))
        } else if power, !D.Source.powerEntityDomains.contains(String(value.prefix(while: { $0 != "." }))) {
            add(.invalidCombination, c.path("value"))
        }
        return .literal(value)
    }
    mutating func stringValue(_ c: Cursor) throws -> D.StringValue {
        switch try c.s("type") {
        case "literal": return try .literal(c.s("value"))
        case "expr":
            var rules = ServerUIRuleDecoder(scope: repeatScope)
            let value = rules.expression(c.value, at: c.pointer)
            try absorb(rules)
            guard let value else { throw Issue(.invalidValue, c.pointer) }
            return value
        default:
            let fallback = try c.optionalString("fallback")
            if fallback != nil { require("rules") }
            if c.value["whenUnavailable"] != nil { require("text-keep") }
            return try .read(read(c, expected: .string), fallback: fallback, whenUnavailable: ServerUIUnavailablePolicy(c.value["whenUnavailable"]?.string))
        }
    }

    /// Folds a rule decoder's diagnostics, source references and capability needs into this compile.
    mutating func absorb(_ rules: ServerUIRuleDecoder) throws {
        issues += rules.issues
        for need in rules.needs { require(need) }
        try absorb(rules.parserFacts)
    }

    /// A node's `enabledWhen` (`sh.enabled-when@1`).
    mutating func enabled(_ c: Cursor) throws -> ServerUIEnabledRule? {
        guard c.value["enabledWhen"] != nil else { return nil }
        require("enabled-when")
        let rule = try c.field("enabledWhen")
        return try ServerUIEnabledRule(condition: predicate(rule.field("condition")), whenUnknown: rule.e("whenUnknown"))
    }

    /// The `when` of a power action's authored question (`sh.confirm-when@1`).
    private mutating func confirmWhen(_ c: Cursor) throws -> ServerUIPredicate? {
        guard c.value["when"] != nil else { return nil }
        require("confirm-when")
        return try predicate(c.field("when"))
    }

    /// An action chosen by rule (`sh.action-rules@1`): one level, each case a plain action checked like any other, else an action or none.
    private mutating func conditionalAction(_ c: Cursor, bedSideDisc: Bool = false) throws -> D.Action {
        require("action-rules")
        let cases = try c.field("cases").array().map { item in
            try ServerUIActionRule.Case(when: predicate(item.field("when")), then: action(item.field("then"), bedSideDisc: bedSideDisc))
        }
        let otherwise = try c.field("otherwise")
        return try .conditional(ServerUIActionRule(cases: cases,
            otherwise: otherwise.s("type") == "none" ? nil : action(otherwise, bedSideDisc: bedSideDisc)))
    }

    /// Checks each plain action a slot can run against `allowed`, blaming the `type` of the case that fails.
    mutating func check(_ intent: D.Action, at pointer: String, allowed: (D.Action) -> Bool) {
        if case .conditional(let rule) = intent {
            for (index, item) in rule.cases.enumerated() where !allowed(item.then) {
                add(.invalidCombination, pointer + "/cases/\(index)/then/type")
            }
            if let other = rule.otherwise, !allowed(other) { add(.invalidCombination, pointer + "/otherwise/type") }
        } else if !allowed(intent) {
            add(.invalidCombination, pointer + "/type")
        }
    }
    private mutating func read(_ c: Cursor, expected: D.ScalarKind) throws -> D.Read {
        require("bindings")
        let from = try c.field("from")
        let path = try from.field("path").array().map { try $0.string() }
        for (index, segment) in path.enumerated() {
            // Prototype segments, interpreters and numeric array indexing are disallowed in each segment.
            if segment.utf8.count > 500 || ["__proto__", "prototype", "constructor"].contains(segment) ||
                !ServerUICompositionShape.matches(segment, "^[A-Za-z0-9_-]+$") ||
                segment.allSatisfy(\.isNumber) {
                add(.invalidReference, from.path("path") + "/\(index)")
            }
        }
        let kind: D.ScalarKind = try c.e("as")
        if kind != expected { add(.bindingType, c.path("as")) }
        let result = try D.Read(sourceId: from.s("sourceId"), path: path, kind: kind)
        reads.append((result, c.pointer))
        return result
    }
    private mutating func statusFace(_ node: D.Node, binding: Cursor, props: Cursor, actionOwner: Cursor, overview: Bool) throws -> D.StatusChip {
        require("home-status"); require("bindings")
        let source = try binding.s("sourceId")
        homeRefs.append((source, "home-status@1", binding.path("sourceId")))
        var states: Set<String> = []
        let appearances = try props.field("states").array().map { state -> D.StatusState in
            let key = try state.s("state")
            if !states.insert(key).inserted { add(.invalidCombination, state.path("state")) }
            let appearance = try statusAppearance(state.field("appearance"))
            if overview, appearance.glyph != nil { require("overview-glyph-tint") }
            return try .init(state: key, appearance: appearance, text: state.optionalString("text"))
        }
        let fallback = try statusAppearance(props.field("fallback"))
        if overview, fallback.glyph != nil { require("overview-glyph-tint") }
        return try .init(node: node, sourceId: source, states: appearances, fallback: fallback,
                         announcement: props.e("announcement"), action: optionalHomeAction(actionOwner))
    }

    private mutating func overviewTile(_ node: D.Node, binding: Cursor, props: Cursor, actionOwner: Cursor,
                                       wordsOwner: Cursor) throws -> D.RoomOverviewTile {
        let chip = try statusFace(node, binding: binding, props: props, actionOwner: actionOwner, overview: true)
        let power = try props.optionalString("powerSourceId")
        if let power {
            require("home-light"); require("room-light-power")
            homeRefs.append((power, "home-light@1", props.path("powerSourceId")))
            homePowerRefs.append((chip.sourceId, power, props.path("powerSourceId")))
            if chip.action == nil { add(.invalidCombination, props.path("powerSourceId")) }
        }
        let words = try stateWords(wordsOwner, allowed: nil)
        if let words { tileContract.overviewWords.append((chip.sourceId, words, wordsOwner.path("words"))) }
        return try .init(chip: chip, powerSourceId: power, words: words)
    }

    private mutating func homeComponent(_ c: Cursor, node: D.Node, props: Cursor, depth: Int) throws -> D.Component? {
        switch try c.s("type") {
        case "status-chip":
            require("status-chip")
            return try .statusChip(statusFace(node, binding: props, props: props, actionOwner: c, overview: false))
        case "room-overview-tile":
            require("room-overview-tile")
            return try .roomOverviewTile(overviewTile(node, binding: props, props: props, actionOwner: c, wordsOwner: props))
        case "status-rail":
            require("status-rail")
            let children = try components(c.field("children"), depth: depth + 1, gridChild: false)
            for (index, child) in children.enumerated() {
                switch child {
                case .statusChip, .roomChip: break
                default: add(.invalidCombination, c.path("children") + "/\(index)/type")
                }
            }
            forbidRules(in: children, at: c.path("children"))
            return .statusRail(.init(node: node, children: children))
        case "weather-panel":
            require("weather-panel"); require("home-weather"); require("bindings")
            let source = try props.s("sourceId")
            homeRefs.append((source, "home-weather@1", props.path("sourceId")))
            let modes: [D.WeatherPanel.Mode] = try props.field("modes").array().map { try $0.enumeration() }
            let initial: D.WeatherPanel.Mode = try props.e("initialMode")
            if Set(modes).count != modes.count { add(.invalidCombination, props.path("modes")) }
            if !modes.contains(initial) { add(.invalidCombination, props.path("initialMode")) }
            let highlights: [D.WeatherPanel.Highlight] = try props.field("highlights").array().map { try $0.enumeration() }
            if Set(highlights).count != highlights.count { add(.invalidCombination, props.path("highlights")) }
            let labels = try props.field("labels")
            let panel: D.WeatherPanel.Panel = try props.e("panel")
            let intent = try optionalHomeAction(c)
            if intent != nil, panel != .summary { add(.invalidCombination, c.path("action")) }
            return try .weatherPanel(.init(
                node: node, sourceId: source, panel: panel, modes: modes, initialMode: initial, highlights: highlights,
                compactHours: props.i("compactHours"), regularHours: props.i("regularHours"),
                labels: .init(loading: labels.s("loading"), empty: labels.s("empty"), stale: labels.s("stale"),
                              error: labels.s("error"), open: labels.s("open")), action: intent
            ))
        default: return nil
        }
    }
    mutating func action(_ c: Cursor, bedSideDisc: Bool = false) throws -> D.Action {
        switch try c.s("type") {
        case "set-local":
            require("local-state")
            let id = try c.s("stateId"), value = try localValue(c.field("value"))
            localActions.append((id, value, c.pointer))
            return .setLocal(stateId: id, value: value)
        case "domain":
            require("power-toggle"); require("bindings")
            let sourceId = try c.s("sourceId")
            let actionIcon: D.Symbol?
            if c.value["icon"] != nil {
                require("room-power-icon")
                actionIcon = try symbol(c.field("icon"))
            } else {
                actionIcon = nil
            }
            powerRefs.append((sourceId, c.path("sourceId"), .invalidCombination, bedSideDisc))
            return try .domain(.init(sourceId: sourceId, intent: c.e("intent"), feedback: c.e("feedback"),
                                      confirmation: confirmation(c.field("confirmation")),
                                      icon: actionIcon,
                                      confirmWhen: confirmWhen(c.field("confirmation"))))
        case "conditional": return try conditionalAction(c, bedSideDisc: bedSideDisc)
        case "call-service": return try .callService(callService(c))
        case "sequence":
            require("action-sequence")
            let sequence = try ServerUIActionSequence(c.value, at: c.pointer, compiler: &self)
            return .sequence(sequence)
        case "http-request":
            require("http-request")
            var parser = ServerUIExpressionParser(scope: repeatScope)
            guard let reference = ServerUIHttpComposition.reference(c.value, at: c.pointer, parser: &parser) else { throw Issue(.invalidValue, c.pointer) }
            let body = c.value["body"].map { parser.operand($0, at: c.path("body")) } ?? nil
            try absorb(parser)
            let confirmation = c.value["confirmation"] == nil ? nil : try confirmation(c.field("confirmation"))
            return .httpRequest(.init(reference: reference, body: body, confirmation: confirmation,
                                      feedback: c.value["feedback"]?.string, refresh: c.value["refresh"]?.array?.compactMap(\.string) ?? []))
        case "push": require("actions.navigation"); return try .push(push(c))
        case "select-tab":
            require("actions.navigation")
            let id = try c.s("tabId")
            tabRefs.append((id, c.path("tabId")))
            return .selectTab(tabId: id)
        case "present":
            require("actions.navigation")
            if c.value["ifPresented"] == .string("replace") { require("modal-handoff") }
            let id = try c.s("modalId")
            modalRefs.append((id, c.path("modalId")))
            var arguments: [String: ServerUIOperand] = [:]
            if case .object(let fields)? = c.value["arguments"] {
                if !fields.isEmpty { require("route-arguments") }
                for (name, value) in fields.sorted(by: { $0.key < $1.key }) {
                    arguments[name] = try operand(Cursor(value, c.path("arguments") + "/\(name)"))
                }
            }
            presentRefs.append((id, c.path("arguments"), arguments, repeatScope, surfaceKind, surfaceID))
            return try .present(modalId: id, arguments: arguments, ifPresented: c.e("ifPresented"))
        case "back": require("actions.navigation"); return .back
        case "dismiss": require("actions.navigation"); return try .dismiss(scope: c.e("scope"))
        case "dismiss-then-push":
            require("actions.navigation")
            return try .dismissThenPush(push(c.field("destination"), leavesSheet: true))
        default: throw Issue(.unknownVariant, c.path("type"))
        }
    }
    // MARK: - Expressions

    /// Folds a parser's diagnostics, source references and capability needs into this compile.
    private mutating func absorb(_ parser: ServerUIExpressionParser) throws {
        expressionRefs += parser.references
        optimisticRefs += parser.optimisticReferences
        if parser.usedOperands { require("operands") }
        for need in parser.needs { require(need) }
        if !parser.references.isEmpty || !parser.optimisticReferences.isEmpty { require("bindings") }
        if let first = parser.issues.first {
            issues += parser.issues
            throw first
        }
    }

    mutating func predicate(_ c: Cursor) throws -> ServerUIPredicate {
        var parser = ServerUIExpressionParser(scope: repeatScope)
        let value = parser.predicate(c.value, at: c.pointer)
        try absorb(parser)
        guard let value else { throw Issue(.invalidValue, c.pointer) }
        return value
    }

    mutating func operand(_ c: Cursor) throws -> ServerUIOperand {
        var parser = ServerUIExpressionParser(scope: repeatScope)
        let value = parser.operand(c.value, at: c.pointer)
        try absorb(parser)
        guard let value else { throw Issue(.invalidValue, c.pointer) }
        return value
    }

    mutating func actionOperand(_ json: JSONValue, at pointer: String, capability: String = "call-service") throws -> ServerUIOperand {
        require(capability)
        var parser = ServerUIExpressionParser(allowControl: controlContext, formFlow: true, formFlowStructureOnly: true, scope: repeatScope, action: true)
        let value = parser.operand(json, at: pointer)
        try absorb(parser)
        guard let value else { throw Issue(.invalidValue, pointer) }
        return value
    }

    mutating func actionPredicate(_ json: JSONValue, at pointer: String, capability: String = "call-service") throws -> ServerUIPredicate {
        require(capability)
        var parser = ServerUIExpressionParser(allowControl: controlContext, formFlow: true, formFlowStructureOnly: true, scope: repeatScope, action: true)
        let value = parser.predicate(json, at: pointer)
        try absorb(parser)
        guard let value else { throw Issue(.invalidValue, pointer) }
        return value
    }

    mutating func actionOptimisticTarget(_ id: String, kind: String, key: String?, at pointer: String) {
        actionOptimisticTargets.append((id, kind, key, pointer))
        if kind == "ha-entity" { optimisticRefs.append((id, pointer + "/sourceId")) }
    }

    mutating func actionLocal(_ id: String, _ raw: JSONValue, at pointer: String) {
        actionLocalRefs.append((id, raw, pointer))
    }

    mutating func callService(_ c: Cursor) throws -> ServerUICallService {
        require("call-service")
        var parser = ServerUIExpressionParser(allowControl: controlContext, controlStoppers: controlStoppers, scope: repeatScope)
        let value = parser.callService(c.value, at: c.pointer)
        try absorb(parser)
        guard let value else { throw Issue(.invalidValue, c.pointer) }
        for (index, entry) in (c.value["optimistic"]?.array ?? []).enumerated() where entry["target"] != nil {
            let at = c.pointer + "/optimistic/\(index)"
            try ServerUIActionSequence.validateOptimistic(entry, at: at, compiler: &self)
        }
        return value
    }

    /// Whether a rule uses only the `viewer` predicate and the combinators (`all`, `any`, `not`).
    private static func asksOnlyAboutViewer(_ rule: JSONValue) -> Bool {
        guard case .object(let object) = rule, case .string(let type)? = object["type"] else { return false }
        switch type {
        case "viewer": return true
        case "not": return object["of"].map(asksOnlyAboutViewer) ?? false
        case "all", "any":
            guard case .array(let items)? = object["of"] else { return false }
            return items.allSatisfy(asksOnlyAboutViewer)
        default: return false
        }
    }

    /// A node's or tab's `visibleWhen` with its `whenUnknown` policy.
    mutating func visibility(_ c: Cursor) throws -> ServerUIVisibility? {
        guard c.value["visibleWhen"] != nil else {
            if c.value["whenUnknown"] != nil { add(.invalidCombination, c.path("whenUnknown")) }
            return nil
        }
        require("visible-when")
        let policy: ServerUIVisibility.WhenUnknown = try c.value["whenUnknown"] == nil ? .keep : c.e("whenUnknown")
        return try ServerUIVisibility(predicate: predicate(c.field("visibleWhen")), whenUnknown: policy)
    }

    private mutating func boundControl(_ c: Cursor, node: D.Node, props: Cursor) throws -> D.BoundControl {
        require("bound-control")
        let kind: D.BoundControl.Kind = try props.e("kind")
        let surface: D.BoundControl.Surface = try props.value["surface"] == nil ? .row : props.e("surface")
        if props.value["surface"] != nil, kind != .toggle { add(.invalidCombination, props.path("surface")) }
        // The fields each kind uses, and only those.
        let allowed: [D.BoundControl.Kind: Set<String>] = [
            .toggle: ["isOn"], .stepper: ["value", "range", "format"], .slider: ["value", "range", "format", "commit"],
            .choice: ["options"], .button: [], .colorPicker: [], .textSubmit: ["value"], .timePicker: ["value"], .datePicker: ["value"]
        ]
        for key in ["isOn", "value", "range", "format", "options"] where props.value[key] != nil && allowed[kind]?.contains(key) != true {
            add(.invalidCombination, props.path(key))
        }
        if props.value["commit"] != nil && ![D.BoundControl.Kind.slider, .colorPicker, .timePicker, .datePicker].contains(kind) { add(.invalidCombination, props.path("commit")) }
        for (key, kinds) in [("holdRepeat", [D.BoundControl.Kind.button]), ("ticks", [.slider]), ("input", [.textSubmit]), ("limits", [.timePicker, .datePicker]), ("color", [.colorPicker])] {
            if props.value[key] != nil, !kinds.contains(kind) { add(.invalidCombination, props.path(key)) }
        }
        if kind == .colorPicker, props.value["color"] == nil { add(.missingRequired, props.path("color")) }
        if kind == .textSubmit, props.value["input"] == nil { add(.missingRequired, props.path("input")) }
        if [.colorPicker, .textSubmit, .timePicker, .datePicker].contains(kind) || props.value["holdRepeat"] != nil || props.value["ticks"] != nil { require("bound-input") }
        let actionKeys: [D.BoundControl.Kind: Set<String>] = [
            .toggle: ["onAction", "offAction"], .stepper: ["action"], .slider: ["action"], .choice: [], .button: ["action"],
            .colorPicker: [], .textSubmit: ["action"], .timePicker: ["action"], .datePicker: ["action"]
        ]
        for key in ["onAction", "offAction", "action", "onDragChange", "onRelease"] where c.value[key] != nil &&
            !(actionKeys[kind]?.contains(key) == true || (kind == .slider && ["onDragChange", "onRelease"].contains(key))) {
            add(.invalidCombination, c.path(key))
        }
        for key in actionKeys[kind] ?? [] where c.value[key] == nil { add(.missingRequired, c.path(key)) }
        for key in (kind == .stepper ? ["value", "range"] : [.slider, .timePicker, .datePicker].contains(kind) ? ["value"] : kind == .textSubmit ? [] : allowed[kind] ?? []) where props.value[key] == nil { add(.missingRequired, props.path(key)) }
        // A slider is the canonical percent row, and a stepper's two ends and its step are whole numbers it can land on.
        controlContext = kind != .button
        defer { controlContext = false }
        func call(_ key: String, in compiler: inout Self) throws -> ServerUICallService? {
            guard c.value[key] != nil else { return nil }
            return try compiler.callService(c.field(key))
        }
        let onAction = try call("onAction", in: &self), offAction = try call("offAction", in: &self)
        let action = try call("action", in: &self)
        let policy = try continuousPolicy(props)
        if kind == .slider, props.value["range"] != nil || props.value["format"] != nil { require("continuous-commit") }
        let rawRange = props.value["range"]
        let sliderRange: (Double, Double, Double)? = kind == .slider ? (rawRange?["min"]?.finiteNumber ?? 0, rawRange?["max"]?.finiteNumber ?? 100, rawRange?["step"]?.finiteNumber ?? 5) : nil
        let drag = try continuousSlot(c, key: "onDragChange", policy: policy, range: sliderRange)
        let release = try continuousSlot(c, key: "onRelease", policy: policy, range: sliderRange)
        if kind == .slider, policy != .release, let action, case .additional = action.confirmation {
            add(.invalidCombination, c.path("action") + "/confirmation")
        }
        let isOn = try props.value["isOn"] == nil ? nil : predicate(props.field("isOn"))
        let value = try props.value["value"] == nil ? nil : operand(props.field("value"))
        var range: D.BoundControl.Range?
        if props.value["range"] != nil {
            let r = try props.field("range")
            let parsed = try D.BoundControl.Range(minimum: r.n("min"), maximum: r.n("max"), step: r.n("step"))
            if [parsed.minimum, parsed.maximum, parsed.step].contains(where: { $0.rounded() != $0 }) { require("bound-input") }
            if !ServerUINumberGrid.valid(min: parsed.minimum, max: parsed.maximum, step: parsed.step) {
                add(.invalidValue, props.path("range"))
            }
            range = parsed
        }
        if kind == .slider {
            let span = range ?? .init(minimum: 0, maximum: 100, step: 5)
            checkContinuousPolicy(policy, at: props.path("commit"), range: (Double(span.minimum), Double(span.maximum), Double(span.step)), dial: false)
        }
        let format = try props.optionalString("format")
        if let format, !format.contains("{value}") { add(.invalidValue, props.path("format")) }
        var options: [D.BoundControl.Option] = []
        if props.value["options"] != nil {
            let items = try props.field("options").array()
            if items.count < 2 { add(.limitExceeded, props.path("options")) }
            options = try items.map { item in
                require("selected-when")
                let id = try item.s("id")
                return try D.BoundControl.Option(id: id, label: item.s("label"), selectedWhen: predicate(item.field("selectedWhen")),
                                                 action: callService(item.field("action")))
            }
            if Set(options.map(\.id)).count != options.count { add(.duplicateID, props.path("options")) }
        }
        let optionsFrom = try optionsFrom(props, kind: kind)
        let rowParts = try rowParts(c, props: props, kind: kind, surface: surface)
        var control = try D.BoundControl(
            node: node, icon: c.value["icon"] == nil ? nil : symbol(c.field("icon")), kind: kind, surface: surface,
            isOn: isOn, value: value, range: range, valueFormat: format, options: options,
            onAction: onAction, offAction: offAction, action: action, unavailableText: props.s("unavailableText"))
        control.optionsFrom = optionsFrom
        control.row = rowParts
        control.commit = policy
        control.follow = try followPolicy(props)
        control.onDragChange = drag
        control.onRelease = release
        if let ticks = props.value["ticks"] {
            let raw = try props.field("ticks"), interval = try raw.n("interval")
            let grid = range ?? .init(minimum: 0, maximum: 100, step: 5)
            let count = (grid.maximum - grid.minimum) / interval
            if interval < grid.step || abs(interval / grid.step - (interval / grid.step).rounded()) > 0.000_001 || count > 40 || abs(count - count.rounded()) > 0.000_001 { add(.invalidValue, raw.path("interval")) }
            var labels: [Double: String] = [:]
            if raw.value["labels"] != nil {
                for item in try raw.field("labels").array() {
                    let value = try item.n("value"), label = try item.s("label")
                    if labels[value] != nil { add(.duplicateID, item.path("value")) }
                    if value < grid.minimum || value > grid.maximum || abs((value - grid.minimum) / grid.step - ((value - grid.minimum) / grid.step).rounded()) > 0.000_001 { add(.invalidValue, item.path("value")) }
                    labels[value] = label
                }
            }
            control.ticks = .init(interval: interval, labels: labels)
        }
        if let hold = props.value["holdRepeat"] {
            let raw = try props.field("holdRepeat")
            control.holdRepeat = try .init(initialDelayMs: raw.i("initialDelayMs"), repeatIntervalMs: raw.i("repeatIntervalMs"))
            if let action, case .additional = action.confirmation { add(.invalidCombination, props.path("holdRepeat")) }
            if let action, ["lock", "alarm_control_panel", "cover", "valve", "homeassistant"].contains(action.domain) { add(.invalidCombination, props.path("holdRepeat")) }
            _ = hold
        }
        if props.value["input"] != nil {
            let raw = try props.field("input")
            control.input = try .init(placeholder: raw.optionalString("placeholder"), submitLabel: raw.s("submitLabel"), maxLength: raw.i("maxLength"),
                trim: raw.value["trim"] != .bool(false), clearOnSubmit: raw.value["clearOnSubmit"] != .bool(false), autocorrect: raw.value["autocorrect"] == .bool(true))
        }
        if props.value["limits"] != nil {
            let raw = try props.field("limits")
            control.limits = try .init(min: raw.value["min"].map { _ in try operand(raw.field("min")) }, max: raw.value["max"].map { _ in try operand(raw.field("max")) })
            if case .literal(.string(let min)) = control.limits?.min, case .literal(.string(let max)) = control.limits?.max, min > max { add(.invalidValue, raw.pointer) }
        }
        if props.value["color"] != nil {
            let raw = try props.field("color")
            var channels: [D.BoundControl.Color.Channel] = []
            var modes = Set<String>()
            for item in try raw.field("channels").array() {
                let mode = try item.s("mode"), value = try item.field("value")
                if !modes.insert(mode).inserted || mode == "hs" && modes.contains("rgb") || mode == "rgb" && modes.contains("hs") { add(.duplicateID, item.path("mode")) }
                let read: ServerUIFormFlow.InitialValue
                if value.value["type"] == .string("source") { read = .structured(structuredRead(value)!) }
                else { read = try .operand(operand(value)) }
                let range = try item.value["range"].map { _ -> D.BoundControl.Range in
                    let r = try item.field("range"); return try .init(minimum: r.n("min"), maximum: r.n("max"), step: r.n("step"))
                }
                if mode == "kelvin" {
                    if range == nil { add(.missingRequired, item.path("range")) }
                    if let range, range.minimum >= range.maximum || Int(range.maximum - range.minimum) % Int(range.step) != 0 { add(.invalidValue, item.path("range")) }
                } else if range != nil { add(.invalidCombination, item.path("range")) }
                let action = try callService(item.field("action"))
                if !action.usesControl { add(.invalidCombination, item.path("action")) }
                if case .additional = action.confirmation { add(.invalidCombination, item.path("action") + "/confirmation") }
                channels.append(.init(mode: mode, value: read, action: action, range: range))
            }
            let presets = try raw.value["presets"].map { _ in try raw.field("presets").array().map { item -> D.BoundControl.Color.Preset in
                let mode = try item.s("mode"), value = item.value["value"]!
                if !modes.contains(mode) { add(.invalidReference, item.path("mode")) }
                if !Self.validColor(mode, value, range: channels.first(where: { $0.mode == mode })?.range) { add(.invalidValue, item.path("value")) }
                return try .init(id: item.s("id"), label: item.s("label"), mode: mode, value: value)
            } } ?? []
            if Set(presets.map(\.id)).count != presets.count { add(.duplicateID, raw.path("presets")) }
            control.color = try .init(channels: channels, activeMode: raw.value["activeMode"].map { _ in try operand(raw.field("activeMode")) }, presets: presets)
        }
        if [.textSubmit, .timePicker, .datePicker].contains(kind), let action, !action.usesControl { add(.invalidCombination, c.path("action")) }
        if [.colorPicker, .timePicker, .datePicker].contains(kind), props.value["commit"] != nil {
            if props.value["commit"]?["mode"] != .string("settle") { add(.invalidCombination, props.path("commit")) }
            require("continuous-commit")
        }
        return control
    }

    private static func validColor(_ mode: String, _ value: JSONValue, range: D.BoundControl.Range?) -> Bool {
        guard let values = value.array else { return mode == "kelvin" && value.finiteNumber.map { n in n.rounded() == n && range.map { n >= $0.minimum && n <= $0.maximum && Int(n - $0.minimum) % Int($0.step) == 0 } == true } == true }
        if mode == "rgb" { return values.count == 3 && values.allSatisfy { $0.finiteNumber.map { $0.rounded() == $0 && (0...255).contains($0) } == true } }
        if mode == "hs" { return values.count == 2 && values[0].finiteNumber.map { (0..<360).contains($0) } == true && values[1].finiteNumber.map { (0...100).contains($0) } == true }
        return false
    }


    /// Containers that lay their children out themselves (module lists with their separators, pages of a paged row, the chip rail,
    /// room sections) take no `visibleWhen`: hiding one child there would leave a gap, a separator or an empty page. Plain sections,
    /// local tabs, tile grids and the page body hide a child in place.
    private mutating func forbidRules(in children: [D.Component], at pointer: String) {
        for (index, child) in children.enumerated() where child.node.visibleWhen != nil {
            add(.invalidCombination, pointer + "/\(index)/visibleWhen")
        }
    }

    private mutating func forbidRules(in children: [JSONValue], at pointer: String) {
        for (index, child) in children.enumerated() where child["visibleWhen"] != nil {
            add(.invalidCombination, pointer + "/\(index)/visibleWhen")
        }
    }

    /// Reads a `push`. Pages exist; levels and modals may be reached only inside a sheet.
    private mutating func push(_ c: Cursor, leavesSheet: Bool = false) throws -> D.Push {
        let id = try c.s("pageId")
        pushRefs.append((id, c.path("pageId"), leavesSheet ? .leavingSheet : surfaceKind, surfaceID))
        return try .init(pageId: id, arguments: .init(), origin: c.e("origin"), duplicate: c.e("duplicate"))
    }
    private func confirmation(_ c: Cursor) throws -> D.Confirmation {
        if try c.s("type") == "policy" { return .policy }
        return try .additional(style: c.e("style"), title: c.s("title"), message: c.optionalString("message"),
                               confirmLabel: c.s("confirmLabel"), cancelLabel: c.s("cancelLabel"), destructive: c.b("destructive"))
    }

    mutating func navigationAction(_ c: Cursor) throws -> D.Action {
        let intent = try action(c)
        check(intent, at: c.pointer) { Self.navigates($0) }
        return intent
    }

    /// Whether an action navigates: a push, a presentation, a tab switch or a dismiss-then-push.
    private static func navigates(_ intent: D.Action) -> Bool {
        switch intent {
        case .push, .present, .dismissThenPush, .selectTab: true
        default: false
        }
    }

    private mutating func roomVisibility(_ c: Cursor, key: String) throws -> D.RoomVisibility? {
        guard c.value[key] != nil else { return nil }
        require("room-visibility"); require("bindings")
        let gate = try c.field(key), sourceId = try gate.s("sourceId")
        visibilityRefs.append((sourceId, gate.path("sourceId")))
        return try .init(sourceId: sourceId, states: gate.field("states").array().map { try $0.string() })
    }

    private mutating func roomCard(_ c: Cursor, node: D.Node, chip: Bool, projected: Bool = false) throws -> D.RoomCard {
        require(projected ? "room-tile-face" : chip ? "room-chip" : "room-card"); require("bindings")
        if !chip { require("tiles") }
        let binding = try c.field("binding"), sourceId = try binding.s("sourceId")
        let props = try projected ? c.field("props").field("roomFace") : c.field("props")
        roomRefs.append((sourceId, binding.path("sourceId"), false))
        let subtitles = try props.field("subtitleSourceIds").array().map { try $0.string() }
        for (index, id) in subtitles.enumerated() {
            roomRefs.append((id, props.path("subtitleSourceIds") + "/\(index)", false))
        }

        var states: Set<String> = []
        let labels = try props.field("stateLabels").array().map { item -> D.RoomStateLabel in
            let state = try item.s("state")
            if !states.insert(state).inserted { add(.invalidCombination, item.path("state")) }
            return try .init(state: state, label: item.s("label"))
        }
        let intent = try props.value["action"].map { _ in try navigationAction(props.field("action")) }
        let power: D.PowerAction?
        if props.value["power"] != nil {
            let action = try action(props.field("power"))
            if chip { add(.invalidCombination, props.path("power")) }
            guard case .domain(let value) = action else { throw Issue(.invalidCombination, props.path("power") + "/type") }
            power = value
        } else { power = nil }
        let alternate = try props.value["alternate"].map { _ -> D.RoomAlternate in
            let a = try props.field("alternate"), id = try a.s("sourceId")
            roomRefs.append((id, a.path("sourceId"), false))
            let subtitles = try a.field("subtitleSourceIds").array().map { item in
                let id = try item.string(); roomRefs.append((id, item.pointer, false)); return id
            }
            guard let gate = try roomVisibility(a, key: "when") else { throw Issue(.missingRequired, a.path("when")) }
            return try .init(when: gate, sourceId: id, showState: a.b("showState"), subtitleSourceIds: subtitles)
        }
        let personalization = try props.value["personalization"].map { _ -> D.RoomPersonalization in
            let p = try props.field("personalization")
            return try .init(residentId: p.s("residentId"), ownTitle: p.s("ownTitle"), otherTitle: p.s("otherTitle"))
        }
        var colorStates: Set<String> = []
        let colors = try props.value["stateColors"].map { _ in
            try props.field("stateColors").array().map { item -> D.RoomStateColor in
                let state = try item.s("state")
                if !colorStates.insert(state).inserted { add(.invalidCombination, item.path("state")) }
                var rules = ServerUIRuleDecoder(scope: repeatScope)
                let slot = try rules.fill(item.field("fill").value, at: item.path("fill"))
                try absorb(rules)
                guard let slot else { throw Issue(.invalidValue, item.path("fill")) }
                return .init(state: state, fill: slot.0, fillRule: slot.1)
            }
        } ?? []
        return try .init(node: node, icon: symbol(c.field("icon")), sourceId: sourceId, kind: props.e("kind"),
                         showState: props.b("showState"), subtitleSourceIds: subtitles,
                         activeStates: props.field("activeStates").array().map { try $0.string() },
                         disabledStates: props.field("disabledStates").array().map { try $0.string() },
                         stateLabels: labels, visibility: roomVisibility(props, key: "visibility"), action: intent, power: power,
                         alternate: alternate, personalization: personalization, stateColors: colors)
    }

    // MARK: - Component forest

    mutating func components(_ c: Cursor, depth: Int, gridChild: Bool) throws -> [D.Component] {
        var result: [D.Component] = []
        let previous = repeatSiblings
        if depth == 1 { repeatSiblings = c.value.array ?? [] }
        defer { repeatSiblings = previous }
        for child in try c.array() {
            do { result.append(try component(child, depth: depth, gridChild: gridChild)) }
            catch let issue as Issue { issues.append(issue) }
        }
        if depth == 1 {
            let scopedTabs = result.filter { if case .localTabs(let tabs) = $0 { tabs.scopeProviderId != nil } else { false } }.count
            if scopedTabs > 1 { add(.invalidCombination, c.pointer) }
            let pinnedTabs = result.filter { if case .localTabs(let tabs) = $0 { tabs.pinned } else { false } }.count
            if pinnedTabs > 1 || (pinnedTabs > 0 && result.contains(where: {
                if case .pinnedActions = $0 { return true }
                if case .form = $0 { return true }
                return false
            })) { add(.invalidCombination, c.pointer) }
            let rawRoots = try c.array()
            let formIndexes = rawRoots.enumerated().compactMap { offset, item -> Int? in
                (try? item.s("type")) == "form" ? offset : nil
            }
            if formIndexes.count > 1 {
                let hasFlow = formIndexes.contains { rawRoots[$0].value["props"]?["flow"] != nil }
                add(.invalidCombination, hasFlow ? c.pointer + "/\(formIndexes[1])" : c.pointer)
            }
            let pinnedCount = rawRoots.filter { (try? $0.s("type")) == "pinned-actions" }.count
            if pinnedCount > 1 { add(.invalidCombination, c.pointer) }
        }
        // Failed fragments are never returned as an accepted plan: compile checks all collected
        // diagnostics before returning. Continue only to order independent semantic failures.
        return result
    }

    mutating func component(_ c: Cursor, depth: Int, gridChild: Bool) throws -> D.Component {
        nodeCount += 1
        guard nodeCount <= 4_096, depth <= 12 else { throw Issue(.limitExceeded, c.pointer) }
        let id = try c.s("id"), span = try layoutSpan(c)
        register(id, catalog: "node", at: c.path("id"))
        if !gridChild, span != 1 { add(.invalidCombination, c.path("layout") + "/span") }
        var node = try D.Node(id: id, title: c.s("title"), span: span, visibleWhen: visibility(c), enabledWhen: enabled(c))
        node.hasAutomaticWidth = c.value["layout"]?["span"] == nil
        try badge(of: c, into: &node)
        // The side of the hinge a page's top-level component sits on (`sh.fold-sides@1`): nothing nested says it, nor a sheet, nor a saved component's body.
        if c.value["layout"]?["foldSide"] != nil {
            require("fold-sides")
            node.foldSide = try c.field("layout").e("foldSide")
            if depth != 1 || surfaceKind != .page { add(.invalidCombination, c.path("layout") + "/foldSide") }
        }
        let props = try c.field("props")
        if try c.s("type") == "remote-image" {
            require("remote-image")
            require("http-request")
            var parser = ServerUIExpressionParser(scope: repeatScope)
            guard let image = ServerUIHttpComposition.reference(try props.field("image").value, at: props.path("image"), parser: &parser),
                  let aspect = ServerUIRemoteImage.Aspect(rawValue: try props.s("aspect")),
                  let fit = ServerUIRemoteImage.Fit(rawValue: try props.s("fit")),
                  let corner = ServerUIRemoteImage.Corner(rawValue: try props.s("corner")) else { throw Issue(.invalidValue, props.pointer) }
            try absorb(parser)
            let a11y = try c.field("a11y")
            let accessibility: ServerUIRemoteImage.Accessibility = try a11y.s("element") == "hidden" ? .hidden : .image(stringValue(a11y.field("label")))
            return .remoteImage(.init(node: node, image: image, aspect: aspect, fit: fit, corner: corner,
                placeholderSymbol: try props.s("placeholderSymbol"), a11y: accessibility,
                action: c.value["action"] == nil ? nil : try action(c.field("action"))))
        }
        if depth > 1, ["form", "pinned-actions"].contains(try c.s("type")) {
            add(.invalidCombination, c.path("type"))
        }
        if let home = try homeComponent(c, node: node, props: props, depth: depth) { return home }
        if let container = try containerComponent(c, node: node, props: props, depth: depth) { return container }
        return try leafComponent(c, node: node, props: props, gridChild: gridChild)
    }

    // Keep recursive container frames independent of the growing set of atomic controls.
    private mutating func containerComponent(_ c: Cursor, node: D.Node, props: Cursor, depth: Int) throws -> D.Component? {
        switch try c.s("type") {
        case "paged-row":
            require("paged-row")
            let children = try components(c.field("children"), depth: depth + 1, gridChild: false)
            forbidRules(in: children, at: c.path("children"))
            return .pagedRow(.init(node: node, perPage: try props.i("perPage"), pageLabel: try props.s("pageLabel"),
                showsIndicator: try props.b("showsIndicator"), children: children))
        case "section":
            require("section")
            let header = try props.s("header")
            let provider = try props.optionalString("presentationProviderId")
            if provider != nil { require("presentation-providers") }
            let detail = try props.optionalString("headerDetail")
            if detail != nil {
                requirements.insert(ServerUICompositionPublication.sectionHeaderDetailCapability)
                if header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || provider != nil {
                    add(.invalidCombination, props.path("headerDetail"))
                }
            }
            let children = try components(c.field("children"), depth: depth + 1, gridChild: false)
            let style: D.Section.Style = try props.e("style")
            if style == .moduleList {
                for (index, child) in children.enumerated() {
                    switch child {
                    case .row, .localControl, .scheduleEditor: break
                    case .boundControl(let control) where control.kind != .button && control.surface == .row: break
                    case .climate(let control) where [.toggle, .explicitSwitch, .status, .link].contains(control.props.kind): break
                    case .settingsLink: require("module-settings-rows")
                    case .settingsControl(let control):
                        switch control.kind {
                        case .householdRecovery, .presenceChoice, .vacationCheck, .vacationConfirm, .soloConfirm, .awayRestore,
                             .blur, .resetBlur, .badge, .iconChoice, .version, .profilePerson, .signOut, .homeAssistantValue,
                             .homeAssistantWeb, .performanceRecording: require("module-settings-rows")
                        default: add(.invalidCombination, c.path("children") + "/\(index)/type")
                        }
                    default: add(.invalidCombination, c.path("children") + "/\(index)/type")
                    }
                }
            }
            if style == .moduleList { forbidRules(in: children, at: c.path("children")) }
            return try .section(.init(node: node, header: header, headerDetail: detail, footer: props.s("footer"),
                                       style: style, density: props.e("density"), hasGlyphs: props.b("hasGlyphs"),
                                       spacing: space(props.field("spacing")), children: children,
                                       presentationProviderId: provider))
        case "local-tabs":
            require("local-tabs"); require("local-state")
            let pinned = props.value["pinned"]?.bool ?? false
            let showsSelector = props.value["showsSelector"]?.bool ?? true
            let retainsAutomatic = props.value["retainsAutomaticSelection"]?.bool ?? false
            let scope = try props.optionalString("scopeProviderId")
            if scope != nil {
                require("presentation-providers")
                if depth != 1 { add(.invalidCombination, props.path("scopeProviderId")) }
            }
            if (!showsSelector || retainsAutomatic) && scope == nil || pinned && !showsSelector {
                add(.invalidCombination, props.pointer)
            }
            if pinned {
                require("pinned-tabs")
                if depth != 1 { add(.invalidCombination, props.path("pinned")) }
            }
            let stateId = try props.s("stateId")
            let tabs = try c.field("tabs").array().map { tab in
                try D.LocalTabs.TabContent(id: tab.s("id"), label: tab.s("label"),
                    children: components(tab.field("children"), depth: depth + 1, gridChild: false),
                    icon: tab.value["icon"] == nil ? nil : symbol(tab.field("icon")),
                    centerWhenFits: tab.value["centerWhenFits"]?.bool ?? false, visibility: tabRule(tab))
            }
            if pinned && props.value["tabBar"] == nil && tabs.contains(where: { $0.icon == nil }) { add(.invalidCombination, c.path("tabs")) }
            if Set(tabs.map(\.id)).count != tabs.count { add(.duplicateID, c.path("tabs")) }
            if let field = localFields.first(where: { $0.id == stateId }) {
                if case .choice(let options) = field.rule {
                    if options.map(\.id) != tabs.map(\.id) || options.map(\.label) != tabs.map(\.label) {
                        add(.invalidCombination, props.path("stateId"))
                    }
                } else { add(.bindingType, props.path("stateId")) }
            } else { add(.invalidReference, props.path("stateId")) }
            var automatic: [D.LocalTabs.AutomaticRule] = []
            if props.value["automatic"] != nil {
                require("selected-when")
                let rules = try props.field("automatic").array()
                automatic = try rules.map { rule in
                    let id = try rule.s("tabId")
                    if !tabs.contains(where: { $0.id == id }) { add(.invalidReference, rule.path("tabId")) }
                    return try .init(tabId: id, selectedWhen: predicate(rule.field("selectedWhen")))
                }
                if scope != nil { add(.invalidCombination, props.path("automatic")) }
            }
            var container = D.LocalTabs(node: node, stateId: stateId, tabs: tabs,
                resetOnPresentation: props.value["resetOnPresentation"]?.bool ?? false, pinned: pinned,
                scopeProviderId: scope, showsSelector: showsSelector, retainsAutomaticSelection: retainsAutomatic,
                automatic: automatic)
            try tabLayout(c, props: props, depth: depth, into: &container)
            return .localTabs(container)
        case "overlay":
            return try overlay(c, node: node, props: props, depth: depth)
        case "stack": return try stackComponent(c, node: node, props: props, depth: depth)
        case "repeat": return try repeatComponent(c, node: node, props: props, depth: depth)
        case "chart": return try chartComponent(c, node: node, props: props)
        case "linear-gauge": return try linearGaugeComponent(c, node: node, props: props)
        case "dial": return try dialComponent(c, node: node, props: props)
        case "arc-track": return try arcTrackComponent(c, node: node, props: props)
        case "shape": return try shapeComponent(node, props: props)
        case "symbol": return try symbolComponent(c, node: node, props: props)
        case "room-section":
            require("room-section"); require("grid")
            defer { if case .array(let items)? = c.value["children"] { forbidRules(in: items, at: c.path("children")) } }
            return try .roomSection(.init(
                node: node, layout: props.e("arrangement"), leadJoinsAtRegularWidth: props.b("leadJoinsAtRegularWidth"),
                visibility: roomVisibility(props, key: "visibility"),
                children: components(c.field("children"), depth: depth + 1, gridChild: true)
            ))
        case "tile-grid":
            require("grid")
            if c.value["binding"] != nil {
                let binding = try c.field("binding"), sourceId = try binding.s("sourceId")
                require("grid-navigation-items"); require("grid-dynamic-type")
                require("room-navigation"); require("bindings"); require("tiles")
                roomRefs.append((sourceId, binding.path("sourceId"), true))
                if try props.s("minimum") != D.Policy.tileDynamicType.rawValue { add(.invalidCombination, props.path("minimum")) }
                for key in ["groups", "minimumColumns"] where props.value[key] != nil { add(.invalidCombination, props.path(key)) }
                if try !c.field("children").array().isEmpty { add(.invalidCombination, c.path("children")) }
                return try .roomNavigationGrid(.init(
                    node: node, sourceId: sourceId, maxColumns: props.i("maxColumns"), spacing: space(props.field("spacing")),
                    equalRowHeights: props.b("equalRowHeights"), shortRow: props.e("shortRow"), fold: props.e("fold")
                ))
            }
            if try props.s("minimum") == D.Policy.sectionWide.rawValue {
                require("section-grid")
                if try props.i("maxColumns") > 2 { add(.invalidCombination, props.path("maxColumns")) }
            }
            if try props.s("minimum") == D.Policy.tileDynamicType.rawValue { require("grid-dynamic-type") }
            return try .grid(.init(
                node: node, minimum: props.e("minimum"), maxColumns: props.i("maxColumns"),
                spacing: space(props.field("spacing")), equalRowHeights: props.b("equalRowHeights"),
                shortRow: props.e("shortRow"), fold: props.e("fold"),
                children: components(c.field("children"), depth: depth + 1, gridChild: true),
                minimumColumns: minimumColumns(props), groups: gridGroups(props)
            ))
        default: return nil
        }
    }

    private mutating func recordComponent(_ c: Cursor, node: D.Node, props: Cursor) throws -> D.Component? {
        switch try c.s("type") {
        case "collection":
            require("collection")
            let template: D.Collection.Template = try props.e("template")
            let listAppearance: D.Collection.ListAppearance?
            if props.value["listAppearance"] != nil {
                require("collection-list-appearance")
                listAppearance = try props.e("listAppearance")
                if template != .todo, template != .inventory { add(.invalidCombination, props.path("listAppearance")) }
            } else {
                listAppearance = nil
            }
            let links: [D.Collection.BedroomLink] = try props.value["bedroomLinks"].map { _ in
                require("bedroom-collection-links")
                return try props.field("bedroomLinks").array().map {
                    try D.Collection.BedroomLink(side: $0.e("side"), label: $0.s("label"), action: navigationAction($0.field("action")))
                }
            } ?? []
            if !links.isEmpty, props.value["template"] != .string("rows") || Set(links.map(\.side)).count != links.count {
                add(.invalidCombination, props.path("bedroomLinks"))
            }
            let refreshes = try props.value["pullToRefresh"] == nil ? false : props.b("pullToRefresh")
            providerRefs.append(.init(id: try props.s("providerId"), isCollection: true, template: template.rawValue, refreshable: false,
                                      pointer: props.pointer))
            var collection = try D.Collection(node: node, providerId: props.s("providerId"), template: template,
                loadingText: props.s("loadingText"), emptyText: props.s("emptyText"),
                selection: c.value["selection"].map { _ in try navigationAction(c.field("selection")) }, bedroomLinks: links,
                pullsToRefresh: refreshes)
            collection.listAppearance = listAppearance
            return .collection(collection)
        case "form":
            require("form")
            if props.value["flow"] != nil {
                require("form-flow")
                if let authoredFlow = props.value["flow"], formFlowContainsPredicate(authoredFlow) {
                    require("conditions")
                }
                let flow = try formFlow(props.field("flow"))
                if flow.usesCamera { require("form-camera") }
                if flow.steps.contains(where: { step in
                    step.groups.contains(where: { $0.visibleWhen != nil || $0.fields.contains(where: { $0.visibleWhen != nil }) })
                }) { require("visible-when") }
                if flow.steps.contains(where: { step in
                    step.primary.enabledWhen != nil || step.secondary?.enabledWhen != nil
                        || step.groups.contains(where: { $0.fields.contains(where: { $0.enabledWhen != nil }) })
                }) { require("enabled-when") }
                let draft = Dictionary(grouping: flow.draft, by: \.key).mapValues { $0[$0.count - 1] }
                let fields = flow.steps.flatMap(\.groups).flatMap(\.fields).compactMap { field -> D.Form.Field? in
                    guard let key = field.key, let source = draft[key] else { return nil }
                    let control: D.Form.Control
                    switch field.control {
                    case .text: control = .text
                    case .multiline: control = .multiline
                    case .number: control = .number
                    case .toggle: control = .toggle
                    case .choice: control = .choice
                    case .date, .datePresets(_, _): control = .date
                    case .time: control = .time
                    case .percent: control = .percent
                    case .segmented: control = .segmented
                    case .camera(.detect): control = .camera
                    case .button, .note, .camera(.photo), .stringList, .weekdaySelect, .repeatingGroup, .attachments: return nil
                    }
                    let options = source.options?.map { D.LocalField.Option(id: $0.value, label: $0.label) } ?? []
                    return D.Form.Field(key: key, label: field.label, control: control, options: options)
                }
                let success = try c.value["success"].map { _ in try action(c.field("success")) }
                if let success {
                    switch success {
                    case .back, .dismiss, .dismissThenPush: break
                    default: add(.invalidCombination, c.path("success"))
                    }
                }
                var form = D.Form(node: node, providerId: "form-flow:\(node.id)", fields: fields,
                                  saveLabel: "", selectionOnly: false, success: success)
                form.flow = flow
                return .form(form)
            }
            let fields = try props.field("fields").array().map { field in
                if field.value["options"] != nil || field.value["value"] != nil { require("form-field-values") }
                let options = try field.value["options"].map { _ in
                    try field.field("options").array().map { option in
                        try D.LocalField.Option(id: option.s("id"), label: option.s("label"))
                    }
                } ?? []
                if Set(options.map(\.id)).count != options.count { add(.duplicateID, field.path("options")) }
                let value = try field.optionalString("value").map(D.LocalValue.string)
                return try D.Form.Field(key: field.s("key"), label: field.s("label"), control: field.e("control"),
                                         value: value, options: options)
            }
            if Set(fields.map(\.key)).count != fields.count { add(.duplicateID, props.path("fields")) }
            if fields.contains(where: { $0.control == .scheduleDateTime }) { require("schedule-date-fields") }
            let selectionOnly = try props.b("selectionOnly")
            let presentation = try props.value["presentation"].map { _ in
                try formPresentation(props.field("presentation"), fields: fields, selectionOnly: selectionOnly)
            }
            let success = try c.value["success"].map { _ in try action(c.field("success")) }
            if let success {
                switch success {
                case .back, .dismiss, .dismissThenPush: break
                default: add(.invalidCombination, c.path("success"))
                }
            }
            return try .form(.init(node: node, providerId: props.s("providerId"), fields: fields,
                                   saveLabel: props.s("saveLabel"), selectionOnly: selectionOnly, success: success, presentation: presentation))
        case "recipe-part":
            require("recipe-part")
            return try .recipePart(.init(node: node, providerId: props.s("providerId"), part: props.e("part")))
        case "pinned-actions":
            require("pinned-actions")
            let children = try c.value["children"].map { _ in try components(c.field("children"), depth: 2, gridChild: false) } ?? []
            for (index, child) in children.enumerated() {
                switch child {
                case .button: break
                case .settingsControl(let control):
                    switch control.kind {
                    case .vacationConfirm, .soloConfirm, .feedbackSubmit, .feedbackStop, .performanceAction, .locationAction, .homeAssistant: break
                    default: add(.invalidCombination, c.path("children") + "/\(index)/type")
                    }
                default: add(.invalidCombination, c.path("children") + "/\(index)/type")
                }
            }
            let style = try props.value["style"] == nil ? D.PinnedActions.Style.floating : props.e("style")
            if style == .form { require("pinned-form-actions") }
            let items = try props.field("items").array().map {
                if style != .form, let type = $0.value["action"]?["type"]?.string,
                   ["domain", "set-local", "call-service", "sequence"].contains(type) {
                    add(.invalidCombination, $0.path("action") + "/type")
                }
                return try D.PinnedActions.Item(id: $0.s("id"), title: $0.s("title"), icon: symbol($0.field("icon")),
                    prominent: $0.b("prominent"), showsTitle: $0.b("showsTitle"),
                    action: style == .form ? action($0.field("action")) : navigationAction($0.field("action")),
                    role: $0.value["role"] == nil ? nil : $0.e("role"), stateProviderId: $0.optionalString("stateProviderId"))
            }
            if style == .form {
                if items.count + children.count > 2 || items.filter(\.prominent).count + children.count != 1 || props.value["searchProviderId"] != nil || items.contains(where: { $0.role != nil }) {
                    add(.invalidCombination, props.pointer)
                }
            } else if !children.isEmpty || items.contains(where: { $0.stateProviderId != nil }) { add(.invalidCombination, props.pointer) }
            if Set(items.map(\.id)).count != items.count { add(.duplicateID, props.path("items")) }
            if items.isEmpty, children.isEmpty, props.value["searchProviderId"] == nil { add(.invalidCombination, props.pointer) }
            if items.contains(where: { $0.role != nil }), props.value["searchProviderId"] == nil {
                if style == .floating, items.allSatisfy({ $0.role == .create }) {
                    require("pinned-create-actions")
                } else {
                    add(.invalidCombination, props.pointer)
                }
            }
            return try .pinnedActions(.init(node: node, searchProviderId: props.optionalString("searchProviderId"),
                                             searchPrompt: props.s("searchPrompt"), items: items, style: style, children: children))
        default: return nil
        }
    }

    private mutating func formPresentation(_ c: Cursor, fields: [D.Form.Field], selectionOnly: Bool) throws -> D.Form.Presentation {
        require("form-presentation")
        if case .object(let members) = c.value, members.isEmpty { add(.invalidValue, c.pointer) }
        let initialFocus = try c.optionalString("initialFocus")
        if let initialFocus, !fields.contains(where: { $0.key == initialFocus && $0.control == .text }) {
            add(.invalidCombination, c.path("initialFocus"))
        }
        let sectionFooter = try c.optionalString("sectionFooter")
        if let sectionFooter, sectionFooter.utf8.count > 500 { add(.limitExceeded, c.path("sectionFooter")) }
        let submitOnReturn = c.value["submitOnReturn"] == .bool(true)
        if submitOnReturn, initialFocus == nil || selectionOnly { add(.invalidCombination, c.path("submitOnReturn")) }
        return try .init(initialFocus: initialFocus, sectionHeader: c.optionalString("sectionHeader"), sectionFooter: sectionFooter,
                         subtitle: c.optionalString("subtitle"), submitOnReturn: submitOnReturn)
    }

    private mutating func leafComponent(_ c: Cursor, node: D.Node, props: Cursor, gridChild: Bool) throws -> D.Component {
        if let record = try recordComponent(c, node: node, props: props) { return record }
        switch try c.s("type") {
        case "schedule-editor":
            require("schedule-editor")
            issues += ServerUIScheduleEditor.validate(props)
            for key in ["storage", "json", "autoEnableBlockedByEntityId", "timeMode", "overlap", "grouping", "entryNames", "entryEnabled", "copyToDays", "maxEntries", "maxEntriesPerDay"] where props.value[key] != nil { require("schedule-editor-modes") }
            if let labels = props.value["labels"], ["copyToDays", "copyConfirm", "overlapError", "nameRequiredError", "daysRequiredError", "staleError"].contains(where: { labels[$0] != nil }) { require("schedule-editor-modes") }
            var schedule = try ServerUIScheduleEditor.decode(props, node: node, symbol: { try symbol($0) })
            if props.value["json"] != nil {
                let json = try props.field("json"), value = try json.field("value"), action = try json.field("saveAction")
                guard let read = structuredRead(value) else { return .scheduleEditor(schedule) }
                let outer = controlContext; controlContext = true; defer { controlContext = outer }
                if action.value["type"] == .string("call-service") {
                    let call = try callService(action)
                    if !call.usesControl { add(.invalidCombination, action.pointer) }
                    schedule.json = .init(value: read, format: try json.optionalString("format") ?? "object", saveAction: .service(call))
                } else {
                    require("http-request")
                    let params: [String: JSONValue]
                    if case .object(let object)? = action.value["params"] { params = object } else { params = [:] }
                    var parsed: [String: ServerUIOperand] = [:]
                    for (key, raw) in params { parsed[key] = try actionOperand(raw, at: action.path("params") + "/" + key, capability: "http-request") }
                    let body = try action.value["body"].map { raw in try actionOperand(raw, at: action.path("body"), capability: "http-request") }
                    if !parsed.values.contains(where: \.usesControl) && body?.usesControl != true { add(.invalidCombination, action.pointer) }
                    let ref = try ServerUIHttpReference(requestId: action.s("requestId"), params: parsed)
                    schedule.json = .init(value: read, format: try json.optionalString("format") ?? "object", saveAction: .http(.init(reference: ref, body: body, confirmation: nil, feedback: nil, refresh: [])))
                }
            }
            return .scheduleEditor(schedule)
        case "info-box":
            require("info-box")
            return try .infoBox(.init(node: node, message: stringValue(props.field("message")), tone: props.e("tone"),
                                      unavailableText: props.s("unavailableText")))
        case "inline-alert":
            return try projectedClimate(c, node: node, props: props, kind: .notice)
        case "status-pill":
            require("status-pill")
            var rules = ServerUIRuleDecoder(scope: repeatScope)
            let tone = try rules.tone(props.field("tone").value, at: props.path("tone"))
            try absorb(rules)
            guard let tone else { throw Issue(.invalidValue, props.path("tone")) }
            return try .statusPill(.init(node: node, icon: symbol(c.field("icon")), value: stringValue(props.field("value")),
                detail: stringValue(props.field("detail")), tone: tone.0, unavailableText: props.s("unavailableText"),
                toneCases: tone.1))
        case "row":
            require("rows")
            let intent = try c.value["action"] == nil ? nil : action(c.field("action"))
            if let intent { check(intent, at: c.path("action")) { if case .domain = $0 { false } else { true } } }
            if node.enabledWhen != nil, intent == nil { add(.invalidCombination, c.path("enabledWhen")) }
            let accessory: D.Row.Accessory = try props.e("accessory")
            if accessory == .disclosure, intent == nil { add(.invalidCombination, props.path("accessory")) }
            return try .row(.init(node: node, primary: stringValue(props.field("primary")),
                                  secondary: stringValue(props.field("secondary")), value: stringValue(props.field("value")),
                                  icon: props.value["icon"] == nil ? nil : symbol(props.field("icon")), accessory: accessory,
                                  loadingText: props.s("loadingText"), unavailableText: props.s("unavailableText"), action: intent))
        case "local-control":
            require("local-controls"); require("local-state")
            let stateId = try props.s("stateId"), kind: D.LocalControl.Kind = try props.e("kind")
            if let field = localFields.first(where: { $0.id == stateId }) {
                switch (kind, field.rule) {
                case (.choice, .choice(let options)):
                    if options.contains(where: \.isDecorated) { add(.invalidCombination, props.path("stateId")) }
                case (.toggle, .boolean), (.textField, .string): break
                case (.segmentedChoice, .choice(let options)):
                    if options.count > 4 { add(.invalidCombination, props.path("stateId")) }
                case (.stepper, .number(let minimum, let maximum, let step)):
                    if minimum.rounded() != minimum || maximum.rounded() != maximum || step.rounded() != step {
                        add(.invalidCombination, props.path("stateId"))
                    }
                default: add(.bindingType, props.path("stateId"))
                }
            } else { add(.invalidReference, props.path("stateId")) }
            return try .localControl(.init(node: node, stateId: stateId, kind: kind, placeholder: props.s("placeholder")))
        case "bound-control":
            if c.value["binding"]?["projection"] == .string("climate-toggle@1") {
                return try projectedClimate(c, node: node, props: props, kind: .toggle)
            }
            if c.value["binding"]?["projection"] == .string("climate-menus@1") {
                return try projectedClimate(c, node: node, props: props, kind: .hub)
            }
            return try .boundControl(boundControl(c, node: node, props: props))
        case "primary-button":
            require("primary-button")
            let intent = try action(c.field("action"))
            check(intent, at: c.path("action")) { if case .domain = $0 { false } else { true } }
            return try .button(.init(node: node, icon: c.value["icon"] == nil ? nil : symbol(c.field("icon")),
                                      action: intent))
        case "row-collection":
            require("row-collection")
            let provider = try props.s("providerId")
            let parts = try listParts(props)
            return try .rowCollection(.init(node: node, providerId: provider,
                                             loadingText: props.s("loadingText"), emptyText: props.s("emptyText"),
                                             unavailableText: props.s("unavailableText"), errorText: props.s("errorText"),
                                             staleText: props.s("staleText"), rowAction: parts.rowAction,
                                             refreshable: parts.refreshable, emptyMessage: parts.emptyMessage))
        case "climate-control":
            require("bindings"); require("climate-source")
            let configuration = try JSONDecoder().decode(ServerUIClimateControl.Properties.self, from: JSONEncoder().encode(props.value))
            requirements.insert(configuration.kind.capability)
            let intent = try optionalHomeAction(c)
            if [.link, .roomTile].contains(configuration.kind) != (intent != nil) { add(.invalidCombination, c.path("action")) }
            if configuration.kind == .roomTile { require("tiles") }
            let control = ServerUIClimateControl(node: node, props: configuration, action: intent)
            climateRefs.append((control, props.pointer, props.path("sourceId"), nil))
            return .climate(control)
        case "dial-control":
            if c.value["binding"] != nil {
                return .dialBedSideTarget(try dialBedSideTarget(c, node: node, props: props))
            }
            let control = try dialControl(c, node: node, props: props)
            if let command = control.temperatureCommand {
                dialTemperatureRefs.append((command.sourceId, props.path("temperatureCommand") + "/sourceId"))
            }
            return .dialControl(control)
        case "room-card": return try .roomCard(roomCard(c, node: node, chip: false))
        case "room-chip": return try .roomChip(roomCard(c, node: node, chip: true))
        case "room-navigation-grid":
            require("room-navigation"); require("bindings"); require("tiles"); require("grid")
            let binding = try c.field("binding"), sourceId = try binding.s("sourceId")
            roomRefs.append((sourceId, binding.path("sourceId"), true))
            return .roomNavigationGrid(.init(node: node, sourceId: sourceId))
        case "room-device-control": return try .roomDeviceControl(deviceControl(c, node: node))
        case "bedroom-control":
            return try .bedroom(bedroom(node: node, props: props))
        case "custom-light-control", "sprinkler-control":
            let domain: ServerUIDeviceControl.Domain = try c.s("type") == "custom-light-control" ? .lights : .sprinkler
            require(domain == .lights ? "custom-lights" : "sprinkler-controller"); require("bindings")
            let question = try props.value["confirmation"].map { _ in
                let q = try props.field("confirmation")
                return try ServerUIBedroomControl.Question(title: q.s("title"), message: q.s("message"),
                                                           confirmLabel: q.s("confirmLabel"), cancelLabel: q.s("cancelLabel"))
            }
            let intent = try props.value["action"].map { _ in try action(props.field("action")) }
            if let intent {
                switch intent {
                case .push, .present, .selectTab, .dismissThenPush: break
                default: add(.invalidCombination, props.path("action"))
                }
            }
            let lightWords = try props.value["words"] == nil ? nil : stateWords(props, allowed: ServerUIStateWords.brightnessKeys)
            var control = try ServerUIDeviceControl(node: node, domain: domain, sourceId: props.s("sourceId"),
                kind: props.e("kind"), entityId: props.optionalString("entityId"), copySourceId: props.optionalString("copySourceId"),
                zone: props.value["zone"].map { _ in try props.i("zone") }, action: intent, confirmation: question)
            control.words = lightWords
            providerControlRefs.append((control, props.pointer))
            return .deviceControl(control)
        case "remote-control":
            require("bindings"); require("media-remote")
            let binding = try c.field("binding"), sourceId = try binding.s("sourceId")
            remoteRefs.append((sourceId, binding.path("sourceId")))
            let control = try remoteControl(props)
            requirements.insert(control.capability)
            let feedback = try c.field("feedback")
            let personalization = try props.value["personalization"].map { _ -> D.RoomPersonalization in
                let p = try props.field("personalization")
                return try .init(residentId: p.s("residentId"), ownTitle: p.s("ownTitle"), otherTitle: p.s("otherTitle"))
            }
            if props.value["presentation"] != .string("tile") {
                for key in ["personalization", "family"] where props.value[key] != nil { add(.invalidCombination, props.path(key)) }
            }
            return try .remote(.init(node: node, sourceId: sourceId, control: control,
                                      feedback: .init(loadingText: feedback.s("loadingText"), errorText: feedback.s("errorText")),
                                      deviceTile: props.value["presentation"] == .string("tile"), personalization: personalization,
                                      deviceFamily: props.optionalString("family").flatMap(RoomCardKind.init(rawValue:)) ?? .media))
        case "vacuum-control":
            require("vacuum"); require("bindings")
            let p = try props.field("primitive")
            let primitive: D.VacuumPrimitive
            switch try p.s("kind") {
            case "card":
                require("vacuum-controls")
                let commands = try p.field("commands").array().map { try $0.enumeration() as D.VacuumCardCommand }
                if Set(commands).count != commands.count { add(.invalidCombination, p.path("commands")) }
                let destination = try action(p.field("destination"))
                switch destination {
                case .push, .present: break
                default: add(.invalidCombination, p.path("destination") + "/type")
                }
                primitive = try .card(icon: symbol(p.field("icon")), commands: commands, destination: destination)
            case "map":
                require("vacuum-map")
                primitive = try .map(overlay: p.e("overlay"), height: p.n("height"), runtimeHeight: p.n("runtimeHeight"),
                                     label: p.s("label"), loading: p.s("loadingText"), unavailable: p.s("unavailableText"), locate: p.b("locate"),
                                     controls: mapControls(p, locate: p.b("locate")))
            case "status":
                require("vacuum-controls")
                primitive = try .status(metric: p.e("metric"))
            case "notices":
                require("vacuum-controls")
                primitive = .notices
            case "auto-clean":
                require("vacuum-auto-clean")
                primitive = .autoClean
            case "clear-area":
                require("vacuum-controls")
                primitive = try .clearArea(icon: symbol(p.field("icon")))
            case "settings":
                require("vacuum-controls")
                let rows = try p.field("rows").array().map {
                    try D.VacuumSettingLabel(role: $0.e("role"), title: $0.s("title"), hint: $0.s("hint"))
                }
                if Set(rows.map(\.role)).count != rows.count { add(.invalidCombination, p.path("rows")) }
                primitive = .settings(rows: rows)
            case "command":
                require("vacuum-controls")
                primitive = try .command(kind: p.e("command"), icon: symbol(p.field("icon")))
            case "choice":
                require("vacuum-controls")
                primitive = try .choice(entityId: p.s("entityId"), selection: p.e("selection"))
            case "consumable":
                require("vacuum-controls")
                primitive = try .consumable(entityId: p.s("entityId"))
            case "report":
                require("vacuum-outcomes")
                let destination = try action(p.field("destination"))
                switch destination {
                case .push, .present: break
                default: add(.invalidCombination, p.path("destination") + "/type")
                }
                primitive = .report(destination: destination)
            case "outcomes": require("vacuum-outcomes"); primitive = .outcomes
            case "target":
                require("vacuum-controls")
                let destination = try action(p.field("destination"))
                switch destination {
                case .push, .present: break
                default: add(.invalidCombination, p.path("destination") + "/type")
                }
                primitive = try .target(mode: p.e("mode"), icon: symbol(p.field("icon")), destination: destination)
            case "area-editor":
                require("vacuum-area"); require("vacuum-map")
                let use = try action(p.field("onUse")), discard = try action(p.field("onDiscard"))
                for (intent, key) in [(use, "onUse"), (discard, "onDiscard")] {
                    switch intent {
                    case .back, .dismiss: break
                    default: add(.invalidCombination, p.path(key) + "/type")
                    }
                }
                primitive = try .areaEditor(height: p.n("height"), use: use, discardLabel: p.s("discardLabel"), discard: discard)
            default: throw Issue(.unknownVariant, p.path("kind"))
            }
            let value = try D.VacuumControl(node: node, sourceId: props.s("sourceId"), primitive: primitive)
            vacuumRefs.append((value, props.pointer))
            return .vacuum(value)
        case "settings-control":
            require("settings-controls"); require("bindings")
            let kind: ServerUISettingsControl.Kind = try props.e("kind")
            let item = try props.s("item")
            let destination = try props.value["destination"].map { _ in try navigationAction(props.field("destination")) }
            if kind.requiresDestination != (destination != nil) { add(.invalidCombination, props.path("destination")) }
            if kind.allowsItem == item.isEmpty { add(.invalidCombination, props.path("item")) }
            if let items = kind.fixedItems, !items.contains(item) { add(.invalidCombination, props.path("item")) }
            let control = try ServerUISettingsControl(node: node, sourceId: props.s("sourceId"), kind: kind,
                                                       item: item, subtitle: props.s("subtitle"),
                                                       icon: symbol(c.field("icon")), destination: destination)
            settingsRefs.append((control, props.path("sourceId")))
            return .settingsControl(control)
        case "account-header":
            require("profile-account"); require("bindings")
            if gridChild { add(.invalidCombination, c.path("type")) }
            let binding = try c.field("binding")
            let sourceId = try binding.s("sourceId")
            profileRefs.append((sourceId, binding.path("sourceId")))
            return try .accountHeader(.init(node: node, sourceId: sourceId,
                                             fallbackName: props.s("fallbackName"), loadingText: props.s("loadingText"),
                                             unavailableText: props.s("unavailableText")))
        case "camera-tile":
            require("camera-tile")
            return try .cameraTile(cameraTile(c, node: node, binding: props, props: props))
        case "camera-video", "camera-controls", "camera-viewer", "video":
            let type = try c.s("type")
            let binding = try type == "video" ? c.field("binding") : props
            let source = try binding.s("sourceId")
            require("bindings")
            if type == "video" { require("video-camera-source") }
            if type == "camera-viewer" { require("camera-viewer") }
            if type != "camera-controls" { require("camera-video") }
            if type == "camera-video" || (type == "video" && props.value["controls"] == nil) {
                cameraRefs.append((source, binding.path("sourceId"), false))
                return .cameraVideo(.init(node: node, sourceId: source))
            }
            require("camera-controls")
            var seen: Set<D.CameraIntent> = []
            let controls = try props.field("controls").array().map { control -> D.CameraControl in
                let intent: D.CameraIntent = try control.e("intent")
                if !seen.insert(intent).inserted { add(.invalidCombination, control.path("intent")) }
                return try .init(intent: intent, title: control.s("title"), activeTitle: control.s("activeTitle"),
                                 busyTitle: control.s("busyTitle"), failureTitle: control.s("failureTitle"),
                                 icon: symbol(control.field("icon")), activeIcon: symbol(control.field("activeIcon")),
                                 failureIcon: symbol(control.field("failureIcon")), tint: control.e("tint"))
            }
            cameraRefs.append((source, binding.path("sourceId"), seen.contains(.record)))
            let value = D.CameraControls(node: node, sourceId: source, controls: controls)
            return type == "camera-controls" ? .cameraControls(value) : .cameraViewer(value)
        case "notification-permission-banner":
            require("bootstrap-notifications")
            return try .notificationBanner(.init(node: node, message: props.s("message"),
                enableLabel: props.s("enableLabel"), dismissLabel: props.s("dismissLabel")))
        case "bootstrap-message":
            require("bootstrap-message")
            return try .bootstrapMessage(.init(node: node, icon: symbol(c.field("icon")), message: props.s("message")))
        case "text":
            require("text")
            let style: D.TextStyle = try props.e("style")
            if [.subheadline, .footnote].contains(style) { require("supporting-text-styles") }
            if style == .sectionTitle { require("section-title") }
            return try .text(.init(node: node, value: stringValue(props.field("value")),
                                   style: style, unavailableText: props.s("unavailableText"), look: textLook(props, style: style)))
        case "settings-link":
            require("settings-link")
            if gridChild { add(.invalidCombination, c.pointer) }
            let intent = try action(c.field("action"))
            let chevron = try props.b("showsChevron")
            // A push row always wears its chevron; a presented modal may; tab selection never does.
            switch intent {
            case .push where !chevron: add(.invalidCombination, props.path("showsChevron"))
            case .selectTab where chevron: add(.invalidCombination, props.path("showsChevron"))
            case .dismissThenPush where chevron: add(.invalidCombination, props.path("showsChevron"))
            case .push, .present, .selectTab, .dismissThenPush: break
            default: add(.invalidCombination, c.path("action") + "/type")
            }
            return try .settingsLink(.init(node: node, icon: symbol(c.field("icon")), subtitle: props.s("subtitle"),
                                           hint: props.optionalString("hint"), showsChevron: chevron, action: intent))
        case "navigation-tile":
            require("tiles")
            let familyName = try props.s("family")
            if props.value["titleProviderId"] != nil || !["neutral", "lights"].contains(familyName) {
                require("collection-navigation")
            }
            let intent = try action(c.field("action"))
            check(intent, at: c.path("action")) { Self.navigates($0) }
            let selected: D.Policy = try props.e("selected")
            if selected == .none { require("tile-presentation") }
            let presentation: D.TilePresentation?
            if props.value["presentation"] != nil {
                require("tile-presentation")
                let p = try props.field("presentation"), fill = try p.field("fill")
                var rules = ServerUIRuleDecoder(scope: repeatScope)
                let slot = rules.fill(fill.value, at: fill.pointer)
                try absorb(rules)
                guard let slot else { throw Issue(.invalidValue, fill.pointer) }
                // A custom fill (exact, by rule or from an entity) belongs to a neutral tile.
                if slot.0 != .standard || slot.1 != nil, try props.s("family") != "neutral" { add(.invalidCombination, props.path("family")) }
                presentation = try .init(layout: p.e("layout"), titleLines: p.i("titleLines"),
                                         fill: slot.0, bodyHint: p.optionalString("bodyHint"), fillRule: slot.1)
            } else {
                presentation = nil
            }
            return try .navigationTile(.init(
                node: node, icon: symbol(c.field("icon")), family: props.e("family"), selected: selected,
                subtitle: stringValue(props.field("subtitle")), presentation: presentation, action: intent,
                roomVisibility: roomVisibility(props, key: "roomVisibility"), titleProviderId: props.optionalString("titleProviderId")
            ))
        case "state-tile":
            require("tiles")
            let binding = try c.field("binding")
            let face: D.StateTile.Binding
            switch binding.value["projection"]?.string {
            case "camera-preview@1":
                require("camera-tile-face")
                return try .cameraTile(cameraTile(c, node: node, binding: binding, props: props))
            case "room-state@1":
                return try .roomCard(roomCard(c, node: node, chip: false, projected: true))
            case "status-overview@1":
                require("overview-tile-face")
                let overview = try props.field("overviewFace")
                return try .roomOverviewTile(overviewTile(node, binding: binding, props: overview, actionOwner: overview, wordsOwner: props))
            case "wake-tile-face@1":
                require("bindings"); require("wake-tile-face")
                let sourceId = try binding.s("sourceId")
                bedroomRefs.append((sourceId, [.wake], binding.path("sourceId")))
                let feedback = try props.field("providerFeedback")
                face = try .wakeFace(sourceId: sourceId, feedback: .init(label: feedback.s("label"),
                                                                       unavailableText: feedback.s("unavailableText")))
            case "tile-face@1":
                require("bindings"); require("bedside-tile-face")
                let sourceId = try binding.s("sourceId")
                bedroomRefs.append((sourceId, [.bed], binding.path("sourceId")))
                face = .bedSideFace(sourceId: sourceId)
            case nil:
                require("state-style")
                let decoded = ServerUIStateStyles.decodeBinding(binding.value, at: binding.pointer, library: stateLibrary)
                issues.append(contentsOf: decoded.issues)
                face = .stateStyle(decoded.binding)
            default: throw Issue(.unknownVariant, binding.path("projection"))
            }
            var tile = try D.StateTile(node: node, icon: symbol(c.field("icon")), binding: face)
            try tileParts(c, props: props, into: &tile)
            tile.ink = tileInk(c)
            if tile.ink.isDeclared { require("tile-ink") }
            tile.ground = try tileGround(c)
            if tile.ground.isDeclared { require("tile-ground") }
            tile.swipe = try tileSwipe(props, tile: .state)
            return .stateTile(tile)
        case "action-tile":
            require("tiles"); require("bindings")
            let binding = try c.field("binding"), sourceId = try binding.s("sourceId")
            if try binding.s("projection") == "app-launch@1" {
                require("app-launch-tile"); require("media-remote")
                remoteRefs.append((sourceId, binding.path("sourceId")))
                let control = try remoteApp(props.field("appFace"), icon: c.field("icon"))
                let feedback = try c.field("feedback")
                return try .remote(.init(node: node, sourceId: sourceId, control: control,
                                          feedback: .init(loadingText: feedback.s("loadingText"), errorText: feedback.s("errorText"))))
            }
            require("power-toggle")
            let labels = try props.value["powerLabels"].map { _ in
                let labels = try props.field("powerLabels")
                return try D.PowerLabels(on: labels.s("on"), off: labels.s("off"))
            }
            if labels != nil { require("power-labels") }
            powerRefs.append((sourceId, binding.path("sourceId"), .bindingType, false))
            let intent = try action(c.field("action"))
            guard case .domain(let power) = intent else { throw Issue(.invalidCombination, c.path("action") + "/type") }
            if power.sourceId != sourceId { add(.invalidCombination, c.path("action") + "/sourceId") }
            return try .actionTile(.init(
                node: node, icon: symbol(c.field("icon")),
                binding: .init(sourceId: sourceId, projection: binding.e("projection")),
                family: props.e("family"), bodyActionId: props.e("bodyActionId"),
                actionOrder: props.field("actionOrder").array().map { try $0.enumeration() },
                stateText: props.e("stateText"), feedback: props.e("feedback"), action: power, powerLabels: labels
            ))
        default: throw Issue(.unknownVariant, c.path("type"))
        }
    }

    private mutating func bedroom(node: D.Node, props: Cursor) throws -> ServerUIBedroomControl {
        let kind: ServerUIBedroomControl.Kind = try props.e("control")
        require(kind.rawValue); require("bindings")
        if props.value["showsExplanation"] != nil { require("wake-hold-explanation") }
        if props.value["episode"] != nil { require("wake-episode") }
        if props.value["showsHeading"] != nil { require("bedroom-field-headings") }
        let sourceId = try props.s("sourceId")
        if kind == .reading, props.value["parameter"] == .string("pump-status"),
           props.value["activeLabel"] == nil || props.value["inactiveLabel"] == nil {
            add(.invalidCombination, props.pointer)
        }
        let options = try props.value["options"].map { _ in
            try props.field("options").array().map {
                try ServerUIBedroomControl.Option(value: $0.s("value"), label: $0.s("label"),
                                                   accessibilityLabel: $0.optionalString("accessibilityLabel"))
            }
        } ?? []
        if options.contains(where: { $0.accessibilityLabel != nil }) { require("weekday-accessibility-labels") }
        if Set(options.map(\.value)).count != options.count { add(.invalidCombination, props.path("options")) }
        if kind == .weekdays || kind == .alarmKind,
           Set(options.map(\.value)) != Set(ServerUIBedroomControl.allowedOptions(kind)) {
            add(.invalidCombination, props.path("options"))
        }
        let question = try props.value["confirmation"].map { _ in
            let q = try props.field("confirmation")
            return try ServerUIBedroomControl.Question(title: q.s("title"), message: q.s("message"),
                confirmLabel: q.s("confirmLabel"), cancelLabel: q.s("cancelLabel"),
                messageFormat: q.value["messageFormat"].map { _ in try q.e("messageFormat") })
        }
        if let question, question.messageFormat != nil {
            require("wake-alarm-confirmation")
            let remaining = question.message.replacingOccurrences(of: "{time}", with: "")
                .replacingOccurrences(of: "{schedule}", with: "")
            if remaining.contains("{") || remaining.contains("}") {
                add(.invalidCombination, props.path("confirmation") + "/message")
            }
        }
        bedroomRefs.append((sourceId, question?.messageFormat == .wakeAlarm ? [.wakeDraft] : kind.providers,
                            props.path("sourceId")))
        if let question, question.confirmLabel == question.cancelLabel { add(.invalidCombination, props.path("confirmation")) }
        let scope = try props.value["scope"].map { _ in try bedScope(props.field("scope")) }
        return try .init(node: node, sourceId: sourceId, kind: kind, label: props.s("label"),
            unavailableText: props.s("unavailableText"), activeLabel: props.optionalString("activeLabel"),
            inactiveLabel: props.optionalString("inactiveLabel"), countdownSuffix: props.optionalString("countdownSuffix"),
            parameter: props.optionalString("parameter"), options: options, confirmation: question, scope: scope,
            icon: props.value["icon"].map { _ in try symbol(props.field("icon")) },
            family: props.value["family"].map { _ in try props.e("family") },
            action: props.value["action"].map { _ in try navigationAction(props.field("action")) },
            showsExplanation: props.value["showsExplanation"]?.bool ?? false,
            episode: props.value["episode"].map { _ in
                let episode = try props.field("episode")
                return try .init(heading: episode.s("heading"), detail: episode.s("detail"), pendingLabel: episode.s("pendingLabel"))
            }, showsHeading: props.value["showsHeading"]?.bool ?? false)
    }

    /// Reads and validates the one closed Tonight/All Nights question shared by legacy and projected dials.
    mutating func bedScope(_ c: Cursor) throws -> ServerUIBedroomControl.Scope {
        let scope = try ServerUIBedroomControl.Scope(
            title: c.s("title"), message: c.s("message"),
            tonightLabel: c.s("tonightLabel"), allNightsLabel: c.s("allNightsLabel"),
            cancelLabel: c.s("cancelLabel"),
            messageFormat: c.value["messageFormat"].map { _ in try c.e("messageFormat") })
        if scope.messageFormat != nil {
            require("bed-scope-context")
            let remaining = ServerUIBedroomControl.Scope.messageTokens.reduce(scope.message) {
                $0.replacingOccurrences(of: $1, with: "")
            }
            if ServerUIBedroomControl.Scope.messageTokens.contains(where: { !scope.message.contains($0) })
                || remaining.contains("{") || remaining.contains("}") {
                add(.invalidCombination, c.path("message"))
            }
        }
        if Set([scope.tonightLabel, scope.allNightsLabel, scope.cancelLabel]).count != 3 {
            add(.invalidCombination, c.pointer)
        }
        return scope
    }

    /// Adds a typed provider reference from a compiler extension kept in a separate file.
    mutating func addBedroomReference(_ sourceId: String,
                                      provider: ServerUIBedroomControl.ProviderKind, at pointer: String) {
        bedroomRefs.append((sourceId, [provider], pointer))
    }

    private mutating func statusAppearance(_ c: Cursor) throws -> D.StatusAppearance {
        var rules = ServerUIRuleDecoder(scope: repeatScope)
        let icon = try rules.symbol(c.field("icon").value, at: c.path("icon"))
        let fill = try rules.fill(c.field("fill").value, at: c.path("fill"))
        let glyph = c.value["glyph"].flatMap { rules.fill($0, at: c.path("glyph")) }
        try absorb(rules)
        guard let icon, let fill, glyph != nil || c.value["glyph"] == nil else { throw Issue(.invalidValue, c.pointer) }
        return .init(icon: icon.0, fill: fill.0, glyph: glyph?.0, iconRule: icon.1, fillRule: fill.1, glyphRule: glyph?.1)
    }
    private mutating func optionalHomeAction(_ c: Cursor) throws -> D.Action? {
        guard c.value["action"] != nil else { return nil }
        let intent = try action(c.field("action"))
        check(intent, at: c.path("action")) { Self.navigates($0) }
        return intent
    }

    // MARK: - Media remote controls

    private mutating func remoteOptions(_ c: Cursor) throws -> [D.RemoteOption] {
        var seen: Set<String> = []
        return try c.array().map { item in
            let value = try item.s("value")
            if !seen.insert(value).inserted { add(.invalidCombination, item.path("value")) }
            return try .init(value: value, label: item.s("label"))
        }
    }

    private mutating func remoteKeys(_ c: Cursor, layout: D.RemoteKeysLayout?, volume: Bool = false) throws -> [D.RemoteKey] {
        var positions: Set<Int> = [], slots: Set<D.RemoteSlot> = []
        let keys = try c.array().map { item -> D.RemoteKey in
            let position = try item.i("position"), slot: D.RemoteSlot = try item.e("slot")
            if !positions.insert(position).inserted { add(.invalidCombination, item.path("position")) }
            if !slots.insert(slot).inserted { add(.invalidCombination, item.path("slot")) }
            let allowed: Set<D.RemoteSlot> = volume ? [.volumeDown, .volumeMute, .volumeUp]
                : layout == .transport ? [.pause, .play] : [.power, .up, .left, .select, .right, .down, .back, .home, .keyboard]
            if !allowed.contains(slot) { add(.invalidCombination, item.path("slot")) }
            if (volume || layout == .transport), position > 2 { add(.invalidCombination, item.path("position")) }
            if volume {
                let expected: [D.RemoteSlot: Int] = [.volumeMute: 0, .volumeDown: 1, .volumeUp: 2]
                if expected[slot] != position { add(.invalidCombination, item.path("position")) }
            }
            let icon = try item.field("icon")
            return try .init(position: position, slot: slot, label: item.s("label"),
                             icon: icon.s("type") == "none" ? nil : symbol(icon), rotation: item.n("rotation"),
                             activeText: item.s("activeText"), inactiveText: item.s("inactiveText"))
        }
        return keys
    }

    private mutating func cameraTile(_ c: Cursor, node: D.Node, binding: Cursor, props: Cursor) throws -> D.CameraTile {
        require("bindings")
        let source = try binding.s("sourceId")
        cameraRefs.append((source, binding.path("sourceId"), false))
        let intent = try action(c.field("action"))
        guard case .present(let modalID, _, _) = intent else { throw Issue(.invalidCombination, c.path("action") + "/type") }
        cameraPresentations.append((source, modalID, c.path("action") + "/modalId"))
        return try .init(node: node, sourceId: source, openHint: props.s("openHint"), action: intent)
    }

    private mutating func remoteApp(_ c: Cursor, icon: Cursor) throws -> D.RemoteControl {
        try .app(key: c.s("key"), icon: symbol(icon), artwork: c.e("artwork"),
                 whiteBackground: c.b("whiteBackground"), activeText: c.s("activeText"))
    }

    private mutating func remoteControl(_ c: Cursor) throws -> D.RemoteControl {
        switch try c.s("kind") {
        case "keys":
            let layout: D.RemoteKeysLayout = try c.e("layout")
            return try .keys(layout: layout, label: c.s("label"), keys: remoteKeys(c.field("keys"), layout: layout))
        case "volume":
            return try .volume(keys: remoteKeys(c.field("keys"), layout: nil, volume: true),
                               unavailableText: c.s("unavailableText"), errorText: c.s("errorText"))
        case "keyboard":
            return try .keyboard(.init(label: c.s("label"), placeholder: c.s("placeholder"),
                                       sendLabel: c.s("sendLabel"), cancelLabel: c.s("cancelLabel"), errorText: c.s("errorText")))
        case "app":
            return try remoteApp(c, icon: c.field("icon"))
        case "device":
            return try .device(key: c.s("key"), icon: symbol(c.field("icon")), states: remoteOptions(c.field("states")),
                               fallbackText: c.s("fallbackText"), unavailableText: c.s("unavailableText"))
        case "hue-toggle":
            return try .hueToggle(target: c.e("target"), icon: symbol(c.field("icon")),
                                  onText: c.s("onText"), offText: c.s("offText"), unavailableText: c.s("unavailableText"))
        case "hue-choice":
            let options = try remoteOptions(c.field("options"))
            if options.isEmpty { add(.invalidCombination, c.path("options")) }
            return try .hueChoice(target: c.e("target"), options: options, unavailableText: c.s("unavailableText"))
        case "hue-brightness": return try .hueBrightness(unavailableText: c.s("unavailableText"))
        case "hue-input":
            return try .hueInput(option: c.s("option"), icon: symbol(c.field("icon")), selectedText: c.s("selectedText"),
                                 connectedText: c.s("connectedText"), disconnectedText: c.s("disconnectedText"),
                                 unavailableText: c.s("unavailableText"))
        case "card":
            let intent = try action(c.field("action"))
            switch intent {
            case .push, .present, .selectTab, .dismissThenPush: break
            default: add(.invalidCombination, c.path("action") + "/type")
            }
            var slots: Set<String> = []
            let actions = try c.field("actions").array().map { a -> D.RemoteCardAction in
                let slot = try a.s("slot")
                if !slots.insert(slot).inserted { add(.invalidCombination, a.path("slot")) }
                return try .init(slot: a.e("slot"), label: a.s("label"), icon: symbol(a.field("icon")))
            }
            return try .card(key: c.s("key"), icon: symbol(c.field("icon")), states: remoteOptions(c.field("states")),
                             fallbackText: c.s("fallbackText"), unavailableText: c.s("unavailableText"),
                             errorText: c.s("errorText"), actions: actions,
                             showsVolume: c.b("showsVolume"), volumeLabel: c.s("volumeLabel"), action: intent)
        default: throw Issue(.unknownVariant, c.path("kind"))
        }
    }

    // MARK: - Manifest descriptors

    private mutating func asset(_ c: Cursor) throws -> D.Asset {
        require("assets.publisher")
        let id = try c.s("id"), sha = try c.s("sha256")
        register(id, catalog: "asset", at: c.path("id"))
        let source = try c.field("source")
        let path = try source.s("path")
        let mime: D.MIMEType = try c.e("mimeType")
        let ext = mime == .png ? "png" : "jpg"
        if path != "/api/assets/\(sha).\(ext)" { add(.invalidValue, source.path("path")) }
        let width = try c.i("pixelWidth"), height = try c.i("pixelHeight")
        if width * height > 16_000_000 { add(.limitExceeded, c.path("pixelWidth")) }
        return try .init(id: id, role: c.e("role"), source: .init(path: path), sha256: sha,
                         mimeType: mime, byteLength: c.i("byteLength"), pixelWidth: width, pixelHeight: height)
    }

    // MARK: - Whole-document semantics

    private mutating func validateReferences(_ document: D) {
        for (id, value, pointer) in localActions + continuousLiterals {
            if let field = localFields.first(where: { $0.id == id }) {
                if !field.accepts(value) { add(.bindingType, pointer + "/value") }
            } else { add(.invalidReference, pointer + "/stateId") }
        }
        for ref in actionLocalRefs {
            guard let field = localFields.first(where: { $0.id == ref.id }) else { add(.invalidReference, ref.pointer + "/stateId"); continue }
            let raw = ref.raw
            if let type = raw["type"]?.string, ["string", "number", "boolean"].contains(type), let value = raw["value"] {
                let scalar: D.LocalValue? = switch type {
                case "string": value.string.map(D.LocalValue.string)
                case "number": value.number.map(D.LocalValue.number)
                case "boolean": value.bool.map(D.LocalValue.boolean)
                default: nil
                }
                if let scalar, !field.accepts(scalar) { add(.bindingType, ref.pointer + "/value") }
            } else if let type = raw["type"]?.string {
                let kind: String? = switch type {
                case "literal": raw["value"].flatMap { switch $0 { case .string: "string"; case .number: "number"; case .bool: "boolean"; default: nil } }
                case "read": raw["as"]?.string
                case "format": "string"
                case "math": "number"
                case "condition", "choose": nil
                default: nil
                }
                let fieldKind: String = switch field.rule { case .string, .choice: "string"; case .boolean: "boolean"; case .number: "number" }
                if let kind, kind != fieldKind { add(.bindingType, ref.pointer + "/value") }
            }
        }
        validateRemainingReferences(document)
    }

    private mutating func validateRouteArguments(_ raw: JSONValue, document: inout D) {
            func scan(_ value: JSONValue, _ pointer: String, _ visit: (JSONValue, String) -> Void) {
                visit(value, pointer)
                if case .object(let fields) = value { for (key, child) in fields.sorted(by: { $0.key < $1.key }) { scan(child, ServerUICompositionJSON.pointer(pointer, key), visit) } }
                if case .array(let items) = value { for (index, child) in items.enumerated() { scan(child, "\(pointer)/\(index)", visit) } }
            }
            func parameterShape(_ p: ServerUIPresentArguments.Parameter) -> ServerUIFlowShape {
                switch p.type {
                case "string": .text
                case "number": .float
                case "boolean": .boolean
                case "entity-id": .text(.entityId)
                default: p.shape ?? .any
                }
            }
            func compatible(_ a: ServerUIFlowShape, _ b: ServerUIFlowShape) -> Bool {
                a == .any || b == .any || a.isAssignable(to: b) || (a.kind == .string && b.kind == .string && (a == .text(.entityId) || b == .text(.entityId)))
            }
            func hosts(_ kind: String, _ surface: JSONValue) -> [D.Modal] {
                if kind == "modals" { return document.modals.filter { $0.id == surface["id"]?.string } }
                if kind != "levels" { return [] }
                guard let id = surface["id"]?.string else { return [] }
                return document.modals.filter { modalReaches($0.id, target: id) }
            }
            func sourceIDs(_ item: JSONValue) -> [String] {
                var ids: [String] = []
                if item["type"] == .string("read"), let id = item["from"]?["sourceId"]?.string { ids.append(id) }
                if case .object(let fields) = item {
                    for (key, value) in fields {
                        if ["sourceId", "providerId", "titleSourceId", "controlSourceId"].contains(key), let id = value.string { ids.append(id) }
                        if key.lowercased().hasSuffix("sourceids") || key.lowercased().hasSuffix("providerids"), let list = value.array { ids += list.compactMap(\.string) }
                    }
                }
                return Array(Set(ids)).sorted()
            }
            var scoped: [String: [String: [(path: [String], at: String, expected: ServerUIFlowShape?, entity: Bool)]]] = [:]
            var edges: [(String, String)] = []
            for (index, source) in (raw["dataSources"]?.array ?? []).enumerated() {
                let kind = source["kind"]?.string, model = source["model"]?.string
                guard kind == "ha-entity" || (kind == "model" && model == "pipeline@1"), let id = source["id"]?.string else { continue }
                let base = "/document/dataSources/\(index)"
                var names: [String: [(path: [String], at: String, expected: ServerUIFlowShape?, entity: Bool)]] = [:]
                if kind == "ha-entity", source["entityId"]?["type"] == .string("present-arg"), let name = source["entityId"]?["name"]?.string {
                    names[name] = [(source["entityId"]?["path"]?.array?.compactMap(\.string) ?? [], base + "/entityId", nil, true)]
                }
                if model == "pipeline@1" {
                    for (offset, parameter) in (source["inputs"]?["parameters"]?.array ?? []).enumerated() {
                        let expected: ServerUIFlowShape? = switch parameter["type"]?.string {
                        case "entity-id": .text(.entityId)
                        case "string": .text
                        case "number": .float
                        case "boolean": .boolean
                        case "list": .array(.any)
                        default: nil
                        }
                        scan(parameter["value"] ?? .null, base + "/inputs/parameters/\(offset)/value") { item, at in
                            if item["type"] == .string("present-arg"), let name = item["name"]?.string {
                                names[name, default: []].append((item["path"]?.array?.compactMap(\.string) ?? [], at, expected, false))
                            }
                        }
                    }
                }
                scan(source, base) { item, at in
                    if item["type"] == .string("present-arg"), let name = item["name"]?.string,
                       names[name]?.contains(where: { $0.at == at }) != true {
                        names[name, default: []].append((item["path"]?.array?.compactMap(\.string) ?? [], at, nil, false))
                    }
                    if item["type"] == .string("read"), let target = item["from"]?["sourceId"]?.string { edges.append((id, target)) }
                }
                if !names.isEmpty { scoped[id] = names }
            }
            var changed = true
            while changed {
                changed = false
                for (from, to) in edges {
                    guard let names = scoped[to] else { continue }
                    for (name, entries) in names {
                        for entry in entries where scoped[from]?[name]?.contains(where: { $0.at == entry.at }) != true {
                            scoped[from, default: [:]][name, default: []].append(entry); changed = true
                        }
                    }
                }
            }
            document.scopedSourceIds = Set(scoped.keys)
            for (kind, surfaces) in [("pages", document.pages.map(\.id)), ("modals", document.modals.map(\.id)), ("levels", document.levels.map(\.id))] {
                for (index, id) in surfaces.enumerated() {
                    guard let surfaces = raw[kind]?.array, surfaces.indices.contains(index) else { continue }
                    let surface = surfaces[index]
                    let at = "/document/\(kind)/\(index)", enclosing = hosts(kind, surface)
                    scan(surface, at) { item, pointer in
                        if item["type"] == .string("present-arg"), let name = item["name"]?.string {
                            require("route-arguments")
                            if enclosing.isEmpty { add(.invalidCombination, pointer); return }
                            let declarations = enclosing.compactMap { $0.surface.parameters[name] }
                            if declarations.count != enclosing.count { add(.invalidReference, pointer + "/name"); return }
                            if let first = declarations.first, declarations.contains(where: { parameterShape($0) != parameterShape(first) }) { add(.invalidCombination, pointer); return }
                            let path = item["path"]?.array?.compactMap(\.string) ?? []
                            if let first = declarations.first, !path.isEmpty, parameterShape(first) != .any, parameterShape(first).shape(at: path) == nil { add(.invalidReference, pointer + "/path") }
                        }
                        if item["type"] == .string("present"), let target = document.modals.first(where: { $0.id == item["modalId"]?.string }) {
                            for (name, argument) in item["arguments"]?.objectValue ?? [:] {
                                guard let parameter = target.surface.parameters[name] else { continue }
                                if argument["type"] == .string("literal"), let value = argument["value"], !ServerUIPresentArguments.fits(value, parameter) { add(.bindingType, pointer + "/arguments/\(name)") }
                            }
                        }
                        if item["type"] == .string("push"), let target = document.modals.first(where: { $0.id == item["pageId"]?.string }) {
                            for (name, p) in target.surface.parameters where !p.optional && p.default == nil { add(.missingRequired, pointer + "/arguments/\(name)") }
                        }
                        if item["type"] != .string("present"), let target = document.modals.first(where: { $0.id == item["modalId"]?.string }),
                           target.surface.parameters.values.contains(where: { !$0.optional && $0.default == nil }) { add(.missingRequired, pointer + "/modalId") }
                        for source in sourceIDs(item) where scoped[source] != nil {
                            if enclosing.isEmpty { add(.invalidCombination, pointer); continue }
                            for (name, entries) in scoped[source] ?? [:] {
                                for host in enclosing {
                                    guard let parameter = host.surface.parameters[name] else { add(.invalidReference, pointer); continue }
                                    let shape = parameterShape(parameter)
                                    for entry in entries {
                                        if !entry.path.isEmpty, shape != .any, shape.shape(at: entry.path) == nil { add(.invalidReference, pointer) }
                                        if entry.entity && !["string", "entity-id"].contains(parameter.type) { add(.bindingType, entry.at) }
                                        else if let expected = entry.expected, !compatible(shape, expected) { add(.bindingType, pointer) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

    private func routeParameterShape(_ parameter: ServerUIPresentArguments.Parameter) -> ServerUIFlowShape {
        switch parameter.type {
        case "string": .text
        case "entity-id": .text(.entityId)
        case "number": .float
        case "boolean": .boolean
        default: parameter.shape ?? .any
        }
    }

    private func routeShapeCompatible(_ actual: ServerUIFlowShape, _ expected: ServerUIFlowShape) -> Bool {
        actual == .any || expected == .any || actual.isAssignable(to: expected)
            || (actual.kind == .string && expected.kind == .string && (actual == .text(.entityId) || expected == .text(.entityId)))
    }

    private func routeOperandShape(_ operand: ServerUIOperand, scope: ServerUIExpressionParser.Scope?, kind: SurfaceKind,
                                   surface: String?, document: D, item: ServerUIFlowShape? = nil) -> ServerUIFlowShape? {
        func shape(_ operand: ServerUIOperand, item: ServerUIFlowShape? = item) -> ServerUIFlowShape? {
            routeOperandShape(operand, scope: scope, kind: kind, surface: surface, document: document, item: item)
        }
        func literal(_ value: JSONValue) -> ServerUIFlowShape {
            switch value {
            case .null: .null
            case .bool: .boolean
            case .number(let value): .number(integer: value.rounded() == value)
            case .string: .text
            case .array(let values): .array(values.reduce(.never) { $0.merged(with: literal($1)) })
            case .object(let fields): .record(fields.mapValues(literal))
            }
        }
        switch operand {
        case .literal(let value): return literal(value)
        case .item(let path):
            let shape: ServerUIFlowShape
            if let item { shape = item } else if case .cell(let outer, false)? = scope { shape = outer } else { return nil }
            return shape.shape(at: path)
        case .index: return .integer
        case .presentArg(let name, let path):
            let hosts: [D.Modal]
            switch kind {
            case .modal: hosts = document.modals.filter { $0.id == surface }
            case .level: hosts = surface.map { id in document.modals.filter { modalReaches($0.id, target: id) } } ?? []
            default: hosts = []
            }
            let shapes = hosts.compactMap { $0.surface.parameters[name].flatMap { routeParameterShape($0).shape(at: path) } }
            guard let first = shapes.first, shapes.allSatisfy({ $0 == first }) else { return nil }
            return first
        case .read(_, _, let kind), .localState(_, let kind):
            switch kind {
            case .string: return .text
            case .entityID: return .text(.entityId)
            case .number: return .float
            case .boolean: return .boolean
            case .list: return .array(.any)
            }
        case .text(let operation, _, _):
            if operation == "length" { return .integer }
            if ["contains", "starts-with"].contains(operation) { return .boolean }
            if operation == "split" { return .array(.text) }
            return .text
        case .calendar(let operation, _, _, _): return operation == "weekday" ? .integer : .text
        case .math: return .float
        case .date, .secondsBetween, .listCount, .count: return .integer
        case .progress: return .float
        case .clock(let part): return .text(part == .today ? .date : .dateTime)
        case .viewer(let field): return field == .isAdmin ? .boolean : (field == .personEntityId ? .text(.entityId) : .text)
        case .rawState: return .text
        case .lastChanged: return .text(.dateTime)
        case .listIncludes: return .boolean
        case .format: return .text
        case .object(let fields): return .record(fields.compactMapValues { shape($0) })
        case .list(let items): return .array(items.compactMap { shape($0) }.reduce(.never) { $0.merged(with: $1) })
        case .map(_, let cases, let otherwise):
            return (cases.map(\.then) + [otherwise]).compactMap { shape($0) }.reduce(.never) { $0.merged(with: $1) }
        case .choose(let cases, let otherwise):
            return (cases.map(\.then) + [otherwise]).compactMap { shape($0) }.reduce(.never) { $0.merged(with: $1) }
        case .collection(let operation, let args, _, let path, let lists):
            let input = args["of"].flatMap { shape($0) }
            let element = input?.withoutNull.element ?? .any
            if operation == "join" { return .text }
            if operation == "some" || operation == "every" { return .boolean }
            if operation == "at" || operation == "find" { return path.flatMap { element.shape(at: $0) } ?? element }
            if operation == "concat" { return .array((lists ?? []).compactMap { shape($0)?.withoutNull.element }.reduce(.never) { $0.merged(with: $1) }) }
            if operation == "map" || operation == "flat-map" {
                let selected = args["select"].flatMap { shape($0, item: element) } ?? .any
                return .array(operation == "flat-map" ? selected.withoutNull.element ?? .any : selected)
            }
            if operation == "filter" { return input }
            if operation == "toggle-member" { return input }
            return nil
        default: return nil
        }
    }

    private mutating func validateRemainingReferences(_ document: D) {
        for (id, pointer, range) in continuousLocalRefs {
            guard let field = localFields.first(where: { $0.id == id }) else { add(.invalidReference, pointer + "/stateId"); continue }
            guard case .number(let min, let max, let step) = field.rule else { add(.bindingType, pointer + "/value"); continue }
            if let (low, high, stride) = range {
                let offset = (low - min) / step, ratio = stride / step
                if low < min || high > max || abs(offset - offset.rounded()) > 1e-6 || abs(ratio - ratio.rounded()) > 1e-6 {
                    add(.invalidCombination, pointer + "/value")
                }
            }
        }
        for (id, pointer) in pageRefs where catalogs["page"]?[id] == nil { add(.invalidReference, pointer) }
        for (id, pointer, kind, origin) in pushRefs where catalogs["page"]?[id] == nil {
            if catalogs["level"]?[id] != nil {
                if kind == .page || kind == .leavingSheet { add(.invalidCombination, pointer) }
            } else if catalogs["modal"]?[id] != nil {
                requirements.insert(ServerUIIngestedCapabilities.sheetModalPush)
                if kind == .page || kind == .leavingSheet { add(.invalidCombination, pointer) }
                if let target = document.modals.first(where: { $0.id == id }), target.surface.layout.ground != .host, let origin {
                    let hosts = kind == .modal || kind == .level ? document.modals.filter {
                        modalReaches($0.id, target: origin)
                    }.map(\.id) : []
                    if hosts.contains(where: { id in
                        guard let host = document.modals.first(where: { $0.id == id }) else { return false }
                        return host.presentation.appearance != .dark || host.presentation.adaptive || host.presentation.fullScreen
                    }) { add(.invalidCombination, pointer) }
                }
            } else { add(.invalidReference, pointer) }
        }
        for (id, pointer) in modalRefs where catalogs["modal"]?[id] == nil { add(.invalidReference, pointer) }
        for (id, pointer, operands, scope, kind, surface) in presentRefs {
            guard let target = document.modals.first(where: { $0.id == id }) else { continue }
            let parameters = target.surface.parameters
            for name in operands.keys.sorted() where parameters[name] == nil { add(.unknownField, pointer + "/\(name)") }
            for name in parameters.keys.sorted() where parameters[name]?.optional == false && parameters[name]?.default == nil && operands[name] == nil {
                add(.missingRequired, pointer + "/\(name)")
            }
            for (name, operand) in operands {
                guard let parameter = parameters[name], let shape = routeOperandShape(operand, scope: scope, kind: kind, surface: surface, document: document) else { continue }
                let expected = routeParameterShape(parameter)
                let actual = shape.members.filter { $0 != .null }
                if !actual.isEmpty, actual.contains(where: { $0 != .any && !routeShapeCompatible($0, expected) }) {
                    add(.bindingType, pointer + "/\(name)")
                }
            }
        }
        for (id, pointer, kind, _) in pushRefs where kind != .page && kind != .leavingSheet {
            guard let target = document.modals.first(where: { $0.id == id }) else { continue }
            for name in target.surface.parameters.keys.sorted() where target.surface.parameters[name]?.optional == false && target.surface.parameters[name]?.default == nil {
                add(.missingRequired, String(pointer.dropLast("/pageId".count)) + "/arguments/\(name)")
            }
        }
        for (id, pointer) in tabRefs where catalogs["tab"]?[id] == nil { add(.invalidReference, pointer) }
        // Duplicate IDs are diagnosed before using the first definition as a lookup.
        let sources = Dictionary(document.dataSources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (control, propsAt, sourceAt, menusAt) in climateRefs {
            guard let source = sources[control.props.sourceId] else { add(.invalidReference, sourceAt); continue }
            guard case .climate(_, let configuration) = source else { add(.bindingType, sourceAt); continue }
            issues += ServerUIClimateValidation.control(control, source: configuration, at: propsAt, sourceAt: sourceAt, menusAt: menusAt)
        }
        for (id, pointer) in dialTemperatureRefs {
            guard let source = sources[id] else { add(.invalidReference, pointer); continue }
            guard case .climate(_, let configuration) = source, configuration.entityId.hasPrefix("climate.") else {
                add(.bindingType, pointer)
                continue
            }
        }
        for (id, pointer, code, bedSideDisc) in powerRefs {
            guard let source = sources[id] else { add(.invalidReference, pointer); continue }
            if bedSideDisc {
                if case .bedroom(_, _, .bed) = source {} else { add(code, pointer) }
            } else if case .powerToggle = source {
            } else {
                add(code, pointer)
            }
        }
        for (id, model, pointer) in homeRefs {
            guard let source = sources[id] else { add(.invalidReference, pointer); continue }
            let matches: Bool = switch source {
            case .homeStatus: model == "home-status@1"
            case .homeWeather: model == "home-weather@1"
            case .homeLight: model == "home-light@1"
            default: false
            }
            if !matches { add(.bindingType, pointer) }
        }
        checkOverviewWords(document)
        for (statusID, powerID, pointer) in homePowerRefs {
            guard case .homeStatus(_, let status) = sources[statusID],
                  case .homeLight(_, let target, let members) = sources[powerID] else { continue }
            if status.projection != .lights || status.format != .room
                || Set(status.entityIds) != Set(members.isEmpty ? [target] : members)
                || (status.rangeEntityId ?? status.entityIds.first) != target {
                add(.invalidCombination, pointer)
            }
        }
        for (id, pointer) in visibilityRefs {
            guard let source = sources[id] else { add(.invalidReference, pointer); continue }
            switch source {
            case .haEntity, .homeStatus: break
            default: add(.bindingType, pointer)
            }
        }
        for (id, pointer, navigation) in roomRefs {
            guard let source = sources[id] else { add(.invalidReference, pointer); continue }
            switch source {
            case .roomNavigation where navigation: break
            case .haEntity where !navigation: break
            default: add(.bindingType, pointer)
            }
        }
        for (control, pointer) in deviceRefs {
            guard let source = sources[control.sourceId] else { add(.invalidReference, pointer + "/binding/sourceId"); continue }
            guard case .roomDevice(_, let descriptor) = source, descriptor.model == control.control.model else {
                add(.bindingType, pointer + "/binding/sourceId"); continue
            }
            if case .grill(let config) = descriptor,
               !config.details.contains(where: { $0.entityId == control.detailEntityId }) {
                add(.invalidReference, pointer + "/props/detailEntityId")
            }
        }
        for (id, pointer) in titleSourceRefs {
            guard let source = sources[id] else { add(.invalidReference, pointer); continue }
            if case .bedroom(_, _, let kind) = source, [.bedDraft, .wakeDraft].contains(kind) {} else {
                add(.bindingType, pointer)
            }
        }
        for (id, providers, pointer) in bedroomRefs {
            guard let source = sources[id] else { add(.invalidReference, pointer); continue }
            if case .bedroom(_, _, let providerKind) = source, providers.contains(providerKind) {} else {
                add(.bindingType, pointer)
            }
            for (control, path) in providerControlRefs {
                guard let source = sources[control.sourceId] else { add(.invalidReference, path + "/sourceId"); continue }
                guard case .deviceProvider(_, let descriptor) = source else { add(.bindingType, path + "/sourceId"); continue }
                switch (control.domain, descriptor) {
                case (.lights, .lights(let group)):
                    for (field, id) in [("entityId", control.entityId), ("copySourceId", control.copySourceId)] {
                        if let id, !group.lights.contains(where: { $0.entityId == id }) { add(.invalidReference, path + "/" + field) }
                    }
                    if control.kind == .copyColor, control.entityId == control.copySourceId { add(.invalidCombination, path + "/copySourceId") }
                case (.sprinkler, .sprinkler(let configuration)):
                    if let zone = control.zone, !configuration.controller.zones.indices.contains(zone) { add(.invalidReference, path + "/zone") }
                default: add(.bindingType, path + "/sourceId")
                }
            }
        }
        for (id, pointer) in remoteRefs {
            guard let source = sources[id] else { add(.invalidReference, pointer); continue }
            if case .mediaRemote = source {} else { add(.bindingType, pointer) }
        }
        for (control, pointer) in vacuumRefs {
            guard let source = sources[control.sourceId] else { add(.invalidReference, pointer + "/sourceId"); continue }
            guard case .vacuum(_, let descriptor) = source else { add(.bindingType, pointer + "/sourceId"); continue }
            let config = descriptor.configuration
            let valid: Bool
            switch control.primitive {
            case .choice(let id, let selection):
                valid = selection == .rooms ? config.zones.contains { $0.entityId == id }
                    : config.autoCleanDisabledRooms.contains { $0.entityId == id }
            case .consumable(let id): valid = config.consumables.contains { $0.entityId == id }
            case .areaEditor, .clearArea, .command(kind: .cleanArea, icon: _), .target(mode: .area, icon: _, destination: _):
                valid = config.areaCleaning != nil
            case .status(metric: .dock): valid = config.dockControls != nil
            case .autoClean: valid = descriptor.autoCleanControl != nil
            default: valid = true
            }
            if !valid { add(.invalidCombination, pointer + "/primitive") }
            if case .map(_, _, _, _, _, _, _, let groups?) = control.primitive {
                issues += Self.mapControlIssues(groups, descriptor: descriptor, at: pointer + "/primitive")
            }
        }
        for (id, pointer) in profileRefs {
            guard let source = sources[id] else { add(.invalidReference, pointer); continue }
            if case .profileAccount = source {} else { add(.bindingType, pointer) }
        }
        for (control, pointer) in settingsRefs {
            guard let source = sources[control.sourceId] else { add(.invalidReference, pointer); continue }
            guard case .settingsProvider(_, let configuration) = source,
                  configuration.domain == control.kind.domain else { add(.bindingType, pointer); continue }
        }
        var cameraEntities: Set<String> = []
        for (index, source) in document.dataSources.enumerated() {
            if case .camera(_, let configuration) = source, !cameraEntities.insert(configuration.entityId).inserted {
                add(.invalidCombination, "/document/dataSources/\(index)/inputs/entityId")
            }
        }
        for (id, pointer, records) in cameraRefs {
            guard let source = sources[id] else { add(.invalidReference, pointer); continue }
            guard case .camera(_, let configuration) = source else { add(.bindingType, pointer); continue }
            if records, configuration.recording == .disabled { add(.invalidCombination, pointer) }
        }
        func videoSources(_ nodes: [D.Component]) -> Set<String> {
            nodes.reduce(into: Set<String>()) { result, node in
                switch node {
                case .cameraVideo(let video): result.insert(video.sourceId)
                case .cameraViewer(let viewer): result.insert(viewer.sourceId)
                default: break
                }
                result.formUnion(videoSources(node.childComponents))
            }
        }
        for (index, modal) in document.modals.enumerated() where !videoSources(modal.surface.components).isEmpty {
            let path = "/document/modals/\(index)/presentation"
            if modal.presentation.height != .full { add(.invalidCombination, path + "/height") }
            if modal.presentation.width != .page { add(.invalidCombination, path + "/width") }
            if modal.presentation.appearance != .dark { add(.invalidCombination, path + "/appearance") }
        }
        for (source, modalID, pointer) in cameraPresentations {
            if let modal = document.modals.first(where: { $0.id == modalID }),
               !videoSources(modal.surface.components).contains(source) { add(.invalidCombination, pointer) }
        }
        for ref in expressionRefs {
            let nested = ref.access == .list || (ref.access == .value && ref.kind != nil)
            let sourcePointer = ref.pointer + (nested ? "/from" : "") + "/sourceId"
            guard let source = sources[ref.sourceId] else { add(.invalidReference, sourcePointer); continue }
            if ref.access != .value {
                // `raw-state` and the list reads stand on an `ha-entity` only; a list read names one attribute (`attributes`, name).
                guard case .haEntity = source else { add(.bindingType, sourcePointer); continue }
                if ref.access == .list, ref.path.count != 2 || ref.path.first != "attributes" { add(.invalidReference, ref.pointer + "/from/path") }
                continue
            }
            guard case .haEntity = source else {
                // Any model that has read fields can be read by an operand or a condition, through the slot-read vocabulary.
                switch ServerUIModelReads.check(source, path: ref.path, kind: ref.kind) {
                case .notReadable?: add(.bindingType, sourcePointer)
                case .issue(let code, let suffix)?: add(code, ref.pointer + suffix)
                case .needs(let capability)?: requireRead(capability, sourceID: ref.sourceId, at: ref.pointer, path: ref.path)
                case nil:
                    if case .roomDevice = source { require("room-device-expressions") }
                }
                continue
            }
            if ref.path == ["state"] {
                if ref.kind == .boolean { add(.bindingType, ref.pointer + "/as") }
            } else if ref.path.count < 2 || ref.path.first != "attributes" {
                add(.invalidReference, ref.pointer + (ref.kind == nil ? "/path" : "/from/path"))
            }
        }
        for (id, pointer) in optimisticRefs {
            guard let source = sources[id] else { add(.invalidReference, pointer); continue }
            if case .haEntity = source {} else { add(.bindingType, pointer) }
        }
        for (read, pointer) in reads {
            guard let source = sources[read.sourceId] else { add(.invalidReference, pointer + "/from/sourceId"); continue }
            switch source {
            case .bedroom(_, _, let kind):
                if ![.bed, .wake].contains(kind) || ![["stateText"], ["phase"]].contains(read.path) {
                    add(.invalidReference, pointer + "/from/path")
                } else if read.kind != .string { add(.bindingType, pointer + "/as") }
            case .haEntity:
                if read.path == ["state"] {
                    if read.kind != .string { add(.bindingType, pointer + "/as") }
                } else if read.path.count < 2 || read.path.first != "attributes" {
                    add(.invalidReference, pointer + "/from/path")
                }
            case .powerToggle:
                let fields: [String: D.ScalarKind] = [
                    "stateText": .string, "isOn": .boolean, "phase": .string, "isError": .boolean
                ]
                if read.path.count != 1 || fields[read.path[0]] == nil {
                    add(.invalidReference, pointer + "/from/path")
                } else if fields[read.path[0]] != read.kind {
                    add(.bindingType, pointer + "/as")
                }
            case .roomNavigation, .deviceProvider:
                add(.invalidReference, pointer + "/from/path")
            case .sprinklerState:
                let fields: [String: D.ScalarKind] = [
                    "status": .string, "mode": .string, "phase": .string,
                    "batteryPercent": .number, "batteryLow": .boolean, "fault": .boolean,
                    "hubConnected": .boolean, "watering": .boolean, "available": .boolean,
                    "rainDelay": .boolean, "smartWatering": .boolean
                ]
                if read.path.count != 1 || fields[read.path[0]] == nil {
                    add(.invalidReference, pointer + "/from/path")
                } else if fields[read.path[0]] != read.kind {
                    add(.bindingType, pointer + "/as")
                }
            case .inventoryList, .todoCollection:
                add(.invalidReference, pointer + "/from/path")
            case .inventorySummary, .todoCounts,
                 .vacuum, .householdAwayStatus, .camera:
                let fields: [String]
                switch source {
                case .vacuum: fields = ["stateText", "batteryText", "phase"]
                case .householdAwayStatus: fields = ["phase", "mode", "state"]
                default: fields = ["stateText", "phase"]
                }
                if read.path.count != 1 || !fields.contains(read.path[0]) {
                    add(.invalidReference, pointer + "/from/path")
                } else if read.kind != .string {
                    add(.bindingType, pointer + "/as")
                }
            case .climate, .homeStatus, .homeWeather, .appState, .pipeline, .roomDevice:
                switch ServerUIModelReads.check(source, path: read.path, kind: read.kind) {
                case .issue(let code, let suffix)?: add(code, pointer + suffix)
                case .needs(let capability)?: requireRead(capability, sourceID: read.sourceId, at: pointer, path: read.path)
                default: break
                }
            case .homeLight:
                add(.invalidReference, pointer + "/from/path")
            case .mediaRemote:
                // Domain projections are typed atoms, not a second generic state/command DSL.
                add(.invalidReference, pointer + "/from/path")
            case .profileAccount, .settingsProvider:
                add(.invalidReference, pointer + "/from/path")
            }
        }
        let collectionProviderIDs = Set(providerRefs.map(\.id))
        let pipelineSourceIDs = Set(sources.compactMap { id, source -> String? in
            if case .pipeline(_, _) = source { id } else { nil }
        })
        for reference in formFlowRefreshRefs {
            if reference.isSource {
                if !pipelineSourceIDs.contains(reference.id) { add(.invalidReference, reference.pointer) }
            } else if !collectionProviderIDs.contains(reference.id) {
                add(.invalidReference, reference.pointer)
            }
        }
        for target in actionOptimisticTargets where target.kind == "pipeline-item" {
            guard case .pipeline(_, let flow)? = sources[target.id], flow.givesRows || flow.givesRecords else {
                add(.invalidCombination, target.pointer + "/sourceId"); continue
            }
            if flow.givesRows && target.key != "id" { add(.invalidReference, target.pointer + "/sourceId") }
            if flow.givesRecords, let key = target.key {
                let field = flow.schema.element?.field(key)
                if field == nil || (field?.kind != ServerUIFlowShape.Kind.string && field?.kind != ServerUIFlowShape.Kind.number) { add(.invalidReference, target.pointer + "/sourceId") }
            }
        }
        checkFlowProviders(sources)
        validateSourceCycles()
        var referencedAssets: Set<String> = []
        if case .downloaded(let id, _, _, _, _, _) = document.theme.background {
            referencedAssets.insert(id)
            if let asset = document.assets.first(where: { $0.id == id }) {
                if asset.role != .backdrop { add(.invalidCombination, "/document/theme/background/assetId") }
            } else { add(.invalidReference, "/document/theme/background/assetId") }
        }
        for (index, asset) in document.assets.enumerated() where !referencedAssets.contains(asset.id) {
            add(.invalidReference, "/document/assets/\(index)")
        }
    }
    /// A forecast needs a surface lifetime. A saved component is inert until its expansion belongs to one.
    private mutating func requireRead(_ capability: String, sourceID: String, at pointer: String, path: [String] = []) {
        require(capability)
        guard ServerUIModelReads.readsForecast(capability, path: path) else { return }
        let segments = pointer.split(separator: "/", maxSplits: 4)
        guard segments.count >= 2, segments[0] == "document" else {
            add(.invalidCombination, pointer)
            return
        }
        if segments[1] == "componentLibrary" { return }
        guard segments.count >= 3, let id = forecastSurfaceIDs["\(segments[1])/\(segments[2])"] else {
            add(.invalidCombination, pointer)
            return
        }
        forecastSourcesBySurface[id, default: []].insert(sourceID)
    }

    private mutating func validateSourceCycles() {
        let edges = Dictionary(grouping: dependencies, by: { $0.0 })
        func reaches(_ start: String, _ destination: String) -> Bool {
            var pending = [start]
            var visited: Set<String> = []
            while let id = pending.popLast() {
                if id == destination { return true }
                if visited.insert(id).inserted { pending += (edges[id] ?? []).map(\.1) }
            }
            return false
        }
        // At most 100 descriptors, each with at most one dependency. Diagnose every cycle edge
        // so the reported pointer does not depend on DFS traversal or dictionary iteration.
        for (source, target, pointer) in dependencies where reaches(target, source) {
            add(.invalidCombination, pointer)
        }
    }

    /// Validate every authored chrome definition and each reachable shell/modal attachment.
    /// Inherited groups remain a single definition, not new IDs in every surface.
    private mutating func validateChromeContexts(_ document: D) {
        let pageMap = Dictionary(document.pages.map { ($0.id, $0.surface) }, uniquingKeysWith: { first, _ in first })
        let pageIndices = Dictionary(document.pages.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let modalIndices = Dictionary(document.modals.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        func effective(_ toolbar: D.Toolbar, inherited: [D.ChromeGroup]) -> [D.ChromeGroup] {
            if case .replace(let groups) = toolbar { return groups }
            return inherited
        }
        func actions(_ components: [D.Component]) -> [D.Action] {
            components.flatMap { component in
                var own = component.ownActions
                if case .roomNavigationGrid(let grid) = component,
                   case .roomNavigation(_, let configuration) = document.dataSources.first(where: { $0.id == grid.sourceId }) {
                    own += configuration.items.map(\.action)
                }
                return own + actions(component.childComponents)
            }
        }
        func chromeActions(_ groups: [D.ChromeGroup], root: Bool) -> [D.Action] {
            groups.flatMap(\.items).flatMap { item -> [D.Action] in
                switch item {
                case .button(let button) where root || button.visibility == .always: button.action.plainActions
                case .shellHeader(let header) where root || header.visibility == .always: [header.quickLinksAction, header.profileAction]
                default: []
                }
            }
        }
        func count(_ groups: [D.ChromeGroup], root: Bool, shell: Bool) -> Int {
            groups.flatMap(\.items).filter {
                switch $0 {
                case .shellMenu: root && shell
                case .button(let button): root || button.visibility == .always
                case .shellHeader(let header): root || header.visibility == .always
                }
            }.count
        }
        for (index, page) in document.pages.enumerated() {
            if case .replace(let groups) = page.surface.toolbar, count(groups, root: true, shell: true) > 12 {
                add(.limitExceeded, "/document/pages/\(index)/toolbar")
            }
        }
        let shellRoots = Set([document.navigation.initialPageId] + document.navigation.tabs.map(\.pageId))
        for id in shellRoots.sorted() {
            guard let surface = pageMap[id], let index = pageIndices[id] else { continue }
            let items = effective(surface.toolbar, inherited: document.navigation.chrome.groups).flatMap(\.items)
            if items.count > 12 { add(.limitExceeded, "/document/pages/\(index)/toolbar") }
            if items.filter({ if case .shellMenu = $0 { true } else { false } }).count != 1 {
                add(.invalidCombination, "/document/pages/\(index)/toolbar")
            }
        }
        let levelIndices = Dictionary(document.levels.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        var modalExits: [String: Set<String>] = [:]
        for (index, modal) in document.modals.enumerated() {
            let groups = effective(modal.surface.toolbar, inherited: [])
            if count(groups, root: true, shell: false) + 1 > 12 { add(.limitExceeded, "/document/modals/\(index)/toolbar") }
            var pending = actions(modal.surface.components) + chromeActions(groups, root: true)
            var seen: Set<String> = [modal.id]
            while let intent = pending.popLast() {
                if case .dismissThenPush(let push) = intent {
                    modalExits[modal.id, default: []].insert(push.pageId)
                }
                guard case .push(let push) = intent, seen.insert(push.pageId).inserted else { continue }
                let reached: (surface: D.Surface, toolbar: String)
                if let surface = pageMap[push.pageId], let pageIndex = pageIndices[push.pageId] {
                    reached = (surface, "/document/pages/\(pageIndex)/toolbar")
                } else if let level = levelIndices[push.pageId] {
                    reached = (document.levels[level].surface, "/document/levels/\(level)/toolbar")
                } else if let modal = modalIndices[push.pageId] {
                    reached = (document.modals[modal].surface, "/document/modals/\(modal)/toolbar")
                } else { continue }
                let surface = reached.surface
                let pageGroups = effective(surface.toolbar, inherited: groups)
                let hostItems = modal.presentation.close.visibility == .allDepths ? 2 : 1
                if count(pageGroups, root: false, shell: false) + hostItems > 12 {
                    add(.limitExceeded, reached.toolbar)
                }
                pending += actions(surface.components) + chromeActions(pageGroups, root: false)
            }
        }
        for root in shellRoots.sorted() {
            var pending = [root]
            var seen: Set<String> = []
            while let id = pending.popLast() {
                guard seen.insert(id).inserted, let surface = pageMap[id], let index = pageIndices[id] else { continue }
                let atRoot = id == root
                let groups = effective(surface.toolbar, inherited: document.navigation.chrome.groups)
                if count(groups, root: atRoot, shell: true) + (atRoot ? 0 : 1) > 12 {
                    add(.limitExceeded, "/document/pages/\(index)/toolbar")
                }
                for intent in actions(surface.components) + chromeActions(groups, root: atRoot) {
                    switch intent {
                    case .push(let push): pending.append(push.pageId)
                    case .present(let modalId, _, _): pending += (modalExits[modalId] ?? []).sorted()
                    default: break
                    }
                }
            }
        }
    }

    /// The raw expanded surfaces include pushes in every action-bearing field, just as Studio's reachability walk does.
    private func modalReaches(_ modalID: String, target: String) -> Bool {
        let document = components.expanded["document"]
        let surfaces = (document?["modals"]?.array ?? []) + (document?["levels"]?.array ?? [])
        let byID = Dictionary(surfaces.compactMap { value -> (String, JSONValue)? in
            guard let id = value["id"]?.string else { return nil }
            return (id, value)
        }, uniquingKeysWith: { first, _ in first })
        func targets(_ value: JSONValue) -> [String] {
            if case .array(let values) = value { return values.flatMap(targets) }
            guard case .object(let fields) = value else { return [] }
            let own = fields["type"] == .string("push") ? fields["pageId"]?.string.map { [$0] } ?? [] : []
            return own + fields.values.flatMap(targets)
        }
        var pending = [modalID], seen = Set<String>()
        while let id = pending.popLast() {
            guard seen.insert(id).inserted else { continue }
            if id == target { return true }
            if let surface = byID[id] { pending += targets(surface) }
        }
        return false
    }

    // MARK: - Diagnostics and publication metadata

    mutating func require(_ name: String) { requirements.insert("sh.\(name)@1") }
    mutating func addDeviceReference(_ control: ServerUIRoomDeviceControl, at pointer: String) {
        deviceRefs.append((control, pointer))
    }
    mutating func add(_ code: Issue.Code, _ pointer: String) { issues.append(Issue(code, pointer)) }
    mutating func register(_ id: String, catalog: String, at pointer: String) {
        if let previous = catalogs[catalog]?[id] {
            add(.duplicateID, min(previous, pointer))
        } else { catalogs[catalog, default: [:]][id] = pointer }
    }
    private mutating func timestamp(_ value: String, at pointer: String) -> String? {
        guard ServerUICompositionShape.matches(value, "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]+)?Z$"),
              !value.hasPrefix("0000") else { add(.invalidValue, pointer); return nil }
        let base = String(value.prefix(19)) + "Z"
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: base), formatter.string(from: date) == base else {
            add(.invalidValue, pointer); return nil
        }
        // Compare decimal fractions without Date's sub-millisecond precision loss.
        let fraction = value.dropFirst(19).dropLast().dropFirst()
        return String(value.prefix(19)) + String(fraction) + String(repeating: "0", count: 20 - fraction.count)
    }
}

// MARK: - Checked access after exhaustive shape validation

struct Cursor {
    let value: JSONValue
    let pointer: String
    init(_ value: JSONValue, _ pointer: String) { self.value = value; self.pointer = pointer }
    func path(_ key: String) -> String { ServerUICompositionJSON.pointer(pointer, key) }
    func field(_ key: String) throws -> Self {
        guard let value = value[key] else { throw ServerUICompositionError(.missingRequired, path(key)) }
        return Self(value, path(key))
    }
    func array() throws -> [Self] {
        guard case .array(let array) = value else { throw ServerUICompositionError(.invalidValue, pointer) }
        return array.enumerated().map { Self($0.element, path(String($0.offset))) }
    }
    func string() throws -> String {
        guard case .string(let value) = value else { throw ServerUICompositionError(.invalidValue, pointer) }
        return value
    }
    func enumeration<T: RawRepresentable>() throws -> T where T.RawValue == String {
        guard let value = T(rawValue: try string()) else { throw ServerUICompositionError(.unknownVariant, pointer) }
        return value
    }
    func s(_ key: String) throws -> String { try field(key).string() }
    func e<T: RawRepresentable>(_ key: String) throws -> T where T.RawValue == String { try field(key).enumeration() }
    func n(_ key: String) throws -> Double {
        let child = try field(key)
        guard case .number(let value) = child.value else { throw ServerUICompositionError(.invalidValue, child.pointer) }
        return value
    }
    func i(_ key: String) throws -> Int {
        let value = try n(key)
        guard let integer = Int(exactly: value) else { throw ServerUICompositionError(.invalidValue, path(key)) }
        return integer
    }
    func b(_ key: String) throws -> Bool {
        let child = try field(key)
        guard case .bool(let value) = child.value else { throw ServerUICompositionError(.invalidValue, child.pointer) }
        return value
    }
    func optionalString(_ key: String) throws -> String? {
        if value[key] == nil { return nil }
        return try s(key)
    }
}
