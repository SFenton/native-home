#if os(iOS)
import HassCore
import Observation

// MARK: - Canonical multi-list Chores projection

/// Combines the existing page projection and shared TodoStore, never whole feature controllers.
@MainActor @Observable
final class UKServerUIChoresCollection: UKServerUICollectionSource {
    let configuration: ChoresConfig.Page
    let model: ChoresModel
    let store: EntityStore
    let template = ServerUICompositionDocument.Collection.Template.todo
    var searchText = ""
    /// One todo source per configured list, keyed by list entity id. Internal so tests reach the provider the page owns.
    let sources: [String: UKServerUITodoCollection]
    private var selected: UKServerUITodoCollection?
    private let people: ServerUITodoPeople
    @ObservationIgnored private let bag = UKObservationBag()
    @ObservationIgnored private var loadKeys: [String: TodoReloadKey] = [:]
    @ObservationIgnored private var observing = false
    private var loadFailures: [String: String] = [:]
    private var summaryTab: SummaryTab?
    private let allowed: Bool
    private let personalization: ServerUICompositionDocument.TodoCollection.Personalization?
    @ObservationIgnored private let isCurrentSession: @Sendable @MainActor () -> Bool

    /// The caller passes only `ServerUISummaryScope.lists(for:)` for the authenticated viewer.
    convenience init(summary tab: SummaryTab, lists: [ChoresConfig.TodoList],
                     model: ChoresModel, store: EntityStore, people: ServerUITodoPeople,
                     isCurrentSession: @escaping @Sendable @MainActor () -> Bool = { true }) throws {
        guard tab == .overdue || tab == .upcoming else { throw ServerUIRecordFailure.invalidValue }
        let copy = ProfileSummary.choresEmpty(tab, vacationMode: false)
        let page = ChoresConfig.Page(id: "summary-" + tab.id, title: tab.title, lists: lists, emptyTitle: copy.title,
            emptyDescription: copy.description, hasTaskForm: true, addAction: .assignedTask(defaultAssignee: ""))
        try self.init(configuration: page, model: model, store: store, people: people,
                      isCurrentSession: isCurrentSession)
        summaryTab = tab
    }

    init(configuration: ChoresConfig.Page, model: ChoresModel, store: EntityStore, people: ServerUITodoPeople,
         personalization: ServerUICompositionDocument.TodoCollection.Personalization? = nil, allowed: Bool = true,
         isCurrentSession: @escaping @Sendable @MainActor () -> Bool = { true }) throws {
        guard !configuration.lists.isEmpty, Set(configuration.lists.map(\.entityId)).count == configuration.lists.count else {
            throw ServerUIRecordFailure.missingProvider
        }
        self.configuration = configuration; self.model = model; self.store = store; self.people = people
        self.allowed = allowed
        self.personalization = personalization
        self.isCurrentSession = isCurrentSession
        var sources: [String: UKServerUITodoCollection] = [:]
        let createsTask: Bool
        if case .assignedTask = configuration.addAction { createsTask = true }
        else { createsTask = false }
        for list in configuration.lists {
            let canAdd = !configuration.hasTaskForm || configuration.editsAdminTodo
            let provider = ServerUITodoProvider(configuration: try .init(entityId: list.entityId,
                completionScript: list.completionScript, hideCompleted: list.hideCompleted,
                canRename: configuration.editsAdminTodo, canDelete: configuration.deletesItems,
                canAdd: canAdd, canCreateTask: configuration.hasTaskForm || createsTask,
                canEditTask: configuration.hasTaskForm,
                allowsAttachments: configuration.editsAdminTodo && canAdd),
                store: model.todos, service: model.service)
            sources[list.entityId] = UKServerUITodoCollection(provider)
        }
        self.sources = sources
    }

