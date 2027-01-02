import Foundation

/// Shared stock configuration.
public enum InventoryConfig {
    /// The shopping list read by the stock and food services.
    public static var groceryEntityId: String { HouseConfigSource.active.read { $0.chores.groceryEntityId } ?? "" }
}
