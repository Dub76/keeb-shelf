import Foundation

struct AppMetadata: Codable, Hashable, Sendable {
    var schemaVersion: Int
    var createdAt: Date
    var updatedAt: Date
    var preferredLanguage: String

    static let empty = AppMetadata(
        schemaVersion: 1,
        createdAt: .now,
        updatedAt: .now,
        preferredLanguage: "de"
    )
}

struct LibraryValues: Codable, Hashable, Sendable {
    var valuesByKey: [String: [String]]

    static let empty = LibraryValues(valuesByKey: [:])
}

struct InventoryCounts: Codable, Hashable, Sendable {
    var boards: Int
    var keycapSets: Int
    var artisanSets: Int
    var switchSets: Int
    var pcbs = 0
    var photos: Int

    var totalItems: Int { boards + keycapSets + artisanSets + switchSets + pcbs }

    func value(for kind: InventoryItemKind) -> Int {
        switch kind {
        case .board: boards
        case .keycapSet: keycapSets
        case .artisanSet: artisanSets
        case .switchSet: switchSets
        case .pcb: pcbs
        }
    }
}

struct InventorySnapshot: Codable, Hashable, Sendable {
    var metadata: AppMetadata
    var libraryValues: LibraryValues
    var boards: [Board]
    var keycapSets: [KeycapSet]
    var artisanSets: [ArtisanSet]
    var switchSets: [SwitchSet]
    var switchInstallations: [SwitchInstallation]
    var pcbs: [PCB] = []
    var photos: [PhotoRecord]

    static let empty = InventorySnapshot(
        metadata: .empty,
        libraryValues: .empty,
        boards: [],
        keycapSets: [],
        artisanSets: [],
        switchSets: [],
        switchInstallations: [],
        photos: []
    )

    var counts: InventoryCounts {
        InventoryCounts(
            boards: boards.count,
            keycapSets: keycapSets.count,
            artisanSets: artisanSets.count,
            switchSets: switchSets.count,
            pcbs: pcbs.count,
            photos: photos.count
        )
    }
}

extension InventorySnapshot {
    private enum CodingKeys: String, CodingKey {
        case metadata, libraryValues, boards, keycapSets, artisanSets, switchSets
        case switchInstallations, pcbs, photos
    }

    /// Snapshots saved before 1.7.0 have no PCBs.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        metadata = try container.decode(AppMetadata.self, forKey: .metadata)
        libraryValues = try container.decode(LibraryValues.self, forKey: .libraryValues)
        boards = try container.decode([Board].self, forKey: .boards)
        keycapSets = try container.decode([KeycapSet].self, forKey: .keycapSets)
        artisanSets = try container.decode([ArtisanSet].self, forKey: .artisanSets)
        switchSets = try container.decode([SwitchSet].self, forKey: .switchSets)
        switchInstallations = try container.decode([SwitchInstallation].self, forKey: .switchInstallations)
        pcbs = try container.decodeIfPresent([PCB].self, forKey: .pcbs) ?? []
        photos = try container.decode([PhotoRecord].self, forKey: .photos)
    }
}
