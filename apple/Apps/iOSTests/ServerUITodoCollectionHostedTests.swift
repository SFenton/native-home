import XCTest
import HassCore
import HassDemoHouse
@testable import HassUI

@MainActor
private final class HeldTodoEditService: TodoServicing {
    private struct Pending {
        let taskID: Int
        let continuation: CheckedContinuation<JSONValue, Error>
    }

    private let lists: [String: [TodoItem]]
    private var pending: Pending?
    private(set) var reads: [(String, Int)] = []
    private(set) var mutations: [String] = []
    private(set) var mutationTargets: [String] = []
    private(set) var uploads = 0
    private(set) var uploadedItems: [AdminTodoUpload] = []
    private(set) var uploadTokens: [String] = []
    var onRead: (() -> Void)?

    init(lists: [String: [TodoItem]]) { self.lists = lists }

    func todoItems(entityId: String) async throws -> [TodoItem] { lists[entityId, default: []] }

    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        mutations.append("\(domain).\(service)")
        if domain == "donetick", service == "update_task_form",
           let owner = data["config_entry_id"] as? String, let taskID = data["task_id"] as? Int {
            mutationTargets.append("\(owner)|\(taskID)")
        } else if domain == "todo", service == "update_item",
                  let owner = data["entity_id"] as? String, let item = data["item"] as? String,
                  let rename = data["rename"] as? String {
            mutationTargets.append("\(owner)|\(item)|\(rename)")
        } else if domain == "todo", service == "remove_item",
                  let owner = data["entity_id"] as? String, let item = data["item"] as? String {
            mutationTargets.append("\(owner)|\(item)")
        } else if domain == "todo", service == "add_item",
                  let owner = data["entity_id"] as? String, let item = data["item"] as? String {
            mutationTargets.append("\(owner)|\(item)")
        }
    }

    func uploadAdminTodo(_ upload: AdminTodoUpload, accessToken: String) async throws {
        uploads += 1
        uploadedItems.append(upload)
        uploadTokens.append(accessToken)
    }

    func callServiceForResponse(_ domain: String, _ service: String,
                                data: [String: any Sendable]) async throws -> JSONValue {
        guard domain == "donetick", service == "get_task", let taskID = data["task_id"] as? Int,
              let entityID = data["config_entry_id"] as? String else {
            throw ServerUIRecordFailure.invalidValue
        }
        reads.append((entityID, taskID))
        return try await withCheckedThrowingContinuation { continuation in
            pending = .init(taskID: taskID, continuation: continuation)
            onRead?()
            onRead = nil
        }
    }

    func release() {
        guard let pending else { return XCTFail("There is no held todo read.") }
        self.pending = nil
        pending.continuation.resume(returning: .object([
            "id": .number(Double(pending.taskID)), "name": .string("Same-title task"),
        ]))
    }
}

@MainActor
private final class SessionGate {
    var current = true
}

@MainActor
private final class HeldCredentialSupplier {
    private var pending: CheckedContinuation<String, Error>?
    private(set) var requests = 0
    var onRequest: (() -> Void)?

    func token() async throws -> String {
        requests += 1
        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            onRequest?()
            onRequest = nil
        }
    }

    func release(_ token: String) {
        guard let pending else { return XCTFail("There is no held synthetic credential request.") }
        self.pending = nil
        pending.resume(returning: token)
    }
}

@MainActor
private final class ChoresPartialFailureConnection: TodoServicing {
    struct Failure: Error, LocalizedError {
        var errorDescription: String? { "The first list is unavailable" }
    }

    var isCurrent = true
    var lists: [String: [TodoItem]] = [:]
    var failedReads: Set<String> = []
    private(set) var reads: [String] = []
    private(set) var actions = 0

    func todoItems(entityId: String) async throws -> [TodoItem] {
        reads.append(entityId)
        if failedReads.contains(entityId) { throw Failure() }
        return lists[entityId, default: []]
    }

    func callServiceForResponse(_ domain: String, _ service: String,
                                data: [String: any Sendable]) async throws -> JSONValue {
        actions += 1
        return .null
    }

    func callService(_ domain: String, _ service: String, data: [String: any Sendable]) async throws {
        actions += 1
    }

    func uploadAdminTodo(_ upload: AdminTodoUpload, accessToken: String) async throws {
        actions += 1
    }
}

/// The pages that moved from house configuration to the publication: a todo collection the document defines, one it only
/// names, its resident-dependent title, and the household controls the document places. Nothing here is family specific, so the
/// tests run unchanged on iPhone, iPhone Duo (folded and unfolded) and iPad.
@MainActor
final class ServerUITodoCollectionHostedTests: XCTestCase {
    private struct AdminTodoFixture {
        let original: ChoresConfig.TodoList
        let peer: ChoresConfig.TodoList
        let collection: UKServerUIChoresCollection
        let source: UKServerUITodoCollection
        let peerSource: UKServerUITodoCollection
        let service: HeldTodoEditService
        let add: UKServerUIFormFactory
    }

    private func providers(_ publication: ServerUICompositionPublication, user: String, entities: EntityStore = EntityStore(),
                           service: ChoresFixtureService? = nil,
                           people: [HouseConfig.Person]? = nil) throws -> (UKServerUIRecordProviders, ChoresFixtureService) {
        let service = service ?? ChoresFixtureService(store: entities, lists: ChoresFixtures.lists())
        let definition = UKServerUIRecordProviders.Definition(
            people: people ?? DemoHouse.config.chores.people, document: publication.document)
        let result = try UKServerUIRecordProviders(definition: definition, authenticatedUserID: user, service: service,
            recipes: FixtureRecipeService(delay: .zero), todos: TodoStore(service: service), store: entities,
            accessToken: { "synthetic" }, isCurrentSession: { true })
        return (result, service)
    }

    private func nodeJSON(provider: String) -> JSONValue {
        .object(["id": .string("node-" + provider), "type": "collection", "title": "Page", "layout": .object(["span": .number(1)]),
                 "props": .object(["providerId": .string(provider), "template": "todo", "loadingText": "Loading", "emptyText": "Empty"])])
    }

