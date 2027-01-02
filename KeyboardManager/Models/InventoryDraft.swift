import Foundation

struct InventoryDraft: Hashable, Sendable {
    var id: String
    var kind: InventoryItemKind
    var createdAt: Date

    var name = ""
    var manufacturer = ""
    var profile = ""
    var material = ""
    var legendMethod = ""
    var status = "owned"
    var sourceURL = ""
    var sourceShop = ""
    var mountedBoardID: String?
    var notes = ""
    var listEntries: [String] = []
    /// Price texts of single kits, keyed by the trimmed kit name.
    var kitPriceTexts: [String: String] = [:]

    var format = ""
    var color = ""
    var weightMaterial = ""
    /// Price of a board or keycap set; for switches the price of ten pieces.
    var purchasePriceText = ""
    var purchaseDate: Date?
    var purchaseShop = ""
    var mounting = ""
    var caseMaterial = ""
    var layout = ""
    var typingAngle = ""
    var weightGramsText = ""
    var plate = ""
    var pcb = ""
    var stabilizers = ""
    var stabMount = ""
    var sparePlates = ""
    var keycapSetID: String?
    var legacyKeycapsName = ""
    var legacySwitchesName = ""

    var switchType = ""
    var topHousingMaterial = ""
    var bottomHousingMaterial = ""
    var stemMaterial = ""
    var springLength = ""
    var springType = ""
    var preTravel = ""
    var totalTravel = ""
    var operatingForce = ""
    var bottomOutForce = ""
    var pins: SwitchPins = .five
    var hasLEDDiffuser = false
    var isFactoryLubed = false
    var quantity = 0
    var installations: [String: Int] = [:]

    var firmware = ""
    var connection = ""

    var importedBoardText = ""
    var importedBoardAllocations: [ImportedBoardAllocation] = []
    var importSource = ""
    var importRow = 0
    var importKey = ""
    var importWarnings: [String] = []

    var photoIDs: [String] = []
    var mainPhotoID: String?
    var coverURL = ""
    var externalImageURLs: [String] = []
    var trelloCardID = ""
    var trelloListName = ""

