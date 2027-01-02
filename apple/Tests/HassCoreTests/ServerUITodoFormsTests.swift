import Foundation
import HassTestSupport
import Testing
@testable import HassCore

// MARK: - Todo draft forms

/// The add, rename and task forms: what each submits, what each refuses, and what a failed save leaves behind.
@Suite @MainActor struct ServerUITodoFormsTests {
    private let item = TodoItem(uid: "task-1", summary: "First")
    private let p003EligibleViewer = "viewer-p003-eligible"
    private let p003PeerViewer = "viewer-p003-peer"
    @MainActor private final class AdmissionGate { var admitted = true }
    @MainActor private final class HeldSyntheticCredential {
        private var continuation: CheckedContinuation<String, Error>?
        private(set) var requests = 0

        func token() async throws -> String {
            requests += 1
            return try await withCheckedThrowingContinuation { continuation = $0 }
        }

        func release(_ value: String) {
            guard let continuation else {
                Issue.record("There is no held synthetic credential request.")
                return
            }
            self.continuation = nil
            continuation.resume(returning: value)
        }
    }

    private func provider(_ service: MockTodoService, canAdd: Bool = true, canRename: Bool = true,
                          canCreateTask: Bool = true, canDelete: Bool = true,
                          entityId: String = "todo.example") throws -> ServerUITodoProvider {
        let configuration = try ServerUITodoProvider.Configuration(entityId: entityId, canRename: canRename,
                                                                   canDelete: canDelete, canAdd: canAdd,
                                                                   canCreateTask: canCreateTask, canEditTask: true)
        return ServerUITodoProvider(configuration: configuration, store: TodoStore(service: service), service: service)
    }

    private func people() throws -> ServerUITodoPeople {
        try ServerUITodoPeople(people: [], anyone: "Anyone", viewer: "You", unknownPrefix: "Person")
    }

    private func p003Publication() throws -> ServerUICompositionPublication {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("ServerUITodoP003Publication.json")
        return try ServerUICompositionPublication.decode(ServerUIContractCorpusTests.data( file))
    }

    private func p003Page(from publication: ServerUICompositionPublication) throws -> ChoresConfig.Page {
        let source = try #require(publication.document.dataSources.first { $0.id == "D693" })
        guard case .todoCollection(_, let configuration) = source else {
            throw ServerUIRecordFailure.missingProvider
        }
        return configuration.page(id: "D693")
    }

    @Test func aNewEntryIsAddedByName() async throws {
        let service = MockTodoService()
        let source = try provider(service)
        let form = try source.textForm()
        #expect(!form.canSave, "a name is required")
        try form.set(.string("Milk"), group: "new", field: "name")
        try await form.save()
        #expect(service.calls == ["todo.add_item entity_id=todo.example,item=Milk"])
    }

    @Test func aNewEntryAdmissionRetainsTheDraftForRetryWithoutAWrite() async throws {
        let service = MockTodoService()
        let source = try provider(service)
        let gate = AdmissionGate()
        let form = try source.textForm {
            guard gate.admitted else { throw ServerUITodoProvider.Failure.forbidden }
        }
        try form.set(.string("Milk"), group: "new", field: "name")
        gate.admitted = false

        await #expect(throws: ServerUITodoProvider.Failure.forbidden) { try await form.save() }
        #expect(form.hasChanges && form.canSave && service.calls.isEmpty)

        gate.admitted = true
        try await form.save()
        #expect(!form.hasChanges)
        #expect(service.calls == ["todo.add_item entity_id=todo.example,item=Milk"])
    }