    /// A publication whose first page shows a todo collection node for `provider`, with `pages` defined as sources.
    private func publication(showing provider: String, defining pages: [ChoresConfig.Page]) throws -> ServerUICompositionPublication {
        var json = try ServerUITodoPublicationFixture.adding(pages, to: ServerUIRendererFixture.json())
        let components = try XCTUnwrap(json["document"]?["pages"]?.array?.first?["components"]?.array)
        json = try ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: .array(components + [nodeJSON(provider: provider)]))
        var capabilities = Set(try XCTUnwrap(json["capabilities"]?.array).compactMap(\.string))
        capabilities.insert("sh.collection@1")
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities", to: .array(capabilities.sorted().map(JSONValue.string)))
        return try ServerUIRendererFixture.publication(json)
    }

    private func fictionalList(_ id: String, users: [String] = []) -> ChoresConfig.TodoList {
        var list = DemoHouse.config.chores.pages[0].lists[0]
        list.title = "Fictional \(id)"
        list.entityId = "todo.demo_fictional_\(id)"
        list.completionScript = nil
        list.countBucket = nil
        list.hideCompleted = true
        list.hideWhenNoOpenItems = false
        list.userIds = users
        return list
    }

    private func fictionalPage(_ lists: [ChoresConfig.TodoList], action: ChoresConfig.AddAction = .assignedTask(defaultAssignee: "")) -> ChoresConfig.Page {
        .init(id: "fictional", title: "Fictional", lists: lists, emptyTitle: "None", emptyDescription: "None",
              addAction: action)
    }

    private func fictionalCollection(_ page: ChoresConfig.Page, viewer: String?, allowed: Bool = true,
                                     items: [String: [TodoItem]] = [:]) throws -> (UKServerUIChoresCollection, ChoresFixtureService) {
        let store = EntityStore()
        let service = ChoresFixtureService(store: store, lists: items)
        let todos = TodoStore(service: service)
        let model = ChoresModel(service: service, todos: todos, viewerUserId: viewer)
        let people = try ServerUITodoPeople(
            people: [.init(userId: "viewer-alpha", assignee: "1", name: "Alpha"),
                     .init(userId: "viewer-beta", assignee: "2", name: "Beta")],
            anyone: "Anyone", viewer: "You", unknownPrefix: "User")
        return (try .init(configuration: page, model: model, store: store, people: people, allowed: allowed), service)
    }

    private func heldCollection(_ lists: [ChoresConfig.TodoList], viewer: String,
                                items: [String: [TodoItem]],
                                hasTaskForm: Bool = true,
                                action: ChoresConfig.AddAction = .assignedTask(defaultAssignee: "")) throws
    -> (UKServerUIChoresCollection, HeldTodoEditService) {
        var page = fictionalPage(lists, action: action)
        page.hasTaskForm = hasTaskForm
        let store = EntityStore()
        let service = HeldTodoEditService(lists: items)
        let model = ChoresModel(service: service, todos: TodoStore(service: service), viewerUserId: viewer)
        let people = try ServerUITodoPeople(
            people: [.init(userId: "viewer-alpha", assignee: "1", name: "Alpha"),
                     .init(userId: "viewer-beta", assignee: "2", name: "Beta")],
            anyone: "Anyone", viewer: "You", unknownPrefix: "User")
        return (try .init(configuration: page, model: model, store: store, people: people), service)
    }

    private func adminTodoFixture(session: SessionGate,
                                  accessToken: @escaping @MainActor () async throws -> String) throws -> AdminTodoFixture {
        let original = fictionalList("admin_owner", users: ["viewer-alpha", "viewer-beta"])
        var peer = fictionalList("admin_peer", users: ["viewer-alpha", "viewer-beta"])
        peer.title = original.title
        let originalRecord = TodoItem(uid: "801--admin-owner", summary: "Original admin row")
        let peerRecord = TodoItem(uid: "802--admin-peer", summary: "Peer admin row")
        var page = fictionalPage([original, peer], action: .adminTodo(entityId: original.entityId))
        page.hasTaskForm = false
        let publication = try publication(showing: "records-" + page.id, defining: [page])
        let people = ["viewer-alpha", "viewer-beta"].enumerated().map { offset, viewer in
            HouseConfig.Person(
                key: viewer, name: offset == 0 ? "Alpha" : "Beta", haUserId: viewer,
                personEntityId: "person.\(viewer.replacingOccurrences(of: "-", with: "_"))",
                taskAssignee: String(offset + 1), soloTripId: String(offset + 1),
                seesAdminTodo: true,
                summaryLists: .init(overdue: "todo.\(viewer.replacingOccurrences(of: "-", with: "_"))_overdue",
                                    dueToday: "todo.\(viewer.replacingOccurrences(of: "-", with: "_"))_today",
                                    noDueDate: "todo.\(viewer.replacingOccurrences(of: "-", with: "_"))_no_due"))
        }
        let definition = UKServerUIRecordProviders.Definition(people: people, document: publication.document)
        let entities = EntityStore()
        let service = HeldTodoEditService(lists: [
            original.entityId: [originalRecord],
            peer.entityId: [peerRecord],
        ])
        let registry = try UKServerUIRecordProviders(
            definition: definition, authenticatedUserID: "viewer-alpha", service: service,
            recipes: FixtureRecipeService(delay: .zero), todos: TodoStore(service: service), store: entities,
            accessToken: accessToken, isCurrentSession: { session.current })
        let collection = try XCTUnwrap(
            registry.records.collections["records-" + page.id] as? UKServerUIChoresCollection)
        return try AdminTodoFixture(
            original: original, peer: peer, collection: collection,
            source: XCTUnwrap(collection.sources[original.entityId]),
            peerSource: XCTUnwrap(collection.sources[peer.entityId]),
            service: service,
            add: XCTUnwrap(registry.records.forms["records-" + page.id + "-add"]))
    }

    private func assigneeLabels(_ form: any ServerUIFormSession) throws -> [String] {
        let field = try XCTUnwrap(form.groups.flatMap(\.fields).first { $0.key == "assignee" })
        guard case .choice(let options) = field.rule else { throw ServerUIRecordFailure.invalidField }
        return options.map(\.label)
    }

    func testEditOpenKeepsStableSelectionAndDiscardsWithoutWrites() async throws {
        let list = fictionalList("stable", users: ["viewer-alpha"])
        let record = TodoItem(uid: "701--stable", summary: "Same-title task")
        let (collection, service) = try heldCollection([list], viewer: "viewer-alpha",
                                                       items: [list.entityId: [record]])
        let source = try XCTUnwrap(collection.sources[list.entityId])
        try await source.load()
        try collection.select(try XCTUnwrap(source.records.first))
        let started = expectation(description: "stable edit read held")
        service.onRead = { started.fulfill() }

        var result: Result<any ServerUIFormSession, any Error>?
        let opening = Task {
            do { result = .success(try await collection.editFactory.open()) }
            catch { result = .failure(error) }
        }
        await fulfillment(of: [started], timeout: 5)
        service.release()
        await opening.value
        let form = try XCTUnwrap(result).get()
        XCTAssertEqual(form.identity, .init(ownerId: list.entityId, recordId: record.identity))
        XCTAssertTrue(source.provider.isPinned)
        try form.discard()
        XCTAssertFalse(source.provider.isPinned)
        XCTAssertEqual(service.reads.count, 1)
        XCTAssertTrue(service.mutations.isEmpty)
        XCTAssertEqual(service.uploads, 0)
    }

    func testEditOpenKeepsSameListSelectionWhileItsProviderIsBusy() async throws {
        let list = fictionalList("record", users: ["viewer-alpha"])
        let first = TodoItem(uid: "701--first", summary: "Same-title task")
        let second = TodoItem(uid: "702--second", summary: "Same-title task")
        let (collection, service) = try heldCollection([list], viewer: "viewer-alpha",
                                                       items: [list.entityId: [first, second]])
        let source = try XCTUnwrap(collection.sources[list.entityId])
        try await source.load()
        try collection.select(try XCTUnwrap(source.records.first))
        let started = expectation(description: "first record edit read held")
        service.onRead = { started.fulfill() }

        var result: Result<any ServerUIFormSession, any Error>?
        let opening = Task {
            do { result = .success(try await collection.editFactory.open()) }
            catch { result = .failure(error) }
        }
        await fulfillment(of: [started], timeout: 5)
        let nextRecord = try XCTUnwrap(source.records.first { $0.id.hasSuffix(second.identity) })
        XCTAssertThrowsError(try collection.select(nextRecord)) {
            XCTAssertEqual($0 as? ServerUITodoProvider.Failure, .busy)
        }
        service.release()
        await opening.value
        let original = try XCTUnwrap(result).get()
        XCTAssertEqual(original.identity, .init(ownerId: list.entityId, recordId: first.identity))
        XCTAssertEqual(source.selected, first)
        try original.discard()
        XCTAssertFalse(source.provider.isPinned)
        XCTAssertTrue(service.mutations.isEmpty)
        XCTAssertEqual(service.uploads, 0)

        try collection.select(nextRecord)
        let resumed = expectation(description: "new record edit read held")
        service.onRead = { resumed.fulfill() }
        var nextResult: Result<any ServerUIFormSession, any Error>?
        let next = Task {
            do { nextResult = .success(try await collection.editFactory.open()) }
            catch { nextResult = .failure(error) }
        }
        await fulfillment(of: [resumed], timeout: 5)
        service.release()
        await next.value
        let form = try XCTUnwrap(nextResult).get()
        XCTAssertEqual(form.identity, .init(ownerId: list.entityId, recordId: second.identity))
        try form.discard()
        XCTAssertEqual(service.reads.count, 2)
        XCTAssertTrue(service.mutations.isEmpty)
        XCTAssertEqual(service.uploads, 0)
    }

    func testEditOpenRejectsSameTitleProviderChangeWithoutRetargetingPeer() async throws {
        var firstList = fictionalList("provider_first", users: ["viewer-alpha"])
        firstList.title = "Same-title list"
        var secondList = fictionalList("provider_second", users: ["viewer-alpha"])
        secondList.title = firstList.title
        let first = TodoItem(uid: "703--first", summary: "Same-title task")
        let peer = TodoItem(uid: "704--peer", summary: "Same-title task")
        let (collection, service) = try heldCollection(
            [firstList, secondList], viewer: "viewer-alpha",
            items: [firstList.entityId: [first], secondList.entityId: [peer]])
        let firstSource = try XCTUnwrap(collection.sources[firstList.entityId])
        let peerSource = try XCTUnwrap(collection.sources[secondList.entityId])
        try await firstSource.load()
        try await peerSource.load()
        try collection.select(try XCTUnwrap(firstSource.records.first))
        let started = expectation(description: "first provider edit read held")
        service.onRead = { started.fulfill() }

        var result: Result<any ServerUIFormSession, any Error>?
        let opening = Task {
            do { result = .success(try await collection.editFactory.open()) }
            catch { result = .failure(error) }
        }
        await fulfillment(of: [started], timeout: 5)
        try collection.select(try XCTUnwrap(peerSource.records.first))
        service.release()
        await opening.value
        do {
            _ = try XCTUnwrap(result).get()
            XCTFail("The old read retargeted or replaced the peer provider selection.")
        } catch {
            XCTAssertEqual(error as? ServerUIRecordFailure, .staleSelection)
        }
        XCTAssertEqual(firstSource.selected, first)
        XCTAssertEqual(peerSource.selected, peer)
        XCTAssertFalse(firstSource.provider.isPinned)
        XCTAssertFalse(peerSource.provider.isPinned)
        XCTAssertTrue(service.mutations.isEmpty)
        XCTAssertEqual(service.uploads, 0)

        let resumed = expectation(description: "peer provider edit read held")
        service.onRead = { resumed.fulfill() }
        var nextResult: Result<any ServerUIFormSession, any Error>?
        let next = Task {
            do { nextResult = .success(try await collection.editFactory.open()) }
            catch { nextResult = .failure(error) }
        }
        await fulfillment(of: [resumed], timeout: 5)
        service.release()
        await next.value
        let form = try XCTUnwrap(nextResult).get()
        XCTAssertEqual(form.identity, .init(ownerId: secondList.entityId, recordId: peer.identity))
        try form.discard()
        XCTAssertEqual(service.reads.count, 2)
        XCTAssertTrue(service.mutations.isEmpty)
        XCTAssertEqual(service.uploads, 0)
    }

    func testEditOpenRejectsViewerChangeEvenWhileSharedListRemainsAuthorized() async throws {
        let list = fictionalList("shared_viewer", users: ["viewer-alpha", "viewer-beta"])
        let record = TodoItem(uid: "705--shared-viewer", summary: "Same-title task")
        let (collection, service) = try heldCollection([list], viewer: "viewer-alpha",
                                                       items: [list.entityId: [record]])
        let source = try XCTUnwrap(collection.sources[list.entityId])
        try await source.load()
        try collection.select(try XCTUnwrap(source.records.first))
        let started = expectation(description: "shared-list edit read held")
        service.onRead = { started.fulfill() }

        var result: Result<any ServerUIFormSession, any Error>?
        let opening = Task {
            do { result = .success(try await collection.editFactory.open()) }
            catch { result = .failure(error) }
        }
        await fulfillment(of: [started], timeout: 5)
        collection.model.viewerUserId = "viewer-beta"
        service.release()
        await opening.value
        do {
            _ = try XCTUnwrap(result).get()
            XCTFail("A form built for Alpha was handed to Beta after the held read.")
        } catch {
            XCTAssertEqual(error as? ServerUIRecordFailure, .staleSelection)
        }
        XCTAssertEqual(source.selected, record)
        XCTAssertFalse(source.provider.isPinned)
        XCTAssertTrue(service.mutations.isEmpty)
        XCTAssertEqual(service.uploads, 0)

        collection.model.viewerUserId = "viewer-alpha"
        let resumed = expectation(description: "shared-list initiating viewer restored")
        service.onRead = { resumed.fulfill() }
        var nextResult: Result<any ServerUIFormSession, any Error>?
        let next = Task {
            do { nextResult = .success(try await collection.editFactory.open()) }
            catch { nextResult = .failure(error) }
        }
        await fulfillment(of: [resumed], timeout: 5)
        service.release()
        await next.value
        let form = try XCTUnwrap(nextResult).get()
        XCTAssertEqual(form.identity, .init(ownerId: list.entityId, recordId: record.identity))
        try form.discard()
        XCTAssertEqual(service.reads.count, 2)
        XCTAssertTrue(service.mutations.isEmpty)
        XCTAssertEqual(service.uploads, 0)
    }

    func testEditOpenRefusesViewerLossAndAllowsSubsequentAuthorizedOpen() async throws {
        let list = fictionalList("viewer", users: ["viewer-alpha"])
        let record = TodoItem(uid: "705--viewer", summary: "Same-title task")
        let (collection, service) = try heldCollection([list], viewer: "viewer-alpha",
                                                       items: [list.entityId: [record]])
        let source = try XCTUnwrap(collection.sources[list.entityId])
        try await source.load()
        try collection.select(try XCTUnwrap(source.records.first))
        let started = expectation(description: "authorized edit read held")
        service.onRead = { started.fulfill() }

        var result: Result<any ServerUIFormSession, any Error>?
        let opening = Task {
            do { result = .success(try await collection.editFactory.open()) }
            catch { result = .failure(error) }
        }
        await fulfillment(of: [started], timeout: 5)
        collection.model.viewerUserId = "viewer-beta"
        service.release()
        await opening.value
        do {
            _ = try XCTUnwrap(result).get()
            XCTFail("A viewer who lost list authorization received the held form.")
        } catch {
            XCTAssertEqual(error as? ServerUITodoProvider.Failure, .forbidden)
        }
        XCTAssertEqual(source.selected, record)
        XCTAssertFalse(source.provider.isPinned)
        XCTAssertTrue(service.mutations.isEmpty)
        XCTAssertEqual(service.uploads, 0)

        collection.model.viewerUserId = "viewer-alpha"
        let resumed = expectation(description: "restored viewer edit read held")
        service.onRead = { resumed.fulfill() }
        var nextResult: Result<any ServerUIFormSession, any Error>?
        let next = Task {
            do { nextResult = .success(try await collection.editFactory.open()) }
            catch { nextResult = .failure(error) }
        }
        await fulfillment(of: [resumed], timeout: 5)
        service.release()
        await next.value
        let form = try XCTUnwrap(nextResult).get()
        XCTAssertEqual(form.identity, .init(ownerId: list.entityId, recordId: record.identity))
        try form.discard()
        XCTAssertEqual(service.reads.count, 2)
        XCTAssertTrue(service.mutations.isEmpty)
        XCTAssertEqual(service.uploads, 0)
    }

    func testTaskEditSaveRefusesRevokedViewerAndRetriesItsCapturedOwnerAndRecord() async throws {
        let list = fictionalList("save_admission", users: ["viewer-alpha"])
        let record = TodoItem(uid: "706--save-admission", summary: "Same-title task")
        let (collection, service) = try heldCollection([list], viewer: "viewer-alpha",
                                                       items: [list.entityId: [record]])
        let source = try XCTUnwrap(collection.sources[list.entityId])
        try await source.load()
        try collection.select(try XCTUnwrap(source.records.first))
        let started = expectation(description: "save admission edit read held")
        service.onRead = { started.fulfill() }
        var result: Result<any ServerUIFormSession, any Error>?
        let opening = Task {
            do { result = .success(try await collection.editFactory.open()) }
            catch { result = .failure(error) }
        }
        await fulfillment(of: [started], timeout: 5)
        service.release()
        await opening.value
        let form = try XCTUnwrap(result).get()
        try form.set(.string("Retried Alpha rename"), group: "name", field: "name")
        try await source.load()
        XCTAssertTrue(source.provider.isPinned, "An unrelated read must not drop the retained edit ticket.")

        collection.model.viewerUserId = "viewer-beta"
        do {
            try await form.save()
            XCTFail("A revoked viewer saved a retained task form.")
        } catch {
            XCTAssertEqual(error as? ServerUITodoProvider.Failure, .forbidden)
        }
        XCTAssertTrue(form.hasChanges)
        XCTAssertTrue(source.provider.isPinned)
        XCTAssertTrue(service.mutations.isEmpty)
        XCTAssertTrue(service.mutationTargets.isEmpty)

        collection.model.viewerUserId = "viewer-alpha"
        try await form.save()
        XCTAssertFalse(source.provider.isPinned)
        XCTAssertEqual(service.mutations, ["donetick.update_task_form"])
        XCTAssertEqual(service.mutationTargets, ["\(list.entityId)|706"])
    }

    func testTaskEditRefusalDoesNotRetargetOrReleaseSameTitlePeerTicket() async throws {
        var firstList = fictionalList("mutation_first", users: ["viewer-alpha"])
        firstList.title = "Same-title list"
        var peerList = fictionalList("mutation_peer", users: ["viewer-alpha"])
        peerList.title = firstList.title
        let first = TodoItem(uid: "707--mutation-first", summary: "Same-title task")
        let peer = TodoItem(uid: "708--mutation-peer", summary: "Same-title task")
        let (collection, service) = try heldCollection(
            [firstList, peerList], viewer: "viewer-alpha",
            items: [firstList.entityId: [first], peerList.entityId: [peer]])
        let firstSource = try XCTUnwrap(collection.sources[firstList.entityId])
        let peerSource = try XCTUnwrap(collection.sources[peerList.entityId])
        try await firstSource.load()
        try await peerSource.load()
        try collection.select(try XCTUnwrap(firstSource.records.first))
        let firstStarted = expectation(description: "first task edit read held")
        service.onRead = { firstStarted.fulfill() }
        var firstResult: Result<any ServerUIFormSession, any Error>?
        let firstOpening = Task {
            do { firstResult = .success(try await collection.editFactory.open()) }
            catch { firstResult = .failure(error) }
        }
        await fulfillment(of: [firstStarted], timeout: 5)
        service.release()
        await firstOpening.value
        let firstForm = try XCTUnwrap(firstResult).get()
        try firstForm.set(.string("Must not retarget"), group: "name", field: "name")

        try collection.select(try XCTUnwrap(peerSource.records.first))
        let peerStarted = expectation(description: "peer task edit read held")
        service.onRead = { peerStarted.fulfill() }
        var peerResult: Result<any ServerUIFormSession, any Error>?
        let peerOpening = Task {
            do { peerResult = .success(try await collection.editFactory.open()) }
            catch { peerResult = .failure(error) }
        }
        await fulfillment(of: [peerStarted], timeout: 5)
        service.release()
        await peerOpening.value
        let peerForm = try XCTUnwrap(peerResult).get()
        XCTAssertTrue(firstSource.provider.isPinned && peerSource.provider.isPinned)

        do {
            try await firstForm.save()
            XCTFail("The first form retargeted its mutation to the selected peer.")
        } catch {
            XCTAssertEqual(error as? ServerUIRecordFailure, .staleSelection)
        }
        XCTAssertTrue(firstSource.provider.isPinned && peerSource.provider.isPinned)
        XCTAssertTrue(service.mutations.isEmpty)
        try firstForm.discard()
        XCTAssertFalse(firstSource.provider.isPinned)
        XCTAssertTrue(peerSource.provider.isPinned, "Discarding the refused form must not release its peer ticket.")
        try peerForm.discard()
        XCTAssertFalse(peerSource.provider.isPinned)
        XCTAssertTrue(service.mutationTargets.isEmpty)
    }

    func testPlainRenameAdmissionKeepsItsOwnerAndLeavesSelectedPeerUntouched() async throws {
        var firstList = fictionalList("plain_owner", users: ["viewer-alpha"])
        firstList.title = "Same-title list"
        var peerList = fictionalList("plain_peer", users: ["viewer-alpha"])
        peerList.title = firstList.title
        let original = TodoItem(uid: "711--plain-owner", summary: "Same-title item")
        let peer = TodoItem(uid: "712--plain-peer", summary: "Same-title item")
        let (collection, service) = try heldCollection(
            [firstList, peerList], viewer: "viewer-alpha",
            items: [firstList.entityId: [original], peerList.entityId: [peer]],
            hasTaskForm: false, action: .adminTodo(entityId: firstList.entityId))
        XCTAssertTrue(collection.configuration.editsAdminTodo)
        XCTAssertFalse(collection.configuration.hasTaskForm)
        let firstSource = try XCTUnwrap(collection.sources[firstList.entityId])
        let peerSource = try XCTUnwrap(collection.sources[peerList.entityId])
        try await firstSource.load()
        try await peerSource.load()
        try collection.select(try XCTUnwrap(firstSource.records.first))
        let form = try await collection.editFactory.open()
        try form.set(.string("Allowed rename"), group: original.identity, field: "name")

        try collection.select(try XCTUnwrap(peerSource.records.first))
        do {
            try await form.save()
            XCTFail("A plain rename saved after its original selection was replaced.")
        } catch {
            XCTAssertEqual(error as? ServerUIRecordFailure, .staleSelection)
        }
        XCTAssertTrue(form.hasChanges)
        XCTAssertEqual(firstSource.selected, original)
        XCTAssertEqual(peerSource.selected, peer)
        XCTAssertTrue(service.mutations.isEmpty)
        XCTAssertTrue(service.mutationTargets.isEmpty)
        XCTAssertTrue(service.reads.isEmpty)
        XCTAssertEqual(service.uploads, 0)

        try collection.select(try XCTUnwrap(firstSource.records.first))
        try await form.save()
        XCTAssertFalse(form.hasChanges)
        XCTAssertEqual(service.mutations, ["todo.update_item"])
        XCTAssertEqual(service.mutationTargets,
                       ["\(firstList.entityId)|\(original.identity)|Allowed rename"])
        XCTAssertEqual(peerSource.selected, peer)
        XCTAssertTrue(service.reads.isEmpty)
        XCTAssertEqual(service.uploads, 0)
    }

    func testTaskEditDeleteRefusesRevokedViewerAndRetriesCapturedConfirmation() async throws {
        let list = fictionalList("delete_admission", users: ["viewer-alpha"])
        let record = TodoItem(uid: "709--delete-admission", summary: "Same-title task")
        let (collection, service) = try heldCollection([list], viewer: "viewer-alpha",
                                                       items: [list.entityId: [record]])
        let source = try XCTUnwrap(collection.sources[list.entityId])
        try await source.load()
        try collection.select(try XCTUnwrap(source.records.first))
        let started = expectation(description: "delete admission edit read held")
        service.onRead = { started.fulfill() }
        var result: Result<any ServerUIFormSession, any Error>?
        let opening = Task {
            do { result = .success(try await collection.editFactory.open()) }
            catch { result = .failure(error) }
        }
        await fulfillment(of: [started], timeout: 5)
        service.release()
        await opening.value
        let form = try XCTUnwrap(try XCTUnwrap(result).get() as? any ServerUIDeletableFormSession)
        XCTAssertEqual(form.deletion?.name, "Same-title task")

        collection.model.viewerUserId = "viewer-beta"
        do {
            try await form.delete()
            XCTFail("A revoked viewer confirmed a retained task deletion.")
        } catch {
            XCTAssertEqual(error as? ServerUITodoProvider.Failure, .forbidden)
        }
        XCTAssertTrue(source.provider.isPinned)
        XCTAssertTrue(service.mutations.isEmpty)

        collection.model.viewerUserId = "viewer-alpha"
        try await form.delete()
        XCTAssertFalse(source.provider.isPinned)
        XCTAssertEqual(service.mutations, ["todo.remove_item"])
        XCTAssertEqual(service.mutationTargets, ["\(list.entityId)|\(record.identity)"])
    }

    func testRegistrySessionGuardRechecksAnOpenedTaskFormAtSaveAndDelete() async throws {
        let list = fictionalList("session_admission", users: ["viewer-alpha"])
        let record = TodoItem(uid: "710--session-admission", summary: "Same-title task")
        var page = fictionalPage([list])
        page.hasTaskForm = true
        let publication = try publication(showing: "records-" + page.id, defining: [page])
        let person = HouseConfig.Person(
            key: "viewer-alpha", name: "Alpha", haUserId: "viewer-alpha",
            personEntityId: "person.demo_viewer_alpha", taskAssignee: "1", soloTripId: "1",
            seesAdminTodo: false, summaryLists: .init(overdue: "todo.demo_fictional_overdue",
                                                     dueToday: "todo.demo_fictional_due_today",
                                                     noDueDate: "todo.demo_fictional_no_due_date"))
        let definition = UKServerUIRecordProviders.Definition(people: [person], document: publication.document)
        let entities = EntityStore()
        let service = HeldTodoEditService(lists: [list.entityId: [record]])
        let session = SessionGate()
        let registry = try UKServerUIRecordProviders(
            definition: definition, authenticatedUserID: "viewer-alpha", service: service,
            recipes: FixtureRecipeService(delay: .zero), todos: TodoStore(service: service), store: entities,
            accessToken: { "synthetic" }, isCurrentSession: { session.current })
        let collection = try XCTUnwrap(registry.records.collections["records-" + page.id] as? UKServerUIChoresCollection)
        let source = try XCTUnwrap(collection.sources[list.entityId])
        try await source.load()
        try collection.select(try XCTUnwrap(source.records.first))
        let factory = try XCTUnwrap(registry.records.forms["records-" + page.id + "-edit"])
        let started = expectation(description: "registry session edit read held")
        service.onRead = { started.fulfill() }
        var result: Result<any ServerUIFormSession, any Error>?
        let opening = Task {
            do { result = .success(try await factory.open()) }
            catch { result = .failure(error) }
        }
        await fulfillment(of: [started], timeout: 5)
        service.release()
        await opening.value
        let opened = try XCTUnwrap(result).get()
        let deletable = try XCTUnwrap(opened as? any ServerUIDeletableFormSession)
        try opened.set(.string("Registry retry"), group: "name", field: "name")

        session.current = false
        do {
            try await opened.save()
            XCTFail("A stale registry session saved an already-opened task form.")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        do {
            try await deletable.delete()
            XCTFail("A stale registry session used an already-captured deletion.")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertTrue(source.provider.isPinned && opened.hasChanges)
        XCTAssertTrue(service.mutations.isEmpty)

        session.current = true
        try await opened.save()
        XCTAssertFalse(source.provider.isPinned)
        XCTAssertEqual(service.mutationTargets, ["\(list.entityId)|710"])
    }

    func testRegistryAssignedTaskAddRetainsOriginalViewerAndListThroughSave() async throws {
        let alpha = fictionalList("add_alpha", users: ["viewer-alpha"])
        var beta = fictionalList("add_beta", users: ["viewer-beta"])
        beta.title = alpha.title
        let alphaRecord = TodoItem(uid: "712--add-alpha", summary: "Same-title task")
        let betaRecord = TodoItem(uid: "713--add-beta", summary: "Same-title task")
        var page = fictionalPage([alpha, beta], action: .assignedTask(defaultAssignee: "1"))
        page.hasTaskForm = true
        let publication = try publication(showing: "records-" + page.id, defining: [page])
        let people = [
            HouseConfig.Person(
                key: "viewer-alpha", name: "Alpha", haUserId: "viewer-alpha",
                personEntityId: "person.demo_viewer_alpha", taskAssignee: "1", soloTripId: "1",
                seesAdminTodo: false, summaryLists: .init(overdue: "todo.demo_alpha_overdue",
                                                         dueToday: "todo.demo_alpha_today",
                                                         noDueDate: "todo.demo_alpha_no_due")),
            HouseConfig.Person(
                key: "viewer-beta", name: "Beta", haUserId: "viewer-beta",
                personEntityId: "person.demo_viewer_beta", taskAssignee: "2", soloTripId: "2",
                seesAdminTodo: false, summaryLists: .init(overdue: "todo.demo_beta_overdue",
                                                         dueToday: "todo.demo_beta_today",
                                                         noDueDate: "todo.demo_beta_no_due")),
        ]
        let definition = UKServerUIRecordProviders.Definition(people: people, document: publication.document)
        let entities = EntityStore()
        let service = HeldTodoEditService(lists: [
            alpha.entityId: [alphaRecord],
            beta.entityId: [betaRecord],
        ])
        let session = SessionGate()
        let registry = try UKServerUIRecordProviders(
            definition: definition, authenticatedUserID: "viewer-alpha", service: service,
            recipes: FixtureRecipeService(delay: .zero), todos: TodoStore(service: service), store: entities,
            accessToken: { "synthetic" }, isCurrentSession: { session.current })
        let collection = try XCTUnwrap(registry.records.collections["records-" + page.id] as? UKServerUIChoresCollection)
        let alphaSource = try XCTUnwrap(collection.sources[alpha.entityId])
        let betaSource = try XCTUnwrap(collection.sources[beta.entityId])
        try await alphaSource.load()
        try await betaSource.load()
        try collection.select(try XCTUnwrap(alphaSource.records.first))
        let addFactory = try XCTUnwrap(registry.records.forms["records-" + page.id + "-add"])
        let form = try await addFactory.open()
        XCTAssertEqual(form.identity, .init(ownerId: alpha.entityId, recordId: "new"))
        let assignee = try XCTUnwrap(form.groups.flatMap(\.fields).first { $0.key == "assignee" })
        XCTAssertEqual(assignee.value, .string("1"))
        try form.set(.string("Retained assigned task"), group: "name", field: "name")

        session.current = false
        do {
            try await form.save()
            XCTFail("A stale registry session saved an already-opened Add draft.")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertTrue(form.hasChanges)
        XCTAssertTrue(service.mutations.isEmpty)

        session.current = true
        collection.model.viewerUserId = "viewer-beta"
        try collection.select(try XCTUnwrap(betaSource.records.first))
        do {
            try await form.save()
            XCTFail("A peer viewer saved another viewer's already-opened Add draft.")
        } catch {
            XCTAssertEqual(error as? ServerUITodoProvider.Failure, .forbidden)
        }
        XCTAssertTrue(form.hasChanges)
        XCTAssertEqual(form.identity, .init(ownerId: alpha.entityId, recordId: "new"))
        XCTAssertTrue(service.mutations.isEmpty)

        collection.model.viewerUserId = "viewer-alpha"
        try await form.save()
        XCTAssertEqual(service.mutations, ["donetick.create_task_form"])
        XCTAssertEqual(form.identity, .init(ownerId: alpha.entityId, recordId: "new"))
        XCTAssertEqual(betaSource.selected, betaRecord)
        XCTAssertFalse(form.hasChanges)
    }

    func testRegistryGroceryAddRetainsPrivateOwnerThroughCancelViewerLossAndSelection() async throws {
        let groceries = fictionalList("grocery_private", users: ["viewer-alpha"])
        var peer = fictionalList("grocery_private_peer", users: ["viewer-alpha"])
        peer.title = groceries.title
        let groceriesRecord = TodoItem(uid: "714--grocery-private", summary: "Grocery row")
        let peerRecord = TodoItem(uid: "715--grocery-peer", summary: "Peer row")
        var page = fictionalPage([groceries, peer], action: .groceryItem(entityId: groceries.entityId))
        page.hasTaskForm = false
        let publication = try publication(showing: "records-" + page.id, defining: [page])
        let people = [
            HouseConfig.Person(
                key: "viewer-alpha", name: "Alpha", haUserId: "viewer-alpha",
                personEntityId: "person.demo_viewer_alpha", taskAssignee: "1", soloTripId: "1",
                seesAdminTodo: false, summaryLists: .init(overdue: "todo.demo_alpha_overdue",
                                                         dueToday: "todo.demo_alpha_today",
                                                         noDueDate: "todo.demo_alpha_no_due")),
            HouseConfig.Person(
                key: "viewer-beta", name: "Beta", haUserId: "viewer-beta",
                personEntityId: "person.demo_viewer_beta", taskAssignee: "2", soloTripId: "2",
                seesAdminTodo: false, summaryLists: .init(overdue: "todo.demo_beta_overdue",
                                                         dueToday: "todo.demo_beta_today",
                                                         noDueDate: "todo.demo_beta_no_due")),
        ]
        let definition = UKServerUIRecordProviders.Definition(people: people, document: publication.document)
        let entities = EntityStore()
        let service = HeldTodoEditService(lists: [
            groceries.entityId: [groceriesRecord],
            peer.entityId: [peerRecord],
        ])
        let session = SessionGate()
        let registry = try UKServerUIRecordProviders(
            definition: definition, authenticatedUserID: "viewer-alpha", service: service,
            recipes: FixtureRecipeService(delay: .zero), todos: TodoStore(service: service), store: entities,
            accessToken: { "synthetic" }, isCurrentSession: { session.current })
        let collection = try XCTUnwrap(registry.records.collections["records-" + page.id] as? UKServerUIChoresCollection)
        let groceriesSource = try XCTUnwrap(collection.sources[groceries.entityId])
        let peerSource = try XCTUnwrap(collection.sources[peer.entityId])
        try await groceriesSource.load()
        try await peerSource.load()
        let factory = try XCTUnwrap(registry.records.forms["records-" + page.id + "-add"])
        let form = try await factory.open()
        XCTAssertEqual(form.identity, .init(ownerId: groceries.entityId, recordId: "new"))
        try form.set(.string("Retained grocery item"), group: "new", field: "name")
        try collection.select(try XCTUnwrap(peerSource.records.first))

        session.current = false
        do {
            try await form.save()
            XCTFail("A revoked session saved an already-opened grocery draft.")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertTrue(form.hasChanges)
        XCTAssertTrue(service.mutations.isEmpty)

        session.current = true
        collection.model.viewerUserId = "viewer-beta"
        do {
            try await form.save()
            XCTFail("An unauthorized viewer saved another viewer's grocery draft.")
        } catch {
            XCTAssertEqual(error as? ServerUITodoProvider.Failure, .forbidden)
        }
        XCTAssertTrue(form.hasChanges)
        XCTAssertTrue(service.mutations.isEmpty)

        collection.model.viewerUserId = "viewer-alpha"
        try await form.save()
        XCTAssertFalse(form.hasChanges)
        XCTAssertEqual(form.identity, .init(ownerId: groceries.entityId, recordId: "new"))
        XCTAssertEqual(peerSource.selected, peerRecord)
        XCTAssertEqual(service.mutations, ["todo.add_item"])
        XCTAssertEqual(service.mutationTargets, ["\(groceries.entityId)|Retained grocery item"])
    }

    func testRegistryGroceryAddRejectsAnotherAuthorizedViewerWithoutSharedMutableContext() async throws {
        let groceries = fictionalList("grocery_shared", users: ["viewer-alpha", "viewer-beta"])
        var peer = fictionalList("grocery_shared_peer", users: ["viewer-alpha", "viewer-beta"])
        peer.title = groceries.title
        let groceriesRecord = TodoItem(uid: "716--grocery-shared", summary: "Shared grocery row")
        let peerRecord = TodoItem(uid: "717--grocery-shared-peer", summary: "Shared peer row")
        var page = fictionalPage([groceries, peer], action: .groceryItem(entityId: groceries.entityId))
        page.hasTaskForm = false
        let publication = try publication(showing: "records-" + page.id, defining: [page])
        let people = [
            HouseConfig.Person(
                key: "viewer-alpha", name: "Alpha", haUserId: "viewer-alpha",
                personEntityId: "person.demo_viewer_alpha", taskAssignee: "1", soloTripId: "1",
                seesAdminTodo: false, summaryLists: .init(overdue: "todo.demo_alpha_overdue",
                                                         dueToday: "todo.demo_alpha_today",
                                                         noDueDate: "todo.demo_alpha_no_due")),
            HouseConfig.Person(
                key: "viewer-beta", name: "Beta", haUserId: "viewer-beta",
                personEntityId: "person.demo_viewer_beta", taskAssignee: "2", soloTripId: "2",
                seesAdminTodo: false, summaryLists: .init(overdue: "todo.demo_beta_overdue",
                                                         dueToday: "todo.demo_beta_today",
                                                         noDueDate: "todo.demo_beta_no_due")),
        ]
        let definition = UKServerUIRecordProviders.Definition(people: people, document: publication.document)
        let entities = EntityStore()
        let service = HeldTodoEditService(lists: [
            groceries.entityId: [groceriesRecord],
            peer.entityId: [peerRecord],
        ])
        let registry = try UKServerUIRecordProviders(
            definition: definition, authenticatedUserID: "viewer-alpha", service: service,
            recipes: FixtureRecipeService(delay: .zero), todos: TodoStore(service: service), store: entities,
            accessToken: { "synthetic" }, isCurrentSession: { true })
        let collection = try XCTUnwrap(registry.records.collections["records-" + page.id] as? UKServerUIChoresCollection)
        let groceriesSource = try XCTUnwrap(collection.sources[groceries.entityId])
        let peerSource = try XCTUnwrap(collection.sources[peer.entityId])
        try await groceriesSource.load()
        try await peerSource.load()
        let factory = try XCTUnwrap(registry.records.forms["records-" + page.id + "-add"])
        let alphaForm = try await factory.open()
        try alphaForm.set(.string("Alpha grocery draft"), group: "new", field: "name")
        try collection.select(try XCTUnwrap(peerSource.records.first))

        collection.model.viewerUserId = "viewer-beta"
        do {
            try await alphaForm.save()
            XCTFail("Another authorized viewer saved Alpha's retained grocery draft.")
        } catch {
            XCTAssertEqual(error as? ServerUIRecordFailure, .staleSelection)
        }
        XCTAssertTrue(alphaForm.hasChanges)
        XCTAssertTrue(service.mutations.isEmpty)

        let betaForm = try await factory.open()
        try betaForm.set(.string("Cancelled Beta draft"), group: "new", field: "name")
        try betaForm.discard()
        XCTAssertTrue(service.mutations.isEmpty)

        collection.model.viewerUserId = "viewer-alpha"
        try await alphaForm.save()
        XCTAssertFalse(alphaForm.hasChanges)
        XCTAssertEqual(alphaForm.identity, .init(ownerId: groceries.entityId, recordId: "new"))
        XCTAssertEqual(peerSource.selected, peerRecord)
        XCTAssertEqual(service.mutations, ["todo.add_item"])
        XCTAssertEqual(service.mutationTargets, ["\(groceries.entityId)|Alpha grocery draft"])
    }

    func testRegistryAdminTodoTextRefusesRetiredSessionAndViewerThenRetriesOriginalList() async throws {
        let session = SessionGate()
        let credentials = HeldCredentialSupplier()
        let fixture = try adminTodoFixture(session: session, accessToken: { try await credentials.token() })
        try await fixture.source.load()
        try await fixture.peerSource.load()
        let form = try await fixture.add.open()
        XCTAssertEqual(form.identity, .init(ownerId: fixture.original.entityId, recordId: "new"))
        try form.set(.string("Retained admin text"), group: "new", field: "name")
        try fixture.collection.select(try XCTUnwrap(fixture.peerSource.records.first))

        session.current = false
        do {
            try await form.save()
            XCTFail("A retired session saved a retained Admin To-Do text draft.")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertTrue(form.hasChanges)
        XCTAssertEqual(form.groups.flatMap(\.fields).first { $0.key == "name" }?.value,
                       .string("Retained admin text"))
        XCTAssertTrue(fixture.service.mutations.isEmpty)
        XCTAssertEqual(fixture.service.uploads, 0)
        XCTAssertEqual(credentials.requests, 0)

        session.current = true
        fixture.collection.model.viewerUserId = "viewer-beta"
        do {
            try await form.save()
            XCTFail("Another authorized viewer saved a retained Admin To-Do text draft.")
        } catch {
            XCTAssertEqual(error as? ServerUIRecordFailure, .staleSelection)
        }
        XCTAssertTrue(form.hasChanges)
        XCTAssertTrue(fixture.service.mutations.isEmpty)
        XCTAssertEqual(fixture.service.uploads, 0)
        XCTAssertEqual(credentials.requests, 0)

        fixture.collection.model.viewerUserId = "viewer-alpha"
        try await form.save()
        XCTAssertFalse(form.hasChanges)
        XCTAssertEqual(fixture.service.mutations, ["todo.add_item"])
        XCTAssertEqual(fixture.service.mutationTargets,
                       ["\(fixture.original.entityId)|Retained admin text"])
        XCTAssertEqual(fixture.peerSource.selected?.summary, "Peer admin row")
        XCTAssertEqual(fixture.service.uploads, 0)
        XCTAssertEqual(credentials.requests, 0)
    }

    func testRegistryAdminTodoAttachmentRechecksOwnerAfterHeldCredentialAwaitAndRetries() async throws {
        let session = SessionGate()
        let credentials = HeldCredentialSupplier()
        let fixture = try adminTodoFixture(session: session, accessToken: { try await credentials.token() })
        try await fixture.source.load()
        try await fixture.peerSource.load()
        let opened = try await fixture.add.open() as? any ServerUIAttachmentFormSession
        let form = try XCTUnwrap(opened)
        let image = AdminTodoUpload.Image(
            data: Data([0x53, 0x48, 0x00]), filename: "synthetic.png", mimeType: "image/png")
        try form.set(.string("Retained admin image"), group: "new", field: "name")
        try form.beginReadingImages()
        try form.finishReadingImages([image], failure: nil)
        try fixture.collection.select(try XCTUnwrap(fixture.peerSource.records.first))

        let firstRequest = expectation(description: "synthetic admin credential held")
        credentials.onRequest = { firstRequest.fulfill() }
        let refused = Task { @MainActor () -> (any Error)? in
            do {
                try await form.save()
                return nil
            } catch {
                return error
            }
        }
        await fulfillment(of: [firstRequest], timeout: 5)
        session.current = false
        credentials.release("synthetic-held")
        let refusedError = await refused.value
        let refusal = try XCTUnwrap(refusedError)
        XCTAssertTrue(refusal is CancellationError)
        XCTAssertTrue(form.hasChanges && !form.isBusy)
        XCTAssertEqual(form.images, [image])
        XCTAssertEqual(form.groups.flatMap(\.fields).first { $0.key == "name" }?.value,
                       .string("Retained admin image"))
        XCTAssertTrue(fixture.service.mutations.isEmpty)
        XCTAssertEqual(fixture.service.uploads, 0)
        XCTAssertEqual(credentials.requests, 1)

        session.current = true
        let retryRequest = expectation(description: "synthetic admin credential retry held")
        credentials.onRequest = { retryRequest.fulfill() }
        let retry = Task { @MainActor () -> (any Error)? in
            do {
                try await form.save()
                return nil
            } catch {
                return error
            }
        }
        await fulfillment(of: [retryRequest], timeout: 5)
        credentials.release("synthetic-retry")
        let retryError = await retry.value
        XCTAssertNil(retryError)
        XCTAssertFalse(form.hasChanges)
        XCTAssertEqual(form.images, [])
        XCTAssertEqual(fixture.service.uploads, 1)
        XCTAssertEqual(fixture.service.uploadedItems.map(\.entityId), [fixture.original.entityId])
        XCTAssertEqual(fixture.service.uploadedItems.first?.images, [image])
        XCTAssertEqual(fixture.service.uploadTokens, ["synthetic-retry"])
        XCTAssertEqual(fixture.peerSource.selected?.summary, "Peer admin row")
        XCTAssertTrue(fixture.service.mutations.isEmpty)
        XCTAssertEqual(credentials.requests, 2)

        let openedDiscard = try await fixture.add.open() as? any ServerUIAttachmentFormSession
        let discarded = try XCTUnwrap(openedDiscard)
        try discarded.set(.string("Discarded admin image"), group: "new", field: "name")
        try discarded.beginReadingImages()
        try discarded.finishReadingImages([image], failure: nil)
        try discarded.discard()
        XCTAssertFalse(discarded.hasChanges)
        XCTAssertEqual(discarded.images, [])
        XCTAssertEqual(fixture.service.uploads, 1)
        XCTAssertTrue(fixture.service.mutations.isEmpty)
        XCTAssertEqual(credentials.requests, 2)
    }

    /// The authored P003 senders and pure record transitions only; this fixture deliberately never constructs a view controller.
    func testP003AuthoredAddAndSelectedEditKeepExactProviderAndSelectionWithoutWrites() async throws {
        let apple = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fixture = try Data(contentsOf: apple.appendingPathComponent("Tests/HassCoreTests/ServerUITodoP003Publication.json"))
        let publication = try ServerUICompositionPublication.decode(fixture)
        let p003 = try XCTUnwrap(publication.document.pages.first { $0.surface.id == "P003" })
        let collectionNode = try XCTUnwrap(p003.surface.components.compactMap {
            if case .collection(let value) = $0 { value } else { nil }
        }.first)
        let pinned = try XCTUnwrap(p003.surface.components.compactMap {
            if case .pinnedActions(let value) = $0 { value } else { nil }
        }.first)
        func formProviderID(_ modal: ServerUICompositionDocument.Modal) -> String? {
            guard case .form(let form)? = modal.surface.components.first else { return nil }
            return form.providerId
        }
        XCTAssertEqual(collectionNode.providerId, "D693")
        guard case .some(.present(let editDestination, _, _)) = collectionNode.selection else {
            return XCTFail("P003 collection did not present S119.")
        }
        XCTAssertEqual(editDestination, "S119")
        XCTAssertEqual(pinned.searchProviderId, "D693")
        guard case .present(let addDestination, _, _) = pinned.items.first?.action else {
            return XCTFail("P003 pinned Add did not present S118.")
        }
        XCTAssertEqual(addDestination, "S118")
        XCTAssertEqual(formProviderID(try XCTUnwrap(publication.document.modals.first {
            $0.surface.id == "S118"
        })), "D693-add")
        XCTAssertEqual(formProviderID(try XCTUnwrap(publication.document.modals.first {
            $0.surface.id == "S119"
        })), "D693-edit")

        let eligibleViewer = "viewer-p003-eligible"
        let peerViewer = "viewer-p003-peer"
        let eligibleList = "todo.demo_p003_eligible"
        let peerList = "todo.demo_p003_peer"
        let eligibleRecord = TodoItem(uid: "701--p003-eligible", summary: "Same-title task")
        let peerRecord = TodoItem(uid: "702--p003-peer", summary: "Same-title task")
        func person(_ key: String, viewer: String, assignee: String) -> HouseConfig.Person {
            .init(key: key, name: key, haUserId: viewer, personEntityId: "person.\(key)",
                  taskAssignee: assignee, soloTripId: assignee, seesAdminTodo: false,
                  summaryLists: .init(overdue: "todo.\(key)_overdue",
                                      dueToday: "todo.\(key)_today",
                                      noDueDate: "todo.\(key)_no_due"))
        }
        let entities = EntityStore()
        let service = ChoresFixtureService(
            store: entities,
            lists: [eligibleList: [eligibleRecord], peerList: [peerRecord]])
        let (registry, recorded) = try providers(
            publication, user: eligibleViewer, entities: entities, service: service,
            people: [person("eligible", viewer: eligibleViewer, assignee: "1"),
                     person("peer", viewer: peerViewer, assignee: "2")])
        try registry.records.validate(publication.document)
        let collection = try XCTUnwrap(registry.records.collections["D693"] as? UKServerUIChoresCollection)
        let eligible = try XCTUnwrap(collection.sources[eligibleList])
        let peer = try XCTUnwrap(collection.sources[peerList])
        try await eligible.load()
        try await peer.load()
        XCTAssertEqual(eligible.provider.items?.map(\.summary), [eligibleRecord.summary])
        XCTAssertEqual(peer.provider.items?.map(\.summary), [peerRecord.summary])
        let selected = try XCTUnwrap(eligible.records.first)
        try collection.select(selected)

        let addFactory = try XCTUnwrap(registry.records.forms["D693-add"])
        let added = try await addFactory.open()
        XCTAssertEqual(added.identity, .init(ownerId: eligibleList, recordId: "new"))
        try added.set(.string("Discarded P003 add"), group: "name", field: "name")
        try added.discard()
        XCTAssertEqual(recorded.lastCall, "none", "Discarding S118 must not write.")

        let editFactory = try XCTUnwrap(registry.records.forms["D693-edit"])
        let edited = try await editFactory.open()
        XCTAssertEqual(edited.identity, .init(ownerId: eligibleList, recordId: eligibleRecord.identity))
        try edited.set(.string("Discarded P003 edit"), group: "name", field: "name")
        let editRead = recorded.lastCall
        XCTAssertEqual(editRead, "donetick.get_task")
        try edited.discard()
        XCTAssertEqual(recorded.lastCall, editRead, "Discarding S119 must retain a read-only trace.")

        let ineligible = try XCTUnwrap(peer.records.first)
        XCTAssertThrowsError(try collection.select(ineligible)) {
            XCTAssertEqual($0 as? ServerUITodoProvider.Failure, .forbidden)
        }
        let retained = try await editFactory.open()
        XCTAssertEqual(retained.identity, .init(ownerId: eligibleList, recordId: eligibleRecord.identity))
        try retained.discard()
        XCTAssertEqual(recorded.lastCall, "donetick.get_task", "Peer rejection retained the exact eligible selection.")
    }

    func testAssignedTaskAddResolvesTheCurrentViewerWithoutRetargetingAnEditSelection() async throws {
        let alpha = fictionalList("alpha", users: ["viewer-alpha"])
        var beta = fictionalList("beta", users: ["viewer-beta"])
        beta.title = alpha.title
        let (collection, service) = try fictionalCollection(
            fictionalPage([alpha, beta]), viewer: "viewer-alpha",
            items: [alpha.entityId: [.init(uid: "fictional-alpha-1", summary: "Same-title task")]])
        let source = try XCTUnwrap(collection.sources[alpha.entityId])
        try await source.load()
        try collection.select(try XCTUnwrap(source.records.first))
        let factory = try collection.addFactory
        XCTAssertEqual(factory.fields, UKServerUITodoCollection.taskFields)
        XCTAssertEqual(service.lastCall, "none", "Selection must not write.")

        collection.model.viewerUserId = "viewer-beta"
        let added = try await factory.open()
        XCTAssertEqual(added.identity.ownerId, beta.entityId)
        XCTAssertEqual(try assigneeLabels(added), ["Anyone", "Alpha", "You"])
        XCTAssertEqual(service.lastCall, "none", "Opening Add must not write.")
        try added.discard()

        let edit = collection.editFactory
        do { _ = try await edit.open(); XCTFail("A selected Alpha record must not retarget to Beta.") }
        catch { XCTAssertEqual(error as? ServerUITodoProvider.Failure, .forbidden) }
        XCTAssertEqual(service.lastCall, "none")
    }

    func testAssignedTaskAddUsesSharedAuthoredOrderAndCurrentOptions() async throws {
        let first = fictionalList("shared_first", users: ["viewer-alpha", "viewer-beta"])
        let second = fictionalList("shared_second", users: ["viewer-alpha", "viewer-beta"])
        let (collection, service) = try fictionalCollection(fictionalPage([first, second]), viewer: "viewer-alpha")
        let factory = try collection.addFactory

        collection.model.viewerUserId = "viewer-beta"
        let form = try await factory.open()
        XCTAssertEqual(form.identity.ownerId, first.entityId)
        XCTAssertEqual(try assigneeLabels(form), ["Anyone", "Alpha", "You"])
        XCTAssertEqual(service.lastCall, "none")
        try form.discard()
    }

    func testAssignedTaskAddKeepsItsShapeWhileUnknownAndAllowsThePublicList() async throws {
        let publicList = fictionalList("public")
        let (collection, service) = try fictionalCollection(fictionalPage([publicList]), viewer: nil)
        let factory = try collection.addFactory
        XCTAssertEqual(factory.fields, UKServerUITodoCollection.taskFields)

        let unknown = try await factory.open()
        XCTAssertEqual(unknown.identity.ownerId, publicList.entityId)
        XCTAssertEqual(try assigneeLabels(unknown), ["Anyone", "Alpha", "Beta"])
        try unknown.discard()

        collection.model.viewerUserId = "viewer-beta"
        let known = try await factory.open()
        XCTAssertEqual(known.identity.ownerId, publicList.entityId)
        XCTAssertEqual(try assigneeLabels(known), ["Anyone", "Alpha", "You"])
        XCTAssertEqual(service.lastCall, "none")
        try known.discard()
    }

    func testAssignedTaskAddRefusesRoleLossAllowedLossAndFixedTargetsWithoutWrites() async throws {
        let alpha = fictionalList("refusal_alpha", users: ["viewer-alpha"])
        let beta = fictionalList("refusal_beta", users: ["viewer-beta"])
        let (privateCollection, privateService) = try fictionalCollection(fictionalPage([alpha]), viewer: "viewer-alpha")
        let privateFactory = try privateCollection.addFactory
        privateCollection.model.viewerUserId = "viewer-beta"
        do { _ = try await privateFactory.open(); XCTFail("A viewer with no allowed list opened Add.") }
        catch { XCTAssertEqual(error as? ServerUITodoProvider.Failure, .forbidden) }
        XCTAssertEqual(privateService.lastCall, "none")

        let (unknownCollection, unknownService) = try fictionalCollection(fictionalPage([alpha]), viewer: nil)
        let unknownFactory = try unknownCollection.addFactory
        XCTAssertEqual(unknownFactory.fields, UKServerUITodoCollection.taskFields, "Shape exists before a viewer is eligible.")
        do { _ = try await unknownFactory.open(); XCTFail("An unknown viewer opened a private list.") }
        catch { XCTAssertEqual(error as? ServerUITodoProvider.Failure, .forbidden) }
        XCTAssertEqual(unknownService.lastCall, "none")

        let (disallowedCollection, disallowedService) = try fictionalCollection(
            fictionalPage([fictionalList("disallowed")]), viewer: "viewer-alpha", allowed: false)
        let disallowedFactory = try disallowedCollection.addFactory
        do { _ = try await disallowedFactory.open(); XCTFail("A disallowed page opened Add.") }
        catch { XCTAssertEqual(error as? ServerUITodoProvider.Failure, .forbidden) }
        XCTAssertEqual(disallowedService.lastCall, "none")

        for action in [ChoresConfig.AddAction.groceryItem(entityId: alpha.entityId),
                       .adminTodo(entityId: alpha.entityId)] {
            let (fixed, service) = try fictionalCollection(fictionalPage([alpha, beta], action: action), viewer: "viewer-alpha")
            let factory = try fixed.addFactory
            fixed.model.viewerUserId = "viewer-beta"
            do { _ = try await factory.open(); XCTFail("A fixed Add target retargeted after its viewer changed.") }
            catch { XCTAssertEqual(error as? ServerUITodoProvider.Failure, .forbidden) }
            XCTAssertEqual(service.lastCall, "none")
        }
    }

    func testACollectionTheDocumentNamesButDoesNotDefineIsInertEvenWhenTheHouseDefinesThePage() async throws {
        let source = HouseConfigSource()
        source.set(DemoHouse.config)
        try await HouseConfigSource.$scoped.withValue(source) {
            let person = try XCTUnwrap(DemoHouse.config.chores.people.first)
            let page = try XCTUnwrap(DemoHouse.config.chores.pages.first)
            let (registry, service) = try providers(publication(showing: "records-" + page.id, defining: []), user: person.haUserId)
            let collection = try XCTUnwrap(registry.records.collections["records-" + page.id])
            XCTAssertTrue(collection is UKServerUIAbsentTodoCollection, "House layout must not fill in a page the publication lacks.")
            try await collection.load()
            XCTAssertTrue(collection.records.isEmpty)
            XCTAssertNil(collection.error)
            XCTAssertEqual(collection.navigationTitle, "")
            XCTAssertEqual(service.lastCall, "none", "An absent collection must not call a service.")
        }
    }

    func testADefinedCollectionComesFromThePublicationNotFromTheHouse() async throws {
        let source = HouseConfigSource()
        source.set(DemoHouse.config)
        try await HouseConfigSource.$scoped.withValue(source) {
            let person = try XCTUnwrap(DemoHouse.config.chores.people.first)
            var page = try XCTUnwrap(DemoHouse.config.chores.pages.first(where: { $0.lists.count > 1 }))
            page.title = "Published Title"
            page.lists = [page.lists[0]]
            let (registry, _) = try providers(publication(showing: "records-" + page.id, defining: [page]), user: person.haUserId)
            let collection = try XCTUnwrap(registry.records.collections["records-" + page.id] as? UKServerUIChoresCollection)
            XCTAssertEqual(collection.configuration.title, "Published Title")
            XCTAssertEqual(collection.configuration.lists.map(\.entityId), [page.lists[0].entityId],
                           "The page's lists are the document's, not the house's.")
        }
    }

    func testAFailedListLoadsLaterListsKeepsItsDiagnosticAndRecoversObservation() async throws {
        let source = HouseConfigSource()
        source.set(DemoHouse.config)
        try await HouseConfigSource.$scoped.withValue(source) {
            var match: (String, ChoresConfig.Page)?
            for person in DemoHouse.config.chores.people {
                for authored in DemoHouse.config.chores.pages {
                    let visible = authored.lists.filter { $0.userIds.isEmpty || $0.userIds.contains(person.haUserId) }
                    guard visible.count >= 2 else { continue }
                    var page = authored
                    page.lists = Array(visible.prefix(2))
                    match = (person.haUserId, page)
                    break
                }
                if match != nil { break }
            }
            let (viewer, page) = try XCTUnwrap(match)
            let first = try XCTUnwrap(page.lists.first)
            let later = try XCTUnwrap(page.lists.last)
            let entities = EntityStore()
            entities.apply(page.lists.map { EntityState(entityId: $0.entityId, state: "1") })
            let connection = ChoresPartialFailureConnection()
            connection.failedReads = [first.entityId]
            connection.lists = [
                first.entityId: [TodoItem(uid: "failed-list-item", summary: "Recovered")],
                later.entityId: [TodoItem(uid: "healthy-list-item", summary: "Loaded later")],
            ]
            let publication = try publication(showing: "records-" + page.id, defining: [page])
            let definition = UKServerUIRecordProviders.Definition(people: DemoHouse.config.chores.people,
                                                                   document: publication.document)
            let registry = try UKServerUIRecordProviders(definition: definition, authenticatedUserID: viewer,
                service: connection, recipes: FixtureRecipeService(delay: .zero), todos: TodoStore(service: connection),
                store: entities, accessToken: { "synthetic" }, isCurrentSession: { connection.isCurrent })
            let collection = try XCTUnwrap(registry.records.collections["records-" + page.id] as? UKServerUIChoresCollection)

            try await collection.load()

            XCTAssertEqual(connection.reads, page.lists.map(\.entityId))
            XCTAssertEqual(collection.records.compactMap {
                if case .todo(let item, _) = $0 { item.summary } else { nil }
            }, ["Loaded later"])
            XCTAssertEqual(collection.error, ServerUITodoProvider.Failure.service("diagnostic").localizedDescription)
            XCTAssertEqual(connection.actions, 0)

            entities.apply([EntityState(entityId: later.entityId, state: "2")])
            let unrelatedReload = await FeatureHost.settleAsync(until: {
                connection.reads.count { $0 == later.entityId } == 2
            })
            XCTAssertTrue(unrelatedReload, "The later list's live state is still observed after a different list failed.")
            XCTAssertNotNil(collection.error, "A successful unrelated reload must not clear the failed list's diagnostic.")

            connection.failedReads.remove(first.entityId)
            entities.apply([EntityState(entityId: first.entityId, state: "2")])
            let recovered = await FeatureHost.settleAsync(until: {
                connection.reads.count { $0 == first.entityId } == 2 && collection.error == nil
            })
            XCTAssertTrue(recovered, "Changing the failed list retries it and clears only that list's failure.")
            XCTAssertEqual(collection.records.compactMap {
                if case .todo(let item, _) = $0 { item.summary } else { nil }
            }, ["Recovered", "Loaded later"])

            connection.isCurrent = false
            let staleReads = connection.reads
            entities.apply([EntityState(entityId: later.entityId, state: "3")])
            await FeatureHost.settleAsync(0.2)
            XCTAssertEqual(connection.reads, staleReads, "A stale session does not reload against another user's connection.")
            do {
                try await collection.load()
                XCTFail("A stale session loaded a collection")
            } catch {
                XCTAssertTrue(error is CancellationError)
            }
            XCTAssertEqual(connection.reads, staleReads)
            let add = try XCTUnwrap(registry.records.forms["records-" + page.id + "-add"])
            do {
                _ = try await add.open()
                XCTFail("A stale session opened an action")
            } catch {
                XCTAssertTrue(error is CancellationError)
            }
            XCTAssertEqual(connection.actions, 0)
        }
    }

    func testTheNavigationTitleFollowsTheViewerWhenThePageIsAResidentsOwn() throws {
        let source = HouseConfigSource()
        source.set(DemoHouse.config)
        try HouseConfigSource.$scoped.withValue(source) {
            let people = DemoHouse.config.chores.people
            XCTAssertGreaterThanOrEqual(people.count, 2)
            var page = try XCTUnwrap(DemoHouse.config.chores.pages.first)
            page.resident = Resident(key: people[0].key)
            let publication = try publication(showing: "records-" + page.id, defining: [page])
            let own = try providers(publication, user: people[0].haUserId).0
            let other = try providers(publication, user: people[1].haUserId).0
            XCTAssertEqual(try XCTUnwrap(own.records.collections["records-" + page.id]).navigationTitle, "Your " + page.title)
            XCTAssertEqual(try XCTUnwrap(other.records.collections["records-" + page.id]).navigationTitle, page.title)
        }
    }

    func testHouseholdProviderOffersExactlyTheControlsTheDocumentPlaces() throws {
        var json = try ServerUIRendererFixture.json()
        json = try ServerUIRendererFixture.changing(json, path: "/capabilities",
            to: .array((ServerUICompositionPublication.firstSliceCapabilities + ["sh.settings-controls@1"]).sorted().map(JSONValue.string)))
        let sources = try XCTUnwrap(json["document"]?["dataSources"]?.array)
        json = try ServerUIRendererFixture.changing(json, path: "/document/dataSources", to: .array(sources + [
            .object(["id": "settings", "kind": "model", "model": "settings-provider@1",
                     "inputs": .object(["providerId": "household", "domain": "household"])])]))
        func control(_ id: String, kind: String, item: String) -> JSONValue {
            .object(["id": .string(id), "title": .string(id), "type": "settings-control", "layout": .object(["span": .number(1)]),
                     "icon": .object(["type": "sf-symbol", "name": "lightbulb", "rendering": "canonical", "unavailable": "reject"]),
                     "props": .object(["sourceId": "settings", "kind": .string(kind), "item": .string(item), "subtitle": ""])])
        }
        let placed = [control("lamp", kind: "household-toggle", item: "switch.demo_lamp"),
                      control("car", kind: "household-read-only", item: "sensor.demo_car")]
        let components = try XCTUnwrap(json["document"]?["pages"]?.array?.first?["components"]?.array)
        let withControls = try ServerUIRendererFixture.publication(
            ServerUIRendererFixture.changing(json, path: "/document/pages/0/components", to: .array(components + placed)))
        let controls = withControls.document.settingsControls(overProvider: "household")
        XCTAssertEqual(controls.map(\.item), ["switch.demo_lamp", "sensor.demo_car"])
        let bare = try ServerUIRendererFixture.publication(json)
        let none = try UKServerUIHouseholdProviders.household(id: "household", configuration: DemoHouse.config, document: bare.document,
            store: EntityStore(), caller: LoggingResponder(), current: { true })
        XCTAssertTrue(controls.allSatisfy { !none.accepts($0) }, "With no controls placed, the house offers nothing.")
        let built = try UKServerUIHouseholdProviders.household(id: "household", configuration: DemoHouse.config, document: withControls.document,
            store: EntityStore(), caller: LoggingResponder(), current: { true })
        XCTAssertTrue(controls.allSatisfy(built.accepts), "Every control the document places over the provider is offered.")
    }
}