    init(kind: InventoryItemKind, id: String = UUID().uuidString, createdAt: Date = .now) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
    }

    init(board: Board, installations: [SwitchInstallation]) {
        self.init(kind: .board, id: board.id, createdAt: board.createdAt)
        name = board.name
        manufacturer = board.manufacturer
        format = board.format
        color = board.color
        weightMaterial = board.weightMaterial
        status = board.status.rawValue
        purchasePriceText = board.purchasePrice.map { BoardValueFormat.priceText($0) } ?? ""
        purchaseDate = board.purchaseDate
        purchaseShop = board.purchaseShop
        mounting = board.mounting
        caseMaterial = board.caseMaterial
        layout = board.layout
        typingAngle = board.typingAngle
        weightGramsText = board.weightGrams.map(String.init) ?? ""
        plate = board.plate
        sparePlates = board.sparePlates
        pcb = board.pcb
        stabilizers = board.stabilizers
        stabMount = board.stabMount
        notes = board.remark
        legacyKeycapsName = board.legacyKeycapsName
        keycapSetID = board.keycapSetID
        legacySwitchesName = board.legacySwitchesName
        photoIDs = board.photoIDs
        mainPhotoID = board.mainPhotoID
        self.installations = Dictionary(
            uniqueKeysWithValues: installations
                .filter { $0.boardID == board.id }
                .map { ($0.switchSetID, $0.quantity) }
        )
    }

    init(keycapSet: KeycapSet) {
        self.init(kind: .keycapSet, id: keycapSet.id, createdAt: keycapSet.createdAt)
        name = keycapSet.name
        manufacturer = keycapSet.manufacturer
        profile = keycapSet.profile
        material = keycapSet.material
        legendMethod = keycapSet.legendMethod ?? ""
        status = BoardStatus.matching(keycapSet.status)?.rawValue ?? keycapSet.status
        listEntries = keycapSet.kits
        purchasePriceText = keycapSet.purchasePrice.map { BoardValueFormat.priceText($0) } ?? ""
        kitPriceTexts = Dictionary(
            (keycapSet.kitPrices ?? [:]).map {
                ($0.key.trimmingCharacters(in: .whitespacesAndNewlines), BoardValueFormat.priceText($0.value))
            },
            uniquingKeysWith: { first, _ in first }
        )
        purchaseDate = keycapSet.purchaseDate
        sourceURL = keycapSet.sourceURL
        sourceShop = keycapSet.sourceShop
        mountedBoardID = keycapSet.mountedBoardID
        notes = keycapSet.notes
        photoIDs = keycapSet.photoIDs
        mainPhotoID = keycapSet.mainPhotoID
        coverURL = keycapSet.coverURL
        externalImageURLs = keycapSet.externalImageURLs
        trelloCardID = keycapSet.trelloCardID
        trelloListName = keycapSet.trelloListName
    }

    init(artisanSet: ArtisanSet) {
        self.init(kind: .artisanSet, id: artisanSet.id, createdAt: artisanSet.createdAt)
        name = artisanSet.name
        manufacturer = artisanSet.manufacturer
        profile = artisanSet.profile
        material = artisanSet.material
        status = artisanSet.status
        listEntries = artisanSet.tags
        sourceURL = artisanSet.sourceURL
        sourceShop = artisanSet.sourceShop
        mountedBoardID = artisanSet.mountedBoardID
        notes = artisanSet.notes
        photoIDs = artisanSet.photoIDs
        mainPhotoID = artisanSet.mainPhotoID
        coverURL = artisanSet.coverURL
        externalImageURLs = artisanSet.externalImageURLs
        trelloCardID = artisanSet.trelloCardID
        trelloListName = artisanSet.trelloListName
    }

    init(switchSet: SwitchSet, installations: [SwitchInstallation]) {
        self.init(kind: .switchSet, id: switchSet.id, createdAt: switchSet.createdAt)
        name = switchSet.name
        switchType = switchSet.switchType
        topHousingMaterial = switchSet.topHousingMaterial
        bottomHousingMaterial = switchSet.bottomHousingMaterial
        stemMaterial = switchSet.stemMaterial
        springLength = switchSet.springLength
        springType = switchSet.springType
        preTravel = switchSet.preTravel
        totalTravel = switchSet.totalTravel
        operatingForce = switchSet.operatingForce
        bottomOutForce = switchSet.bottomOutForce
        pins = switchSet.pins
        hasLEDDiffuser = switchSet.hasLEDDiffuser
        isFactoryLubed = switchSet.isFactoryLubed
        quantity = switchSet.quantity
        purchasePriceText = switchSet.pricePerTen.map { BoardValueFormat.priceText($0) } ?? ""
        status = (switchSet.status ?? .owned).rawValue
        purchaseDate = switchSet.purchaseDate
        sourceShop = switchSet.sourceShop ?? ""
        importedBoardText = switchSet.importedBoardText
        importedBoardAllocations = switchSet.importedBoardAllocations
        importSource = switchSet.importSource
        importRow = switchSet.importRow
        importKey = switchSet.importKey
        importWarnings = switchSet.importWarnings
        notes = switchSet.notes
        photoIDs = switchSet.photoIDs
        mainPhotoID = switchSet.mainPhotoID
        self.installations = Dictionary(
            uniqueKeysWithValues: installations
                .filter { $0.switchSetID == switchSet.id }
                .map { ($0.boardID, $0.quantity) }
        )
    }

    init(pcb: PCB) {
        self.init(kind: .pcb, id: pcb.id, createdAt: pcb.createdAt)
        name = pcb.name
        manufacturer = pcb.manufacturer
        format = pcb.format
        switchType = pcb.switchType
        mounting = pcb.mounting
        firmware = pcb.firmware
        connection = pcb.connection
        listEntries = pcb.features
        status = pcb.status.rawValue
        sourceShop = pcb.sourceShop
        sourceURL = pcb.sourceURL
        mountedBoardID = pcb.mountedBoardID
        notes = pcb.notes
        photoIDs = pcb.photoIDs
        mainPhotoID = pcb.mainPhotoID
    }

    var normalizedListEntries: [String] {
        var seen = Set<String>()
        return listEntries.compactMap { value in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let key = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            guard seen.insert(key).inserted else { return nil }
            return trimmed
        }
    }

    /// Replaces the list while its text is being typed. A kit that is renamed
    /// in place keeps its price. While its name equals another kit's name, the
    /// price waits under the position of the entry.
    mutating func updateListEntries(_ entries: [String]) {
        func waiting(_ index: Int) -> String { "\n\(index)" } // no trimmed name starts with a line break
        let old = listEntries.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let new = entries.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        listEntries = entries
        guard old.count == new.count else {
            // A cleared or doubled name keeps its price only until entries are added or removed.
            kitPriceTexts = kitPriceTexts.filter { !$0.key.isEmpty && !$0.key.hasPrefix("\n") }
            return
        }
        for (index, before) in old.enumerated() where before != new[index] && kitPriceTexts[waiting(index)] == nil {
            let isStillUsed = new.enumerated().contains { $0.element == before && kitPriceTexts[waiting($0.offset)] == nil }
            guard !isStillUsed, let price = kitPriceTexts.removeValue(forKey: before) else { continue }
            kitPriceTexts[waiting(index)] = price
        }
        for (index, name) in new.enumerated() where new.filter({ $0 == name }).count == 1 {
            guard kitPriceTexts[name] == nil || !old.contains(name),
                  let price = kitPriceTexts.removeValue(forKey: waiting(index)) else { continue }
            kitPriceTexts[name] = price
        }
    }

    var normalizedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension InventoryDraft {
    /// Builds the editor draft for an existing item, or nil if it is gone.
    init?(kind: InventoryItemKind, id: String, in snapshot: InventorySnapshot) {
        switch kind {
        case .board:
            guard let board = snapshot.boards.first(where: { $0.id == id }) else { return nil }
            self.init(board: board, installations: snapshot.switchInstallations)
        case .keycapSet:
            guard let item = snapshot.keycapSets.first(where: { $0.id == id }) else { return nil }
            self.init(keycapSet: item)
        case .artisanSet:
            guard let item = snapshot.artisanSets.first(where: { $0.id == id }) else { return nil }
            self.init(artisanSet: item)
        case .switchSet:
            guard let item = snapshot.switchSets.first(where: { $0.id == id }) else { return nil }
            self.init(switchSet: item, installations: snapshot.switchInstallations)
        case .pcb:
            guard let item = snapshot.pcbs.first(where: { $0.id == id }) else { return nil }
            self.init(pcb: item)
        }
    }

    /// A new, unsaved copy of this entry. Relations that may exist only once
    /// (a keycap set sits on one board, switches are counted per board) and
    /// import metadata stay with the original. Photos are copied by the
    /// caller, because the copy needs its own photo files.
    func duplicated(id: String = UUID().uuidString, now: Date = .now) -> InventoryDraft {
        var copy = self
        copy.id = id
        copy.createdAt = now
        copy.name = L10n.text("%@ (Kopie)", arguments: normalizedName)
        copy.photoIDs = []
        copy.mainPhotoID = nil
        copy.keycapSetID = nil
        copy.mountedBoardID = nil
        copy.installations = [:]
        copy.legacyKeycapsName = ""
        copy.legacySwitchesName = ""
        copy.importedBoardText = ""
        copy.importedBoardAllocations = []
        copy.importSource = ""
        copy.importRow = 0
        copy.importKey = ""
        copy.importWarnings = []
        copy.trelloCardID = ""
        copy.trelloListName = ""
        return copy
    }

    /// Moves a photo onto the position of another one. Dragging to the right
    /// places it behind the target, dragging to the left in front of it.
    mutating func movePhoto(_ photoID: String, onto targetID: String) {
        guard photoID != targetID,
              let from = photoIDs.firstIndex(of: photoID),
              let to = photoIDs.firstIndex(of: targetID) else { return }
        photoIDs.remove(at: from)
        photoIDs.insert(photoID, at: to)
    }

    /// Moves a photo one place to the front (-1) or to the back (+1).
    mutating func movePhoto(_ photoID: String, by offset: Int) {
        guard let from = photoIDs.firstIndex(of: photoID) else { return }
        let to = from + offset
        guard photoIDs.indices.contains(to) else { return }
        photoIDs.swapAt(from, to)
    }
}
