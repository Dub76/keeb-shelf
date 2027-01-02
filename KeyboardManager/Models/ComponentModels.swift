import Foundation

struct KeycapSet: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var name: String
    var manufacturer: String
    var profile: String
    var material: String
    /// How the legends are made, for example "Double Shot", "Dye-Sub" or both in a mixed set; nil if unknown.
    var legendMethod: String?
    var status: String
    var kits: [String]
    /// Total price of the set including all kits.
    var purchasePrice: Decimal?
    /// Share of single kits in the total, keyed by their name in `kits`; nil without any.
    var kitPrices: [String: Decimal]?
    var purchaseDate: Date?
    var sourceURL: String
    var sourceShop: String
    var mountedBoardID: String?
    var notes: String
    var photoIDs: [String]
    var mainPhotoID: String?
    var coverURL: String
    var externalImageURLs: [String]
    var trelloCardID: String
    var trelloListName: String
    var createdAt: Date
    var updatedAt: Date

    init(
        id: String = UUID().uuidString,
        name: String = "",
        manufacturer: String = "",
        profile: String = "",
        material: String = "",
        legendMethod: String? = nil,
        status: String = "owned",
        kits: [String] = [],
        purchasePrice: Decimal? = nil,
        kitPrices: [String: Decimal]? = nil,
        purchaseDate: Date? = nil,
        sourceURL: String = "",
        sourceShop: String = "",
        mountedBoardID: String? = nil,
        notes: String = "",
        photoIDs: [String] = [],
        mainPhotoID: String? = nil,
        coverURL: String = "",
        externalImageURLs: [String] = [],
        trelloCardID: String = "",
        trelloListName: String = "",
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.manufacturer = manufacturer
        self.profile = profile
        self.material = material
        self.legendMethod = legendMethod
        self.status = status
        self.kits = kits
        self.purchasePrice = purchasePrice
        self.kitPrices = kitPrices
        self.purchaseDate = purchaseDate
        self.sourceURL = sourceURL
        self.sourceShop = sourceShop
        self.mountedBoardID = mountedBoardID
        self.notes = notes
        self.photoIDs = photoIDs
        self.mainPhotoID = mainPhotoID
        self.coverURL = coverURL
        self.externalImageURLs = externalImageURLs
        self.trelloCardID = trelloCardID
        self.trelloListName = trelloListName
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Title of the board status the set has, or the free text entered before
    /// keycap sets used the same statuses as boards.
    func statusTitle(language: String? = nil) -> String {
        BoardStatus.matching(status)?.title(language: language) ?? status
    }

    /// Older free-text statuses count too: only sold and wishlist sets are
    /// known not to be part of the collection.
    var countsTowardsCollection: Bool {
        BoardStatus.matching(status)?.countsTowardsCollection ?? true
    }

    /// The total price, or the sum of the kit prices if no total was entered; nil without any price.
    var totalPrice: Decimal? {
        if let purchasePrice { return purchasePrice }
        let prices = (kitPrices ?? [:]).filter { kits.contains($0.key) }.values
        return prices.isEmpty ? nil : prices.reduce(0, +)
    }

    /// "Base 120,00 € · Novelties 45,00 €", in the order of the kits.
    func kitPricesText(language: AppLanguage = .current) -> String {
        kits.compactMap { kit in
            kitPrices?[kit].map { "\(kit) \(BoardValueFormat.displayPrice($0, language: language))" }
        }
        .joined(separator: " · ")
    }
}

