import Foundation

/// Shared inventory configuration.
public enum InventoryConfig {
    /// The grocery list read by EverShelf and Recipes.
    public static var groceryEntityId: String { HouseConfigSource.active.read { $0.chores.groceryEntityId } ?? "" }
}