    @Test func adminAttachmentAdmissionRechecksBeforeAndAfterSyntheticCredentialAwait() async throws {
        let service = MockTodoService()
        let configuration = try ServerUITodoProvider.Configuration(
            entityId: "todo.example", canAdd: true, allowsAttachments: true)
        let source = ServerUITodoProvider(configuration: configuration,
                                         store: TodoStore(service: service), service: service)
        let admission = AdmissionGate()
        let credentials = HeldSyntheticCredential()
        let form = try ServerUIAdminTodoForm(
            provider: source,
            accessToken: { try await credentials.token() },
            admission: {
                guard admission.admitted else { throw ServerUITodoProvider.Failure.forbidden }
            })
        let image = AdminTodoUpload.Image(
            data: Data([0x53, 0x48, 0x00]), filename: "synthetic.png", mimeType: "image/png")
        try form.set(.string("Retained attachment"), group: "new", field: "name")
        try form.beginReadingImages()
        try form.finishReadingImages([image], failure: nil)

        admission.admitted = false
        await #expect(throws: ServerUITodoProvider.Failure.forbidden) { try await form.save() }
        #expect(form.hasChanges && form.images == [image])
        #expect(credentials.requests == 0)
        #expect(service.calls.isEmpty && service.uploads.isEmpty)

        admission.admitted = true
        let refused = Task { try await form.save() }
        for _ in 0..<100 where credentials.requests == 0 { await Task.yield() }
        #expect(credentials.requests == 1)
        admission.admitted = false
        credentials.release("synthetic-held")
        await #expect(throws: ServerUITodoProvider.Failure.forbidden) { try await refused.value }
        #expect(form.hasChanges && !form.isBusy && form.images == [image])
        #expect(service.calls.isEmpty && service.uploads.isEmpty)

        admission.admitted = true
        let retry = Task { try await form.save() }
        for _ in 0..<100 where credentials.requests == 1 { await Task.yield() }
        #expect(credentials.requests == 2)
        credentials.release("synthetic-retry")
        try await retry.value
        #expect(!form.hasChanges && form.images.isEmpty)
        #expect(service.calls.isEmpty)
        #expect(service.uploads.first?.entityId == "todo.example")
        #expect(service.uploads.first?.images == [image])

        let discarded = try ServerUIAdminTodoForm(
            provider: source, accessToken: { Issue.record("Discard acquired an inert credential"); return "" })
        try discarded.set(.string("Discarded"), group: "new", field: "name")
        try discarded.beginReadingImages()
        try discarded.finishReadingImages([image], failure: nil)
        try discarded.discard()
        #expect(!discarded.hasChanges && discarded.images.isEmpty)
        #expect(service.uploads.count == 1)
    }

    @Test func aRenameChecksTheItemIsUnchangedThenRenames() async throws {
        let service = MockTodoService()
        service.items["todo.example"] = [item]
        let source = try provider(service)
        try await source.load()
        let form = try source.textForm(identity: item.identity)
        try form.set(.string("Second"), group: item.identity, field: "name")
        try await form.save()
        #expect(service.calls == ["todo.update_item entity_id=todo.example,item=task-1,rename=Second"])
    }

    @Test func aRenameAdmissionRetainsTheDraftForRetryWithoutAWrite() async throws {
        let service = MockTodoService()
        service.items["todo.example"] = [item]
        let source = try provider(service)
        try await source.load()
        let gate = AdmissionGate()
        let form = try source.textForm(identity: item.identity) {
            guard gate.admitted else { throw ServerUITodoProvider.Failure.forbidden }
        }
        try form.set(.string("Second"), group: item.identity, field: "name")
        gate.admitted = false

        await #expect(throws: ServerUITodoProvider.Failure.forbidden) { try await form.save() }
        #expect(form.hasChanges && form.canSave && service.calls.isEmpty)

        gate.admitted = true
        try await form.save()
        #expect(!form.hasChanges)
        #expect(service.calls == ["todo.update_item entity_id=todo.example,item=task-1,rename=Second"])
    }

    @Test func formsRefuseWhatTheListDoesNotAllow() async throws {
        let service = MockTodoService()
        service.items["todo.example"] = [item]
        let locked = try provider(service, canAdd: false, canRename: false, canCreateTask: false)
        try await locked.load()
        #expect(throws: ServerUITodoProvider.Failure.forbidden) { try locked.textForm() }
        #expect(throws: ServerUITodoProvider.Failure.invalidItem) { try locked.textForm(identity: item.identity) }
        await #expect(throws: ServerUITodoProvider.Failure.forbidden) { try await locked.taskForm(people: try people()) }
        let open = try provider(service)
        try await open.load()
        #expect(throws: ServerUITodoProvider.Failure.invalidItem) { try open.textForm(identity: "missing") }
    }