struct ArtisanSet: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var name: String
    var manufacturer: String
    var profile: String
    var material: String
    var status: String
    var tags: [String]
    var sourceURL: String
    var sourceShop: String
    var mountedBoardID: String?
    var notes: String
    var photoIDs: [String]
    var mainPhotoID: String?
    var coverURL: String
    var externalImageURLs: [String]
    var trelloCardID: String
    var trelloListName: String
    var createdAt: Date
    var updatedAt: Date

    init(
        id: String = UUID().uuidString,
        name: String = "",
        manufacturer: String = "",
        profile: String = "",
        material: String = "",
        status: String = "owned",
        tags: [String] = [],
        sourceURL: String = "",
        sourceShop: String = "",
        mountedBoardID: String? = nil,
        notes: String = "",
        photoIDs: [String] = [],
        mainPhotoID: String? = nil,
        coverURL: String = "",
        externalImageURLs: [String] = [],
        trelloCardID: String = "",
        trelloListName: String = "",
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.manufacturer = manufacturer
        self.profile = profile
        self.material = material
        self.status = status
        self.tags = tags
        self.sourceURL = sourceURL
        self.sourceShop = sourceShop
        self.mountedBoardID = mountedBoardID
        self.notes = notes
        self.photoIDs = photoIDs
        self.mainPhotoID = mainPhotoID
        self.coverURL = coverURL
        self.externalImageURLs = externalImageURLs
        self.trelloCardID = trelloCardID
        self.trelloListName = trelloListName
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

struct ImportedBoardAllocation: Codable, Hashable, Sendable {
    var boardName: String
    var quantity: Int
    var inferred: Bool
}

struct SwitchSet: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var name: String
    var switchType: String
    var topHousingMaterial: String
    var bottomHousingMaterial: String
    var stemMaterial: String
    var springLength: String
    var springType: String
    var preTravel: String
    var totalTravel: String
    var operatingForce: String
    var bottomOutForce: String
    var pins: SwitchPins
    var hasLEDDiffuser: Bool
    var isFactoryLubed: Bool
    var quantity: Int
    /// Switches are priced per ten pieces.
    var pricePerTen: Decimal?
    /// nil for switches saved before they had a status; they count as owned.
    var status: BoardStatus?
    var purchaseDate: Date?
    var sourceShop: String?
    var importedBoardText: String
    var importedBoardAllocations: [ImportedBoardAllocation]
    var importSource: String
    var importRow: Int
    var importKey: String
    var importWarnings: [String]
    var notes: String
    var photoIDs: [String]
    var mainPhotoID: String?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: String = UUID().uuidString,
        name: String = "",
        switchType: String = "",
        topHousingMaterial: String = "",
        bottomHousingMaterial: String = "",
        stemMaterial: String = "",
        springLength: String = "",
        springType: String = "",
        preTravel: String = "",
        totalTravel: String = "",
        operatingForce: String = "",
        bottomOutForce: String = "",
        pins: SwitchPins = .five,
        hasLEDDiffuser: Bool = false,
        isFactoryLubed: Bool = false,
        quantity: Int = 0,
        pricePerTen: Decimal? = nil,
        status: BoardStatus? = nil,
        purchaseDate: Date? = nil,
        sourceShop: String? = nil,
        importedBoardText: String = "",
        importedBoardAllocations: [ImportedBoardAllocation] = [],
        importSource: String = "",
        importRow: Int = 0,
        importKey: String = "",
        importWarnings: [String] = [],
        notes: String = "",
        photoIDs: [String] = [],
        mainPhotoID: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.switchType = switchType
        self.topHousingMaterial = topHousingMaterial
        self.bottomHousingMaterial = bottomHousingMaterial
        self.stemMaterial = stemMaterial
        self.springLength = springLength
        self.springType = springType
        self.preTravel = preTravel
        self.totalTravel = totalTravel
        self.operatingForce = operatingForce
        self.bottomOutForce = bottomOutForce
        self.pins = pins
        self.hasLEDDiffuser = hasLEDDiffuser
        self.isFactoryLubed = isFactoryLubed
        self.quantity = max(quantity, 0)
        self.pricePerTen = pricePerTen
        self.status = status
        self.purchaseDate = purchaseDate
        self.sourceShop = sourceShop
        self.importedBoardText = importedBoardText
        self.importedBoardAllocations = importedBoardAllocations
        self.importSource = importSource
        self.importRow = max(importRow, 0)
        self.importKey = importKey
        self.importWarnings = importWarnings
        self.notes = notes
        self.photoIDs = photoIDs
        self.mainPhotoID = mainPhotoID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Price of the whole stock; nil without a price.
    var stockPrice: Decimal? {
        pricePerTen.map { $0 * Decimal(quantity) / 10 }
    }

    func installedQuantity(in installations: [SwitchInstallation]) -> Int {
        installations
            .filter { $0.switchSetID == id }
            .reduce(0) { $0 + max($1.quantity, 0) }
    }

    func availableQuantity(in installations: [SwitchInstallation]) -> Int {
        max(quantity - installedQuantity(in: installations), 0)
    }
}

struct SwitchInstallation: Identifiable, Codable, Hashable, Sendable {
    var switchSetID: String
    var boardID: String
    var quantity: Int

    var id: String { "\(switchSetID)::\(boardID)" }

    init(switchSetID: String, boardID: String, quantity: Int) {
        self.switchSetID = switchSetID
        self.boardID = boardID
        self.quantity = max(quantity, 0)
    }
}

/// A printed circuit board kept as its own inventory entry, separate from the
/// free-text "PCB" field of a board.
struct PCB: Identifiable, Codable, Hashable, Sendable {
    /// Layout and lighting options offered as checkboxes in the editor.
    static let featureOptions = [
        "ANSI", "ISO", "Split Left Shift", "Split Right Shift", "Split Backspace",
        "Regular Backspace", "Stepped Capslock", "6,25U Spacebar", "7U Spacebar",
        "Per-Key RGB", "Underglow"
    ]

    var id: String
    var name: String
    var manufacturer: String
    var format: String
    var switchType: String
    var mounting: String
    var firmware: String
    var connection: String
    var features: [String]
    var status: BoardStatus
    var sourceShop: String
    var sourceURL: String
    var mountedBoardID: String?
    var notes: String
    var photoIDs: [String]
    var mainPhotoID: String?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: String = UUID().uuidString,
        name: String = "",
        manufacturer: String = "",
        format: String = "",
        switchType: String = "",
        mounting: String = "",
        firmware: String = "",
        connection: String = "",
        features: [String] = [],
        status: BoardStatus = .owned,
        sourceShop: String = "",
        sourceURL: String = "",
        mountedBoardID: String? = nil,
        notes: String = "",
        photoIDs: [String] = [],
        mainPhotoID: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.manufacturer = manufacturer
        self.format = format
        self.switchType = switchType
        self.mounting = mounting
        self.firmware = firmware
        self.connection = connection
        self.features = features
        self.status = status
        self.sourceShop = sourceShop
        self.sourceURL = sourceURL
        self.mountedBoardID = mountedBoardID
        self.notes = notes
        self.photoIDs = photoIDs
        self.mainPhotoID = mainPhotoID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
