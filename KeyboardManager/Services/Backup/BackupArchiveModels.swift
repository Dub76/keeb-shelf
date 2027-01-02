import Foundation

struct V1BackupManifest: Decodable, Sendable {
    var schemaVersion: Int?
    var format: String?
    var meta: V1BackupMetadata?
    var lists: [String: [String]]?
    var boards: [V1Board]?
    var keycapSets: [V1KeycapSet]?
    var artisanSets: [V1ArtisanSet]?
    var switchSets: [V1SwitchSet]?
    var pcbs: [V1PCB]?
    var photos: [V1Photo]?
}

/// Written from 1.7.0 on; older backups have none.
struct V1PCB: Decodable, Sendable {
    var id: String?
    var name: String?
    var manufacturer: String?
    var format: String?
    var switchType: String?
    var mounting: String?
    var firmware: String?
    var connection: String?
    var features: [String]?
    var status: String?
    var sourceShop: String?
    var sourceUrl: String?
    var mountedBoardId: String?
    var notes: String?
    var photoIds: [String]?
    var mainPhotoId: String?
    var createdAt: Double?
    var updatedAt: Double?
}

struct V1BackupMetadata: Decodable, Sendable {
    var version: String?
    var createdAt: Double?
    var updatedAt: Double?
    var exportedAt: Double?
    var language: String?
}

struct V1Board: Decodable, Sendable {
    var id: String?
    var name: String?
    var manufacturer: String?
    var format: String?
    /// Not in the original schema; written so a restore keeps the color.
    var color: String?
    var weightMaterial: String?
    var status: String?
    var purchasePrice: Decimal?
    var purchaseDate: Double?
    var purchaseShop: String?
    var mounting: String?
    var caseMaterial: String?
    var layout: String?
    var typingAngle: String?
    var weightGrams: Int?
    var stabMount: String?
    var plate: String?
    var sparePlates: String?
    var pcb: String?
    var keycaps: String?
    var keycapSetId: String?
    var stabs: String?
    var switches: String?
    var switchSetId: String?
    var switchSetIds: [String]?
    var switchSetQuantities: [String: Int]?
    var remark: String?
    var photoIds: [String]?
    var mainPhotoId: String?
    var createdAt: Double?
    var updatedAt: Double?
}

struct V1KeycapSet: Decodable, Sendable {
    var id: String?
    var name: String?
    var manufacturer: String?
    var profile: String?
    var material: String?
    var legendMethod: String?
    var status: String?
    var kits: [String]?
    var purchasePrice: Decimal?
    var kitPrices: [String: Decimal]?
    var purchaseDate: Double?
    var sourceUrl: String?
    var sourceShop: String?
    var mountedBoardId: String?
    var notes: String?
    var photoIds: [String]?
    var mainPhotoId: String?
    var coverUrl: String?
    var externalImageUrls: [String]?
    var trelloCardId: String?
    var trelloListName: String?
    var createdAt: Double?
    var updatedAt: Double?
}

struct V1ArtisanSet: Decodable, Sendable {
    var id: String?
    var name: String?
    var manufacturer: String?
    var profile: String?
    var material: String?
    var status: String?
    var tags: [String]?
    var sourceUrl: String?
    var sourceShop: String?
    var mountedBoardId: String?
    var notes: String?
    var photoIds: [String]?
    var mainPhotoId: String?
    var coverUrl: String?
    var externalImageUrls: [String]?
    var trelloCardId: String?
    var trelloListName: String?
    var createdAt: Double?
    var updatedAt: Double?
}

struct V1SwitchSet: Decodable, Sendable {
    var id: String?
    var name: String?
    var switchType: String?
    var topHousingMaterial: String?
    var bottomHousingMaterial: String?
    var stemMaterial: String?
    var springLength: String?
    var springType: String?
    var preTravel: String?
    var totalTravel: String?
    var operatingForce: String?
    var bottomOutForce: String?
    var pins: String?
    var ledDiffuser: Bool?
    var factoryLubed: Bool?
    var quantity: Int?
    var pricePer10: Decimal?
    var status: String?
    var purchaseDate: Double?
    var sourceShop: String?
    var mountedQuantity: Int?
    var mountedBoardId: String?
    var installations: [V1SwitchInstallation]?
    var importedBoardText: String?
    var importedBoardAllocations: [V1ImportedBoardAllocation]?
    var importSource: String?
    var importRow: Int?
    var importKey: String?
    var importWarnings: [String]?
    var notes: String?
    var photoIds: [String]?
    var mainPhotoId: String?
    var createdAt: Double?
    var updatedAt: Double?
}

struct V1SwitchInstallation: Decodable, Sendable {
    var boardId: String?
    var quantity: Int?
}

struct V1ImportedBoardAllocation: Decodable, Sendable {
    var board: String?
    var quantity: Int?
    var inferred: Bool?
}

struct V1Photo: Decodable, Sendable {
    var id: String?
    var boardId: String?
    var ownerType: String?
    var ownerId: String?
    var name: String?
    var type: String?
    var width: Int?
    var height: Int?
    var addedAt: Double?
    var file: String?
    var dataUrl: String?
}

/// Any JSON value. Numbers stay decimal: JSONSerialization would turn the price 120.1 into 120.09999999999999.
enum ManifestValue: Codable {
    case null
    case bool(Bool)
    case number(Decimal)
    case string(String)
    case array([ManifestValue])
    case object([String: ManifestValue])

    /// Fields the manifest reads as whole numbers.
    private static let wholeNumberKeys: Set<String> = [
        "weightGrams", "quantity", "mountedQuantity", "importRow", "width", "height"
    ]

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Decimal.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([ManifestValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: ManifestValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    /// Returns false if there is nothing at the path.
    mutating func remove(at path: ArraySlice<any CodingKey>) -> Bool {
        guard let key = path.first else { return false }
        let rest = path.dropFirst()
        switch self {
        case var .array(list):
            guard let index = key.intValue, list.indices.contains(index) else { return false }
            if rest.isEmpty { list.remove(at: index) } else if !list[index].remove(at: rest) { return false }
            self = .array(list)
        case var .object(fields):
            guard var child = fields[key.stringValue] else { return false }
            if rest.isEmpty {
                fields[key.stringValue] = nil
            } else {
                guard child.remove(at: rest) else { return false }
                fields[key.stringValue] = child
            }
            self = .object(fields)
        default:
            return false
        }
        return true
    }

    /// Removes numbers that are no whole numbers where only those belong and returns how many.
    mutating func removeFractions() -> Int {
        switch self {
        case var .array(list):
            var count = 0
            for index in list.indices { count += list[index].removeFractions() }
            self = .array(list)
            return count
        case var .object(fields):
            var count = 0
            for (key, child) in fields {
                if Self.wholeNumberKeys.contains(key), child.isFraction {
                    fields[key] = nil
                    count += 1
                } else if key == "switchSetQuantities", case let .object(quantities) = child {
                    let whole = quantities.filter { !$0.value.isFraction }
                    fields[key] = .object(whole)
                    count += quantities.count - whole.count
                } else {
                    var child = child
                    count += child.removeFractions()
                    fields[key] = child
                }
            }
            self = .object(fields)
            return count
        default:
            return 0
        }
    }

    private var isFraction: Bool {
        guard case let .number(value) = self else { return false }
        return Int("\(value)") == nil
    }
}