    @Test func p003AuthoredAddBindsTheEligibleReleasedListAndDiscardsWithoutWrite() async throws {
        let publication = try p003Publication()
        let page = try #require(publication.document.pages.first { $0.surface.id == "P003" })
        let collection = try #require(page.surface.components.compactMap {
            if case .collection(let value) = $0 { value } else { nil }
        }.first)
        let pinned = try #require(page.surface.components.compactMap {
            if case .pinnedActions(let value) = $0 { value } else { nil }
        }.first)
        #expect(collection.providerId == "D693")
        guard case .some(.present(let editDestination, _, _)) = collection.selection else {
            Issue.record("P003 row selection did not present S119")
            return
        }
        #expect(editDestination == "S119")
        #expect(pinned.searchProviderId == "D693")
        let addItem = try #require(pinned.items.first)
        #expect(pinned.items.count == 1)
        guard case .present(let addDestination, _, _) = addItem.action else {
            Issue.record("P003 pinned Add did not present S118")
            return
        }
        #expect(addDestination == "S118")
        let addForm = try #require(publication.document.modals.first { $0.surface.id == "S118" }?.surface.components.first)
        guard case .form(let add) = addForm else {
            Issue.record("S118 did not contain its form")
            return
        }
        #expect(add.providerId == "D693-add")
        let editForm = try #require(publication.document.modals.first { $0.surface.id == "S119" }?.surface.components.first)
        guard case .form(let edit) = editForm else {
            Issue.record("S119 did not contain its form")
            return
        }
        #expect(edit.providerId == "D693-edit")

        let configuration = try p003Page(from: publication)
        #expect(configuration.lists.map(\.title) == ["Same-title list", "Same-title list"])
        let list = try #require(configuration.assignedTaskList(for: p003EligibleViewer))
        #expect(list.entityId == "todo.demo_p003_eligible")
        #expect(configuration.assignedTaskList(for: p003PeerViewer)?.entityId == "todo.demo_p003_peer")

        let service = MockTodoService()
        let source = try provider(service, entityId: list.entityId)
        let pristine = try await source.taskForm(people: try people(), viewerUserId: p003EligibleViewer)
        #expect(pristine.identity == .init(ownerId: list.entityId, recordId: "new"))
        #expect(!pristine.hasChanges)
        try pristine.discard()

        let dirty = try await source.taskForm(people: try people(), viewerUserId: p003EligibleViewer)
        try dirty.set(.string("Unsent P003 task"), group: "new", field: "name")
        #expect(dirty.hasChanges)
        try dirty.discard()
        #expect(!dirty.hasChanges)
        #expect(service.calls.isEmpty)
        #expect(service.uploads.isEmpty)
    }

    @Test func p003EditRejectsPeerRebindingAndDiscardOfSelectedRecordNeverWrites() async throws {
        let configuration = try p003Page(from: p003Publication())
        let eligible = try #require(configuration.assignedTaskList(for: p003EligibleViewer))
        let peer = try #require(configuration.assignedTaskList(for: p003PeerViewer))
        let service = MockTodoService()
        let selected = TodoItem(uid: "701--p003-eligible", summary: "Same-title task")
        let peerItem = TodoItem(uid: "702--p003-peer", summary: "Same-title task")
        service.items[eligible.entityId] = [selected]
        service.items[peer.entityId] = [peerItem]
        service.response = .object(["id": .number(701), "name": .string("Same-title task")])
        let owner = try provider(service, entityId: eligible.entityId)
        let other = try provider(service, entityId: peer.entityId)
        try await owner.load()
        try await other.load()

        let ticket = try await owner.editTask(identity: selected.identity)
        #expect(throws: ServerUITodoProvider.Failure.invalidItem) { try other.closeTask(ticket) }
        await #expect(throws: ServerUITodoProvider.Failure.invalidItem) {
            try await other.taskForm(identity: selected.identity, people: try people())
        }
        #expect(owner.isPinned && !other.isPinned)
        try owner.closeTask(ticket)

        let form = try await owner.taskForm(identity: selected.identity, people: try people())
        #expect(form.identity == .init(ownerId: eligible.entityId, recordId: selected.identity))
        try form.set(.string("Discarded P003 draft"), group: selected.identity, field: "name")
        service.calls.removeAll()
        service.items[eligible.entityId] = [TodoItem(uid: selected.uid, summary: "Replacement")]
        try await owner.load()
        #expect(form.hasChanges)
        try form.discard()
        #expect(!form.hasChanges && !owner.isPinned)
        #expect(service.calls.isEmpty, "discard must not create or update a task")
        #expect(service.uploads.isEmpty)
    }

    @Test func taskEditAdmissionRetainsItsTicketForDiscardRetryAndDelete() async throws {
        let service = MockTodoService()
        let selected = TodoItem(uid: "701--admission", summary: "Same-title task")
        service.items["todo.example"] = [selected]
        service.response = .object(["id": .number(701), "name": .string("Same-title task")])
        let source = try provider(service)
        try await source.load()
        let gate = AdmissionGate()
        let refused = try await source.taskForm(identity: selected.identity, people: try people(),
                                                admission: {
            guard gate.admitted else { throw ServerUITodoProvider.Failure.forbidden }
        })
        try refused.set(.string("Refused rename"), group: selected.identity, field: "name")
        service.calls.removeAll()
        gate.admitted = false

        await #expect(throws: ServerUITodoProvider.Failure.forbidden) { try await refused.save() }
        await #expect(throws: ServerUITodoProvider.Failure.forbidden) { try await refused.delete() }
        #expect(refused.hasChanges && source.isPinned)
        #expect(service.calls.isEmpty)

        try refused.discard()
        #expect(!refused.hasChanges && !source.isPinned)
        #expect(service.calls.isEmpty)

        gate.admitted = true
        let saved = try await source.taskForm(identity: selected.identity, people: try people(),
                                             admission: {
            guard gate.admitted else { throw ServerUITodoProvider.Failure.forbidden }
        })
        try saved.set(.string("Retried rename"), group: selected.identity, field: "name")
        service.calls.removeAll()
        try await saved.save()
        #expect(!source.isPinned)
        #expect(service.calls.last?.contains("donetick.update_task_form") == true)

        let deleted = try await source.taskForm(identity: selected.identity, people: try people(),
                                                admission: {
            guard gate.admitted else { throw ServerUITodoProvider.Failure.forbidden }
        })
        gate.admitted = false
        service.calls.removeAll()
        await #expect(throws: ServerUITodoProvider.Failure.forbidden) { try await deleted.delete() }
        #expect(source.isPinned && service.calls.isEmpty)
        gate.admitted = true
        try await deleted.delete()
        #expect(!source.isPinned)
        #expect(service.calls.last?.contains("todo.remove_item") == true)
    }

    @Test func aNewTaskSubmitsItsDueDateTimeAndRepeat() async throws {
        let service = MockTodoService()
        let source = try provider(service)
        let form = try await source.taskForm(people: try people())
        #expect(form.deletion == nil)
        try form.set(.string("Water plants"), group: "new", field: "name")
        try form.set(.boolean(true), group: "new", field: "hasDueDate")
        try form.set(.string("2026-03-05"), group: "new", field: "dueDate")
        try form.set(.boolean(true), group: "new", field: "hasDueTime")
        try form.set(.string("09:30"), group: "new", field: "dueTime")
        try form.set(.string("interval"), group: "new", field: "recurrence")
        try form.set(.number(3), group: "new", field: "recurrenceInterval")
        try form.set(.string("weeks"), group: "new", field: "recurrenceUnit")
        try await form.save()
        let call = try #require(service.calls.last)
        #expect(call.hasPrefix("donetick.create_task_form "))
        #expect(call.contains("Water plants"))
    }

    @Test func aTaskRepeatingOnWeekdaysKeepsThemInCalendarOrder() async throws {
        let service = MockTodoService()
        let source = try provider(service)
        let form = try await source.taskForm(people: try people())
        try form.set(.string("Bins"), group: "new", field: "name")
        try form.set(.string("days_of_the_week"), group: "new", field: "recurrence")
        try form.set(.string("friday,monday"), group: "new", field: "recurrenceDays")
        try await form.save()
        #expect(service.calls.last?.hasPrefix("donetick.create_task_form ") == true)
    }

    @Test func anInvalidDateTimeOrWeekdayKeepsTheEditsAndSaysSo() async throws {
        let service = MockTodoService()
        let source = try provider(service)
        let form = try await source.taskForm(people: try people())
        try form.set(.string("Bins"), group: "new", field: "name")
        try form.set(.boolean(true), group: "new", field: "hasDueDate")
        try form.set(.string("next week"), group: "new", field: "dueDate")
        await #expect(throws: ServerUIRecordFailure.invalidValue) { try await form.save() }
        try form.set(.string("2026-03-05"), group: "new", field: "dueDate")
        try form.set(.boolean(true), group: "new", field: "hasDueTime")
        try form.set(.string("25:00"), group: "new", field: "dueTime")
        await #expect(throws: ServerUIRecordFailure.invalidValue) { try await form.save() }
        try form.set(.string("09:00"), group: "new", field: "dueTime")
        try form.set(.string("days_of_the_week"), group: "new", field: "recurrence")
        try form.set(.string("someday"), group: "new", field: "recurrenceDays")
        await #expect(throws: ServerUIRecordFailure.invalidValue) { try await form.save() }
        #expect(form.hasChanges && form.error != nil)
        #expect(service.calls.isEmpty)
    }
}