    var sections: [UKServerUIRecordSection] {
        guard allowed else { return [] }
        return TodoPageLayout.sections(for: configuration, viewerUserId: model.viewerUserId, store: store, todos: model.todos)
            .filter(\.isShown).compactMap { section in
                guard let source = sources[section.list.entityId] else { return nil }
                let rows = source.records.filter {
                    if case .todo(let item, _) = $0 { return searchText.isEmpty || item.displayTitle.localizedCaseInsensitiveContains(searchText) }
                    return false
                }
                return .init(id: section.list.entityId, title: configuration.hideListHeaders ? nil : section.list.title, records: rows)
            }
    }
    var records: [UKServerUIRecord] { sections.flatMap(\.records) }
    var emptyState: (title: String, message: String, symbol: String)? {
        if let summaryTab {
            let copy = ProfileSummary.choresEmpty(summaryTab, vacationMode: store.entity(ChoresConfig.vacationModeEntityId).state?.state == "on")
            return (copy.title, copy.description, "checklist")
        }
        return (configuration.emptyTitle, configuration.emptyDescription(viewer: model.viewer,
            vacationModeOn: store.entity(ChoresConfig.vacationModeEntityId).state?.state == "on"), "checklist")
    }
    var loading: Bool { visibleSources.contains { $0.loading } }
    var error: String? {
        guard allowed else { return ServerUITodoProvider.Failure.forbidden.localizedDescription }
        for source in visibleSources {
            let id = source.provider.configuration.entityId
            if let failure = loadFailures[id] ?? source.error { return failure }
        }
        return nil
    }
    var hasPendingIntent: Bool { sources.values.contains(where: \.hasPendingIntent) }
    var isPinned: Bool { sources.values.contains(where: \.isPinned) }
    var hasMore: Bool { false }
    var showsSearch: Bool { false }
    /// The authored title, or the resident variant once the signed-in person is known.
    var navigationTitle: String? {
        guard let personalization, let viewer = model.viewer else { return configuration.title }
        return viewer.key == personalization.residentId ? personalization.ownTitle : personalization.otherTitle
    }
    private var visibleSources: [UKServerUITodoCollection] {
        guard allowed else { return [] }
        return configuration.lists.filter { $0.isVisible(to: model.viewerUserId, openItems: store.entity($0.entityId).state,
            keepsOpen: !model.todos.controller(for: $0.entityId).recentlyCompleted.isEmpty) }.compactMap { sources[$0.entityId] }
    }
    func load() async throws {
        guard allowed else { throw ServerUITodoProvider.Failure.forbidden }
        try checkCurrentSession()
        await model.refreshViewer()
        try checkCurrentSession()
        let visible = visibleSources
        var loadedAny = false
        var firstFailure: ServerUITodoProvider.Failure?
        for source in visible {
            try checkCurrentSession()
            let id = source.provider.configuration.entityId
            do {
                try await source.load()
                try checkCurrentSession()
                loadFailures[id] = nil
                loadedAny = true
            } catch {
                try checkCurrentSession()
                guard let failure = error as? ServerUITodoProvider.Failure,
                      case .service = failure else { throw error }
                loadFailures[id] = failure.localizedDescription
                if firstFailure == nil { firstFailure = failure }
            }
        }
        try checkCurrentSession()
        if !observing {
            observing = true
            for source in visibleSources {
                let id = source.provider.configuration.entityId
                loadKeys[id] = TodoReloadKey(entity: store.entity(id).state, version: 0)
            }
            bag.observe { [weak self] in self?.syncLoads() }
        }
        if !visible.isEmpty, !loadedAny, let firstFailure { throw firstFailure }
    }
    private func syncLoads() {
        guard isCurrentSession() else { return }
        for list in configuration.lists where list.isVisible(to: model.viewerUserId, openItems: store.entity(list.entityId).state) {
            guard let source = sources[list.entityId], !source.hasPendingIntent else { continue }
            let key = TodoReloadKey(entity: store.entity(list.entityId).state, version: 0)
            guard loadKeys[list.entityId] != key else { continue }
            loadKeys[list.entityId] = key
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    try self.checkCurrentSession()
                    try await source.load()
                    try self.checkCurrentSession()
                    self.loadFailures[list.entityId] = nil
                } catch {
                    guard !Task.isCancelled, self.isCurrentSession() else { return }
                    self.loadFailures[list.entityId] = error.localizedDescription
                }
            }
        }
    }
    private func checkCurrentSession() throws {
        try Task.checkCancellation()
        guard isCurrentSession() else { throw CancellationError() }
    }
    func loadMore() async throws { throw ServerUIRecordFailure.invalidValue }
    func select(_ record: UKServerUIRecord) throws {
        guard case .todo(_, let provider) = record, let source = sources[provider.configuration.entityId] else { throw ServerUIRecordFailure.staleSelection }
        try authorize(source)
        try source.select(record)
        selected = source
    }
    var editFactory: UKServerUIFormFactory {
        let fields = configuration.hasTaskForm ? UKServerUITodoCollection.taskFields
            : ["name": ServerUICompositionDocument.Form.Control.text]
        return .init(fields: fields, selectionOnly: false) { [self] in
            guard let source = selected, let record = source.selected else {
                throw ServerUIRecordFailure.staleSelection
            }
            let viewerUserId = model.viewerUserId
            let admission: @Sendable @MainActor () throws -> Void = { [self] in
                guard isCurrentSession() else { throw CancellationError() }
                try authorize(source)
                guard model.viewerUserId == viewerUserId, selected === source,
                      sources[source.provider.configuration.entityId] === source, source.selected == record else {
                    throw ServerUIRecordFailure.staleSelection
                }
            }
            try admission()
            let form = try await (configuration.hasTaskForm
                ? source.taskFactory(editing: true, people: people, viewerUserId: viewerUserId, admission: admission)
                : source.textFactory(editing: true, admission: admission)).open()
            do {
                try admission()
                guard form.identity == .init(ownerId: source.provider.configuration.entityId,
                                             recordId: record.identity) else {
                    throw ServerUIRecordFailure.staleSelection
                }
                return form
            } catch {
                try form.discard()
                throw error
            }
        }
    }
    var addFactory: UKServerUIFormFactory {
        get throws {
            switch configuration.addAction {
            case .assignedTask(let assignee):
                return .init(fields: UKServerUITodoCollection.taskFields, selectionOnly: false) { [self] in
                    let viewerUserId = model.viewerUserId
                    guard allowed, let list = configuration.assignedTaskList(for: viewerUserId),
                          let source = sources[list.entityId] else {
                        throw ServerUITodoProvider.Failure.forbidden
                    }
                    let admission: @Sendable @MainActor () throws -> Void = { [self] in
                        guard isCurrentSession() else { throw CancellationError() }
                        try authorize(source)
                        guard model.viewerUserId == viewerUserId,
                              configuration.assignedTaskList(for: viewerUserId) == list,
                              sources[list.entityId] === source else {
                            throw ServerUIRecordFailure.staleSelection
                        }
                    }
                    try admission()
                    let form = try await source.taskFactory(
                        editing: false, people: people, viewerUserId: viewerUserId,
                        defaultAssignee: assignee, admission: admission).open()
                    do {
                        try admission()
                        guard form.identity == .init(ownerId: list.entityId, recordId: "new") else {
                            throw ServerUIRecordFailure.staleSelection
                        }
                        return form
                    } catch {
                        try form.discard()
                        throw error
                    }
                }
            case .groceryItem(let id):
                guard let list = configuration.lists.first(where: { $0.entityId == id }),
                      let source = sources[id] else {
                    throw ServerUIRecordFailure.missingProvider
                }
                return .init(fields: ["name": .text], selectionOnly: false) { [self] in
                    let viewerUserId = model.viewerUserId
                    let admission: @Sendable @MainActor () throws -> Void = { [self] in
                        guard isCurrentSession() else { throw CancellationError() }
                        try authorize(source)
                        guard model.viewerUserId == viewerUserId,
                              configuration.lists.first(where: { $0.entityId == id }) == list,
                              sources[id] === source else {
                            throw ServerUIRecordFailure.staleSelection
                        }
                    }
                    try admission()
                    let form = try await source.textFactory(editing: false, admission: admission).open()
                    do {
                        try admission()
                        guard form.identity == .init(ownerId: list.entityId, recordId: "new") else {
                            throw ServerUIRecordFailure.staleSelection
                        }
                        return form
                    } catch {
                        try form.discard()
                        throw error
                    }
                }
            case .adminTodo(let id):
                guard let list = configuration.lists.first(where: { $0.entityId == id }),
                      let source = sources[id] else {
                    throw ServerUIRecordFailure.missingProvider
                }
                return .init(fields: ["name": .multiline, "images": .attachment], selectionOnly: false) { [self] in
                    let viewerUserId = model.viewerUserId
                    let admission: @Sendable @MainActor () throws -> Void = { [self] in
                        guard isCurrentSession() else { throw CancellationError() }
                        try authorize(source)
                        guard model.viewerUserId == viewerUserId,
                              configuration.lists.first(where: { $0.entityId == id }) == list,
                              sources[id] === source else {
                            throw ServerUIRecordFailure.staleSelection
                        }
                    }
                    try admission()
                    let form = try await source.adminFactory(
                        accessToken: model.accessToken, admission: admission).open()
                    do {
                        try admission()
                        guard form.identity == .init(ownerId: id, recordId: "new") else {
                            throw ServerUIRecordFailure.staleSelection
                        }
                        return form
                    } catch {
                        try form.discard()
                        throw error
                    }
                }
            }
        }
    }

    private func authorize(_ source: UKServerUITodoCollection) throws {
        guard allowed, let list = configuration.lists.first(where: { $0.entityId == source.provider.configuration.entityId }),
              list.userIds.isEmpty || list.userIds.contains(model.viewerUserId ?? "") else {
            throw ServerUITodoProvider.Failure.forbidden
        }
    }

}
#endif
