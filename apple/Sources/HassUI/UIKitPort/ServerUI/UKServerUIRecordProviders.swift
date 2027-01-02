#if os(iOS)
import HassCore

// MARK: - Authenticated record registrations

/// One window's generic inventory and food providers. Identity comes from the session; presentation is authored.
@MainActor
final class UKServerUIRecordProviders {
    let definition: Definition
    let records: UKServerUIRecords
    private let inventory: InventoryModels
    private let food: RecipeBrowsingSource

    /// Everything a registry is built from besides the session: when it changes the registry is replaced.
    struct Definition: Equatable { let people: [HouseConfig.Person]; init(people: [HouseConfig.Person], document: ServerUICompositionDocument) { self.people = people } }

    init(definition: Definition, authenticatedUserID: String,
         service: any EverShelfCalling, recipes: any RecipeServing,
         store: EntityStore, accessToken: @escaping @MainActor () async throws -> String,
         isCurrentSession: @escaping @Sendable @MainActor () -> Bool,
         retaining previous: UKServerUIRecordProviders? = nil) throws {
        self.definition = definition
        let resident = try Resident.matching(authenticatedUserID: authenticatedUserID, people: definition.people)
        let inventory = previous?.inventory ?? InventoryModels(client: EverShelfClient(caller: service))
        let food = previous?.food ?? RecipeBrowsingSource(models: FoodModels(service: recipes))
        self.inventory = inventory
        self.food = food
        var records = UKServerUIRecords()

        for space in InventorySpace.allCases {
            let id = "records-inventory-" + space.rawValue
            let model = inventory.model(for: space)
            let source = try (previous?.records.collections[id] as? UKServerUIInventoryCollection)
                ?? UKServerUIInventoryCollection(InventoryCompositionProvider(sourceID: id, space: space, model: model))
            records.collections[id] = source
            records.forms[id + "-edit"] = source.editorFactory
            records.forms[id + "-sort"] = source.preferencesFactory(sort: true)
            records.forms[id + "-filter"] = source.preferencesFactory(sort: false)
        }

        let recipeCollection = (previous?.records.collections["records-recipes"] as? UKServerUIRecipeCollection)
            ?? UKServerUIRecipeCollection(food)
        records.collections["records-recipes"] = recipeCollection
        records.collections["records-suggestions"] = previous?.records.collections["records-suggestions"]
            ?? UKServerUIRecipeCollection(food, suggested: true)
        records.recipes["recipes"] = food
        records.forms["records-recipes-sort"] = recipeCollection.preferencesFactory(sort: true, sourceID: "records-recipes")
        records.forms["records-recipes-filter"] = recipeCollection.preferencesFactory(sort: false, sourceID: "records-recipes")

        let expiredID = "summary-expired-food"
        let expired = UKServerUIInventoryCollection(try InventoryCompositionProvider(sourceID: expiredID, space: .allFood,
            model: inventory.model(for: .allFood), query: .expiredFoodSummary), summaryStore: store)
        if resident != nil {
            records.collections[expiredID] = expired
            records.forms[expiredID + "-edit"] = expired.editorFactory
        } else {
            records.forms[expiredID + "-edit"] = .init(fields: expired.editorFactory.fields, selectionOnly: false) {
                throw ServerUIRecordFailure.unavailable("This collection is unavailable.")
            }
        }

        records.forms = records.forms.mapValues { factory in
            .init(fields: factory.fields, selectionOnly: factory.selectionOnly) {
                guard isCurrentSession() else { throw CancellationError() }
                let form = try await factory.open()
                guard isCurrentSession() else {
                    try form.discard()
                    throw CancellationError()
                }
                return form
            }
        }
        self.records = records
    }

    /// Settings-only presentation state is supplied by its own provider bundle.
    static func required(by document: ServerUICompositionDocument) -> Bool {
        func needs(_ nodes: [ServerUICompositionDocument.Component]) -> Bool {
            nodes.contains { node in
                switch node {
                case .collection, .form, .recipePart: return true
                case .pinnedActions(let actions) where actions.searchProviderId != nil: return true
                default: return needs(node.childComponents)
                }
            }
        }
        return (document.surfaces).contains { needs($0.components) }
            || document.dataSources.contains { if case .inventoryList = $0 { true } else { false } }
    }
}
#endif
