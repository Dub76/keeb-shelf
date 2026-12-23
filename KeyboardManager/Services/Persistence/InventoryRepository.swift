import Foundation

protocol InventoryRepository: Sendable {
    func loadSnapshot() async throws -> InventorySnapshot
    func saveSnapshot(_ snapshot: InventorySnapshot) async throws
    /// The stored collection if another Mac saved it since this app last loaded or saved, otherwise nil.
    func loadForeignChange() async throws -> InventorySnapshot?
}

extension InventoryRepository {
    func loadForeignChange() async throws -> InventorySnapshot? { nil }
}

actor InMemoryInventoryRepository: InventoryRepository {
    private var snapshot: InventorySnapshot

    init(snapshot: InventorySnapshot = .empty) {
        self.snapshot = snapshot
    }

    func loadSnapshot() async throws -> InventorySnapshot {
        snapshot
    }

    func saveSnapshot(_ snapshot: InventorySnapshot) async throws {
        self.snapshot = snapshot
    }
}
