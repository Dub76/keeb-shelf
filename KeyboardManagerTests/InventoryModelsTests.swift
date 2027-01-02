import XCTest
@testable import KeyboardManager

final class InventoryModelsTests: XCTestCase {
    func testStringCatalogProvidesGermanAndEnglishAtRuntime() {
        XCTAssertEqual(L10n.text("Übersicht", language: "de"), "Übersicht")
        XCTAssertEqual(L10n.text("Übersicht", language: "en"), "Overview")
        XCTAssertEqual(
            L10n.text("%lld Einträge", language: "en", arguments: 3),
            "3 entries"
        )
    }

    func testBoardsSavedBeforeColorExistedStillDecode() throws {
        var current = InventorySnapshot.empty
        current.boards = [Board(id: "board-1", name: "Alt", format: "65%")]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoder.encode(current)) as? [String: Any]
        )
        var boards = try XCTUnwrap(json["boards"] as? [[String: Any]])
        boards[0].removeValue(forKey: "color")
        boards[0].removeValue(forKey: "weightMaterial")
        for key in ["status", "purchasePrice", "purchaseDate", "purchaseShop", "mounting",
                    "caseMaterial", "layout", "typingAngle", "weightGrams", "stabMount", "sparePlates"] {
            boards[0].removeValue(forKey: key)
        }
        json["boards"] = boards
        let legacyData = try JSONSerialization.data(withJSONObject: json)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let decoded = try decoder.decode(InventorySnapshot.self, from: legacyData)

        XCTAssertEqual(decoded.boards.first?.color, "")
        XCTAssertEqual(decoded.boards.first?.weightMaterial, "")
        XCTAssertEqual(decoded.boards.first?.status, .owned)
        XCTAssertNil(decoded.boards.first?.purchasePrice)
        XCTAssertNil(decoded.boards.first?.weightGrams)
        XCTAssertEqual(decoded.boards.first?.format, "65%")

        var colored = decoded
        colored.boards[0].color = "Navy"
        let roundTrip = try decoder.decode(InventorySnapshot.self, from: encoder.encode(colored))
        XCTAssertEqual(roundTrip.boards.first?.color, "Navy")
    }

    func testBoardColorIsSavedRememberedSearchableAndFilterable() throws {
        var source = InventorySnapshot.empty
        source.boards = [Board(id: "board-2", name: "Zweites", color: "Silber")]
        var draft = InventoryDraft(kind: .board)
        draft.name = "Erstes"
        draft.color = "  Navy  "

        let saved = try InventoryEditingService().saving(draft, newPhotos: [], in: source).snapshot

        let board = try XCTUnwrap(saved.boards.first { $0.id == draft.id })
        XCTAssertEqual(board.color, "Navy")
        XCTAssertEqual(InventoryDraft(board: board, installations: []).color, "Navy")
        XCTAssertTrue(saved.libraryValues.valuesByKey["boardColors", default: []].contains("Navy"))

        var filters = InventoryFilters()
        filters.color = "Navy"
        XCTAssertFalse(filters.isEmpty(for: .board))
        let filtered = InventoryQuery.results(in: saved, kind: .board, filters: filters, sort: .name)
        XCTAssertEqual(filtered.map(\.name), ["Erstes"])

        var search = InventoryFilters()
        search.searchText = "silber"
        XCTAssertEqual(
            InventoryQuery.results(in: saved, kind: .board, filters: search, sort: .name).map(\.name),
            ["Zweites"]
        )
    }

    func testWeightMaterialIsSavedRememberedAndSuggested() async throws {
        var draft = InventoryDraft(kind: .board)
        draft.name = "Schwer"
        draft.weightMaterial = " Wolfram "
        let saved = try InventoryEditingService().saving(draft, newPhotos: [], in: .empty).snapshot
        let board = try XCTUnwrap(saved.boards.first)
        XCTAssertEqual(board.weightMaterial, "Wolfram")
        XCTAssertEqual(InventoryDraft(board: board, installations: []).weightMaterial, "Wolfram")

        let summary = try XCTUnwrap(InventoryQuery.items(in: saved, kind: .board).first)
        XCTAssertEqual(summary.weightMaterial, "Wolfram")
        XCTAssertTrue(summary.searchableText.contains("Wolfram"))

        let store = await MainActor.run { InventoryStore(repository: InMemoryInventoryRepository(snapshot: saved)) }
        await store.load()
        let suggestions = await store.weightMaterialSuggestions()
        XCTAssertEqual(suggestions.first, "Wolfram")
        for material in ["Messing", "Kupfer", "Aluminium", "Edelstahl"] {
            XCTAssertTrue(suggestions.contains(material), material)
        }
        XCTAssertEqual(suggestions.count, Set(suggestions.map { $0.lowercased() }).count)
    }

    func testInstanceLockAllowsOnlyOneHolderUntilReleased() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyboardManagerLock-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = InstanceLock(directoryURL: directory)
        let second = InstanceLock(directoryURL: directory)

        XCTAssertTrue(first.acquire())
        XCTAssertTrue(first.acquire(), "Repeated acquire by the holder is harmless.")
        XCTAssertFalse(second.acquire())

        first.release()
        XCTAssertTrue(second.acquire())
    }

    func testDataFolderSwitchCopiesCollectionAndParksOldCopy() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyboardManagerSwitch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let local = InventoryStorageLayout(rootURL: base.appendingPathComponent("Local"))
        let cloud = base.appendingPathComponent("Cloud")
        try FileManager.default.createDirectory(at: local.currentPhotosDirectoryURL, withIntermediateDirectories: true)
        try Data("db".utf8).write(to: local.currentDatabaseURL)
        try Data("photo".utf8).write(to: local.currentPhotosDirectoryURL.appendingPathComponent("a.jpg"))

        XCTAssertThrowsError(try DataFolderSwitch.perform(from: local, to: local.rootURL)) {
            XCTAssertEqual($0 as? DataFolderSwitchError, .sameFolder)
        }
        XCTAssertThrowsError(try DataFolderSwitch.perform(from: local, to: local.currentDirectoryURL)) {
            XCTAssertEqual($0 as? DataFolderSwitchError, .insideCurrentFolder)
        }

        try DataFolderSwitch.perform(from: local, to: cloud, parkOldCollection: true, now: Date(timeIntervalSince1970: 42))

        let target = InventoryStorageLayout(rootURL: cloud)
        XCTAssertEqual(try Data(contentsOf: target.currentDatabaseURL), Data("db".utf8))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: target.currentPhotosDirectoryURL.appendingPathComponent("a.jpg").path
        ))
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.currentDirectoryURL.path))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: local.backupsRootURL.appendingPathComponent("Current-before-folder-switch-42/inventory.sqlite").path
        ))
    }

    func testDataFolderSwitchKeepsCollectionAlreadyInTarget() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyboardManagerSwitch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let local = InventoryStorageLayout(rootURL: base.appendingPathComponent("Local"))
        let cloud = InventoryStorageLayout(rootURL: base.appendingPathComponent("Cloud"))
        for (layout, content) in [(local, "local"), (cloud, "cloud")] {
            try FileManager.default.createDirectory(at: layout.currentDirectoryURL, withIntermediateDirectories: true)
            try Data(content.utf8).write(to: layout.currentDatabaseURL)
        }

        try DataFolderSwitch.perform(from: local, to: cloud.rootURL, parkOldCollection: true)

        XCTAssertEqual(try Data(contentsOf: cloud.currentDatabaseURL), Data("cloud".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.currentDirectoryURL.path))
    }

    func testDataFolderSwitchWithoutCollectionStartsAnEmptyOne() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyboardManagerSwitch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let local = InventoryStorageLayout(rootURL: base.appendingPathComponent("Local"))
        let cloud = InventoryStorageLayout(rootURL: base.appendingPathComponent("Cloud"))

        try DataFolderSwitch.perform(from: local, to: cloud.rootURL)

        let loaded = try await SQLiteInventoryRepository(
            databaseURL: cloud.currentDatabaseURL,
            requiresDatabase: true
        ).loadSnapshot()
        XCTAssertEqual(loaded.counts.totalItems, 0)
    }

    func testLeavingSharedFolderKeepsItsCollectionForTheOtherMac() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyboardManagerSwitch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let cloud = InventoryStorageLayout(rootURL: base.appendingPathComponent("Cloud"))
        let local = base.appendingPathComponent("Local")
        try FileManager.default.createDirectory(at: cloud.currentDirectoryURL, withIntermediateDirectories: true)
        try Data("cloud".utf8).write(to: cloud.currentDatabaseURL)

        XCTAssertFalse(DataFolderSwitch.parksOldCollection(leaving: cloud))
        try DataFolderSwitch.perform(from: cloud, to: local)

        XCTAssertEqual(try Data(contentsOf: cloud.currentDatabaseURL), Data("cloud".utf8))
        XCTAssertEqual(
            try Data(contentsOf: InventoryStorageLayout(rootURL: local).currentDatabaseURL),
            Data("cloud".utf8)
        )
        XCTAssertTrue(DataFolderSwitch.parksOldCollection(leaving: .localDefault))
    }

    func testDataFolderOwnershipWarnsOnlyAboutOtherMacs() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyboardManagerOwner-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // Fixed names, so repeated runs do not pile up plists in ~/Library/Preferences.
        let suites = ["a", "b"].map { "KeyboardManagerOwnerTests.\($0)" }
        suites.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
        defer { suites.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) } }
        let macA = DataFolderOwnership(rootURL: root, defaults: UserDefaults(suiteName: suites[0])!, name: "A")
        let macB = DataFolderOwnership(rootURL: root, defaults: UserDefaults(suiteName: suites[1])!, name: "B")

        XCTAssertNil(macB.otherHolder())
        macA.claim()
        XCTAssertNil(macA.otherHolder(), "Own note, e.g. after a crash, does not warn.")
        XCTAssertEqual(macB.otherHolder()?.name, "A")
        macB.release()
        XCTAssertEqual(macB.otherHolder()?.name, "A", "B must not remove A's note.")
        macA.release()
        XCTAssertNil(macB.otherHolder())
    }

    func testRepositoryLeavesNoWALFileAfterSaving() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyboardManagerJournal-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("inventory.sqlite")
        let repository = SQLiteInventoryRepository(databaseURL: url)

        try await repository.saveSnapshot(.empty)
        _ = try await repository.loadSnapshot()

        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path + "-wal"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path + "-shm"))
    }

    func testKeycapAndSwitchPricesAreSavedShownAndOptional() throws {
        var keycaps = InventoryDraft(kind: .keycapSet, id: "k")
        keycaps.name = "GMK Olivia"
        keycaps.purchasePriceText = "129,90"
        keycaps.listEntries = ["Base", " Novelties", "Spacebars"]
        keycaps.kitPriceTexts = ["Novelties": "45", "Spacebars": " ", "Entfernt": "99"]
        var switches = InventoryDraft(kind: .switchSet, id: "s")
        switches.name = "Oil King"
        switches.purchasePriceText = "6,50"

        let editing = InventoryEditingService()
        var snapshot = try editing.saving(keycaps, newPhotos: [], in: .empty).snapshot
        snapshot = try editing.saving(switches, newPhotos: [], in: snapshot).snapshot

        XCTAssertEqual(snapshot.keycapSets[0].purchasePrice, Decimal(string: "129.9"))
        XCTAssertEqual(snapshot.keycapSets[0].kitPrices, ["Novelties": 45])
        XCTAssertEqual(snapshot.switchSets[0].pricePerTen, Decimal(string: "6.5"))

        let encoded = try JSONEncoder().encode(snapshot)
        XCTAssertEqual(try JSONDecoder().decode(InventorySnapshot.self, from: encoded), snapshot)

        let keycapRow = try XCTUnwrap(InventoryQuery.items(in: snapshot, kind: .keycapSet).first)
        XCTAssertEqual(keycapRow.priceValue, Decimal(string: "129.9"))
        XCTAssertTrue(keycapRow.kitPricesSummary.hasPrefix("Novelties "))
        let switchRow = try XCTUnwrap(InventoryQuery.items(in: snapshot, kind: .switchSet).first)
        XCTAssertEqual(switchRow.priceValue, Decimal(string: "6.5"))

        let reopened = InventoryDraft(keycapSet: snapshot.keycapSets[0])
        XCTAssertEqual(reopened.kitPriceTexts.mapValues(BoardValueFormat.parsePrice), ["Novelties": 45])

        keycaps.kitPriceTexts["Base"] = "teuer"
        XCTAssertThrowsError(try editing.saving(keycaps, newPhotos: [], in: .empty)) {
            XCTAssertEqual($0 as? InventoryEditingError, .invalidPrice("teuer"))
        }
        switches.purchasePriceText = "-1"
        XCTAssertThrowsError(try editing.saving(switches, newPhotos: [], in: .empty)) {
            XCTAssertEqual($0 as? InventoryEditingError, .invalidPrice("-1"))
        }
    }

    func testComponentsSavedBeforePricesExistedStillDecode() throws {
        var snapshot = InventorySnapshot.empty
        snapshot.keycapSets = [KeycapSet(id: "k", name: "Alt", kits: ["Base"])]
        snapshot.switchSets = [SwitchSet(id: "s", name: "Alt")]
        let data = try JSONEncoder().encode(snapshot)
        let json = String(decoding: data, as: UTF8.self)
        for key in ["legendMethod", "purchasePrice", "kitPrices", "purchaseDate", "pricePerTen"] {
            XCTAssertFalse(json.contains(key), key)
        }
        let decoded = try JSONDecoder().decode(InventorySnapshot.self, from: data)
        XCTAssertNil(decoded.keycapSets[0].legendMethod)
        XCTAssertNil(decoded.keycapSets[0].kitPrices)
        XCTAssertNil(decoded.keycapSets[0].purchaseDate)
        XCTAssertNil(decoded.switchSets[0].pricePerTen)
        XCTAssertNil(decoded.switchSets[0].status)
        XCTAssertNil(decoded.switchSets[0].purchaseDate)
        XCTAssertNil(decoded.switchSets[0].sourceShop)
        XCTAssertEqual(InventoryDraft(switchSet: decoded.switchSets[0], installations: []).status, "owned")
    }

    func testSwitchPurchaseFieldsAreSavedAndReopened() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var draft = InventoryDraft(kind: .switchSet, id: "s")
        draft.name = "Oil King"
        draft.status = BoardStatus.ordered.rawValue
        draft.purchaseDate = date
        draft.sourceShop = " Beispielshop "
        let saved = try InventoryEditingService().saving(draft, newPhotos: [], in: .empty).snapshot
        XCTAssertEqual(saved.switchSets[0].status, .ordered)
        XCTAssertEqual(saved.switchSets[0].purchaseDate, date)
        XCTAssertEqual(saved.switchSets[0].sourceShop, "Beispielshop")
        XCTAssertEqual(saved.libraryValues.valuesByKey["switchShops"], ["Beispielshop"])

        let reopened = InventoryDraft(switchSet: saved.switchSets[0], installations: [])
        XCTAssertEqual(reopened.status, "ordered")
        XCTAssertEqual(reopened.purchaseDate, date)
        XCTAssertEqual(reopened.sourceShop, "Beispielshop")
        XCTAssertEqual(InventoryQuery.items(in: saved, kind: .switchSet).first?.status, BoardStatus.ordered.title)
        XCTAssertTrue(BulkEditField.fields(for: .switchSet).contains(.sourceShop))
        XCTAssertEqual(BulkEditField.sourceShop.libraryKey(for: .switchSet), "switchShops")
    }

    func testKeycapPurchaseFieldsAreSavedLikeThoseOfBoards() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var draft = InventoryDraft(kind: .keycapSet, id: "k")
        draft.name = "GMK Olivia"
        draft.status = BoardStatus.ordered.rawValue
        draft.purchaseDate = date
        draft.sourceShop = " Beispielshop "
        let saved = try InventoryEditingService().saving(draft, newPhotos: [], in: .empty).snapshot
        XCTAssertEqual(saved.keycapSets[0].purchaseDate, date)
        XCTAssertEqual(saved.keycapSets[0].sourceShop, "Beispielshop")
        XCTAssertEqual(saved.libraryValues.valuesByKey["keycapShops"], ["Beispielshop"])
        XCTAssertEqual(InventoryDraft(keycapSet: saved.keycapSets[0]).purchaseDate, date)
        let row = try XCTUnwrap(InventoryQuery.items(in: saved, kind: .keycapSet).first)
        XCTAssertEqual(row.status, BoardStatus.ordered.title)
    }

    func testFreeTextKeycapStatusIsKept() throws {
        let editing = InventoryEditingService()
        var snapshot = InventorySnapshot.empty
        snapshot.keycapSets = [KeycapSet(id: "a", name: "A", status: "Im Group Buy"), KeycapSet(id: "b", name: "B", status: "vorhanden")]
        for item in snapshot.keycapSets {
            snapshot = try editing.saving(InventoryDraft(keycapSet: item), newPhotos: [], in: snapshot).snapshot
        }
        XCTAssertEqual(snapshot.keycapSets.map(\.status), ["Im Group Buy", "owned"])
        XCTAssertEqual(snapshot.keycapSets.map { $0.statusTitle(language: "de") }, ["Im Group Buy", "Vorhanden"])
    }

    func testLegendMethodIsSavedAndRemembered() throws {
        var draft = InventoryDraft(kind: .keycapSet, id: "k")
        draft.name = "Gemischt"
        draft.legendMethod = " Double Shot + Dye-Sub "
        let editing = InventoryEditingService()
        let saved = try editing.saving(draft, newPhotos: [], in: .empty).snapshot
        XCTAssertEqual(saved.keycapSets[0].legendMethod, "Double Shot + Dye-Sub")
        XCTAssertEqual(InventoryDraft(keycapSet: saved.keycapSets[0]).legendMethod, "Double Shot + Dye-Sub")
        XCTAssertEqual(saved.libraryValues.valuesByKey["keycapLegendMethods"], ["Double Shot + Dye-Sub"])
        let row = try XCTUnwrap(InventoryQuery.items(in: saved, kind: .keycapSet).first)
        XCTAssertEqual(row.legendMethod, "Double Shot + Dye-Sub")

        draft.legendMethod = " "
        XCTAssertNil(try editing.saving(draft, newPhotos: [], in: saved).snapshot.keycapSets[0].legendMethod)

        XCTAssertTrue(BulkEditField.fields(for: .keycapSet).contains(.legendMethod))
        XCTAssertFalse(BulkEditField.fields(for: .artisanSet).contains(.legendMethod))
    }

    func testRenamedKitKeepsItsPrice() {
        var draft = InventoryDraft(kind: .keycapSet)
        draft.listEntries = ["Base", "Novelties"]
        draft.kitPriceTexts = ["Base": "120", "Novelties": "45"]

        draft.updateListEntries(["Base", " Novelty"])
        XCTAssertEqual(draft.kitPriceTexts, ["Base": "120", "Novelty": "45"])

        // Cleared and typed again.
        draft.updateListEntries(["Base", ""])
        draft.updateListEntries(["Base", "Accents"])
        XCTAssertEqual(draft.kitPriceTexts, ["Base": "120", "Accents": "45"])

        // A removed kit does not pass its price on to a new one.
        draft.updateListEntries(["Base", ""])
        draft.updateListEntries(["Base"])
        draft.updateListEntries(["Base", ""])
        draft.updateListEntries(["Base", "Spacebars"])
        XCTAssertEqual(draft.kitPriceTexts, ["Base": "120"])

        draft.kitPriceTexts["Spacebars"] = "30"
        draft.updateListEntries(["Spacebars", "Base"])
        XCTAssertEqual(draft.kitPriceTexts, ["Base": "120", "Spacebars": "30"])
    }

    func testKitKeepsItsPriceWhenItsNamePassesAnotherKit() {
        func type(_ prices: [String: String], _ steps: [String]...) -> [String: String] {
            var draft = InventoryDraft(kind: .keycapSet)
            draft.listEntries = steps[0]
            draft.kitPriceTexts = prices
            steps.dropFirst().forEach { draft.updateListEntries($0) }
            return draft.kitPriceTexts
        }
        let both = ["Base": "100", "Base2": "20"]
        XCTAssertEqual(type(["Base2": "20"], ["Base", "Base2"], ["Base", "Base"], ["Base", "Base3"]), ["Base3": "20"])
        XCTAssertEqual(type(both, ["Base", "Base2"], ["Base", "Base"], ["Base", "Base3"]), ["Base": "100", "Base3": "20"])
        XCTAssertEqual(type(both, ["Base2", "Base"], ["Base", "Base"], ["Base3", "Base"]), ["Base": "100", "Base3": "20"])
        // The other kit is renamed while the name is doubled.
        XCTAssertEqual(type(both, ["Base", "Base2"], ["Base", "Base"], ["Core", "Base"]), ["Core": "100", "Base": "20"])
        // The price of a removed kit does not replace the one of the renamed kit.
        XCTAssertEqual(type(both, ["Base", "Base2"], ["Base"], ["Base2"], ["Base25"]), ["Base25": "100"])
    }

    func testPriceAndGramsParsing() {
        let cases: [(String, Decimal?)] = [
            ("349,99", Decimal(string: "349.99")),
            ("349.99", Decimal(string: "349.99")),
            ("1.234,50", Decimal(string: "1234.5")),
            ("1,234.50", Decimal(string: "1234.5")),
            ("1.234", 1234),
            ("275 €", 275),
            ("0", 0),
            ("abc", nil),
            ("-5", nil),
            ("", nil)
        ]
        for (text, expected) in cases {
            XCTAssertEqual(BoardValueFormat.parsePrice(text), expected, text)
        }
        XCTAssertEqual(BoardValueFormat.parseGrams("1200"), 1200)
        XCTAssertEqual(BoardValueFormat.parseGrams("1.200 g"), 1200)
        XCTAssertNil(BoardValueFormat.parseGrams("schwer"))
        XCTAssertNil(BoardValueFormat.parseGrams("0"))
    }

    func testBoardPurchaseAndSpecFieldsRoundTripThroughEditor() throws {
        var draft = InventoryDraft(kind: .board)
        draft.name = "Neo60"
        draft.status = BoardStatus.ordered.rawValue
        draft.purchasePriceText = "275,50"
        draft.purchaseDate = Date(timeIntervalSince1970: 1_700_000_000)
        draft.purchaseShop = " MonacoKeys "
        draft.mounting = "Gasket"
        draft.stabMount = " Screw-in "
        draft.plate = "Carbon"
        draft.sparePlates = " PC "
        draft.caseMaterial = "Kupfer"
        draft.layout = "ANSI"
        draft.typingAngle = "7°"
        draft.weightGramsText = "1.450"

        let saved = try InventoryEditingService().saving(draft, newPhotos: [], in: .empty).snapshot
        let board = try XCTUnwrap(saved.boards.first)

        XCTAssertEqual(board.status, .ordered)
        XCTAssertEqual(board.purchasePrice, Decimal(string: "275.5"))
        XCTAssertEqual(board.purchaseShop, "MonacoKeys")
        XCTAssertEqual(board.weightGrams, 1450)
        XCTAssertEqual(saved.libraryValues.valuesByKey["boardMountings"], ["Gasket"])
        XCTAssertEqual(board.stabMount, "Screw-in")
        XCTAssertEqual(board.sparePlates, "PC")
        XCTAssertEqual(saved.libraryValues.valuesByKey["plates"].map(Set.init), ["Carbon", "PC"])
        XCTAssertEqual(InventoryDraft(board: board, installations: []).sparePlates, "PC")
        XCTAssertEqual(saved.libraryValues.valuesByKey["boardStabMounts"], ["Screw-in"])
        let reopened = InventoryDraft(board: board, installations: [])
        XCTAssertEqual(BoardValueFormat.parsePrice(reopened.purchasePriceText), board.purchasePrice)
        XCTAssertEqual(reopened.status, "ordered")
        XCTAssertEqual(reopened.weightGramsText, "1450")

        draft.purchasePriceText = "teuer"
        XCTAssertThrowsError(try InventoryEditingService().saving(draft, newPhotos: [], in: .empty)) {
            XCTAssertEqual($0 as? InventoryEditingError, .invalidPrice("teuer"))
        }
    }

    func testStatisticsCountOwnedAndOrderedBoardsOnly() {
        var snapshot = InventorySnapshot.empty
        snapshot.boards = [
            Board(id: "1", name: "A", manufacturer: "Neo", color: "Schwarz", purchasePrice: 100),
            Board(id: "2", name: "B", manufacturer: "Neo", status: .ordered, purchasePrice: 300),
            Board(id: "3", name: "C", manufacturer: "Geon"),
            Board(id: "4", name: "D", manufacturer: "Alt", status: .sold, purchasePrice: 999),
            Board(id: "5", name: "E", manufacturer: "Traum", status: .wishlist, purchasePrice: 888)
        ]

        let statistics = InventoryStatistics(snapshot: snapshot)

        XCTAssertEqual(statistics.boards.count, 3)
        XCTAssertEqual(statistics.collectionValue, 400)
        XCTAssertEqual(statistics.boards.averagePrice, 200)
        XCTAssertEqual(statistics.boards.unpricedCount, 1)
        XCTAssertEqual(statistics.boardsByManufacturer.map(\.label), ["Neo", "Geon"])
        XCTAssertEqual(statistics.boardsByManufacturer.first?.count, 2)
        XCTAssertEqual(statistics.boardsByStatus.map(\.count), [2, 1, 1, 1])
        XCTAssertTrue(statistics.boardsByColor.contains { $0.label == L10n.text("Ohne Angabe") && $0.count == 2 })
    }

    func testStatisticsCountKitPricesOfKeycapSetsOnlyWithoutATotal() {
        var snapshot = InventorySnapshot.empty
        snapshot.boards = [Board(id: "b", name: "Board", purchasePrice: 400)]
        snapshot.keycapSets = [
            KeycapSet(
                id: "1", name: "A", manufacturer: "GMK", legendMethod: "Double Shot",
                kits: ["Base", "Novelties"], purchasePrice: 160, kitPrices: ["Base": 120, "Novelties": 40]
            ),
            KeycapSet(id: "2", name: "B", manufacturer: "GMK", status: "ordered", kits: ["Base"], kitPrices: ["Base": 80, "Entfernt": 999]),
            KeycapSet(id: "3", name: "C", status: "Im Regal"),
            KeycapSet(id: "4", name: "D", status: "sold", purchasePrice: 999),
            KeycapSet(id: "5", name: "E", status: "Wunschliste", purchasePrice: 888)
        ]

        let statistics = InventoryStatistics(snapshot: snapshot)

        XCTAssertEqual(statistics.keycapSets.count, 3)
        XCTAssertEqual(statistics.keycapSets.value, 240)
        XCTAssertEqual(statistics.keycapSets.averagePrice, 120)
        XCTAssertEqual(statistics.keycapSets.unpricedCount, 1)
        XCTAssertEqual(statistics.boards.value, 400)
        XCTAssertEqual(statistics.collectionValue, 640)
        XCTAssertEqual(statistics.keycapSetsByManufacturer.first, .init(label: "GMK", count: 2))
        XCTAssertEqual(
            statistics.keycapSetsByStatus.map(\.label),
            BoardStatus.allCases.map(\.title) + ["Im Regal"]
        )
        XCTAssertTrue(statistics.keycapSetsByLegendMethod.contains(.init(label: "Double Shot", count: 1)))
    }

    func testStatisticsCountSwitchesByStockAndPricePerTen() {
        var snapshot = InventorySnapshot.empty
        snapshot.boards = [Board(id: "b", name: "Board", purchasePrice: 400)]
        snapshot.switchSets = [
            SwitchSet(id: "1", name: "A", switchType: "Linear", isFactoryLubed: true, quantity: 90, pricePerTen: 4),
            SwitchSet(id: "2", name: "B", switchType: "Linear", quantity: 10, pricePerTen: 14, status: .ordered),
            SwitchSet(id: "3", name: "C", switchType: "Tactile", quantity: 70),
            SwitchSet(id: "4", name: "D", quantity: 90, pricePerTen: 99, status: .sold),
            SwitchSet(id: "5", name: "E", quantity: 90, pricePerTen: 88, status: .wishlist)
        ]

        let statistics = InventoryStatistics(snapshot: snapshot)

        XCTAssertEqual(statistics.switchSets.count, 3)
        XCTAssertEqual(statistics.switchSets.value, 50)
        XCTAssertEqual(statistics.switchSets.unpricedCount, 1)
        XCTAssertEqual(statistics.switchQuantity, 170)
        XCTAssertEqual(statistics.averageSwitchPricePerTen, 5)
        XCTAssertEqual(statistics.collectionValue, 450)
        XCTAssertEqual(statistics.switchSetsByStatus.map(\.count), [2, 1, 1, 1])
        XCTAssertEqual(statistics.switchSetsByType.first, .init(label: "Linear", count: 2))
        XCTAssertEqual(statistics.switchSetsByFactoryLube.map(\.count), [2, 1])
        XCTAssertNil(InventoryStatistics(snapshot: .empty).averageSwitchPricePerTen)
    }

    func testStatisticsFoldRareValuesAndFilterByStatusAndWeight() {
        let values = (1...12).map { "Marke \($0)" }
        let buckets = InventoryStatistics.buckets(values)
        XCTAssertEqual(buckets.count, InventoryStatistics.maximumBuckets)
        XCTAssertEqual(buckets.last?.label, L10n.text("Weitere"))
        XCTAssertEqual(buckets.map(\.count).reduce(0, +), 12)

        var snapshot = InventorySnapshot.empty
        snapshot.boards = [
            Board(id: "1", name: "Messing", weightMaterial: "Messing"),
            Board(id: "2", name: "Verkauft", weightMaterial: "Kupfer", status: .sold)
        ]
        var filters = InventoryFilters()
        filters.weightMaterial = "Messing"
        XCTAssertEqual(
            InventoryQuery.results(in: snapshot, kind: .board, filters: filters, sort: .name).map(\.name),
            ["Messing"]
        )
        filters = InventoryFilters()
        filters.status = BoardStatus.sold.title
        XCTAssertFalse(filters.isEmpty(for: .board))
        XCTAssertEqual(
            InventoryQuery.results(in: snapshot, kind: .board, filters: filters, sort: .name).map(\.name),
            ["Verkauft"]
        )
    }

    func testPrimaryNavigationUsesOverviewGalleryCaptureOrder() {
        XCTAssertEqual(AppRoute.primary, [.overview, .gallery, .capture])
    }

    func testPrimaryDetailSortUsesAConcreteLabelForEachInventoryKind() {
        XCTAssertEqual(InventorySort.primaryDetail.title(for: .board), "Format")
        XCTAssertEqual(InventorySort.primaryDetail.title(for: .keycapSet), "Profil")
        XCTAssertEqual(InventorySort.primaryDetail.title(for: .artisanSet), "Profil")
        XCTAssertEqual(InventorySort.primaryDetail.title(for: .switchSet), "Typ")
    }

    func testAllV1PinValuesHaveStableDisplayNames() {
        XCTAssertEqual(SwitchPins.three.rawValue, "3")
        XCTAssertEqual(SwitchPins.five.rawValue, "5")
        XCTAssertEqual(SwitchPins.hallEffect.rawValue, "HE")
        XCTAssertEqual(SwitchPins.three.displayName, "3 PIN")
        XCTAssertEqual(SwitchPins.five.displayName, "5 PIN")
        XCTAssertEqual(SwitchPins.hallEffect.displayName, "HE")
    }

    func testAvailableSwitchQuantityNeverBecomesNegative() {
        let switches = SwitchSet(id: "switches-a", name: "Test", quantity: 70)
        let installations = [
            SwitchInstallation(switchSetID: "switches-a", boardID: "board-a", quantity: 40),
            SwitchInstallation(switchSetID: "switches-a", boardID: "board-b", quantity: 45)
        ]

        XCTAssertEqual(switches.installedQuantity(in: installations), 85)
        XCTAssertEqual(switches.availableQuantity(in: installations), 0)
    }

    func testMainPhotoMustBelongToBoardPhotoIDs() {
        let valid = Board(id: "board-a", photoIDs: ["photo-a"], mainPhotoID: "photo-a")
        let invalid = Board(id: "board-b", photoIDs: [], mainPhotoID: "photo-a")

        XCTAssertTrue(valid.hasValidMainPhoto)
        XCTAssertFalse(invalid.hasValidMainPhoto)
    }

    func testLegacyImportedPhotoPrefixResolvesInsideManagedPhotosDirectory() {
        let legacy = PhotoRecord(
            id: "photo-a",
            owner: PhotoOwner(type: .board, id: "board-a"),
            originalName: "photo-a.jpg",
            mimeType: .jpeg,
            pixelWidth: 1,
            pixelHeight: 1,
            addedAt: .now,
            relativeFileName: "Photos/photo-a.jpg"
        )
        let unsafe = PhotoRecord(
            id: "photo-a",
            owner: PhotoOwner(type: .board, id: "board-a"),
            originalName: "photo-a.jpg",
            mimeType: .jpeg,
            pixelWidth: 1,
            pixelHeight: 1,
            addedAt: .now,
            relativeFileName: "Photos/../photo-a.jpg"
        )

        XCTAssertEqual(legacy.managedFileName, "photo-a.jpg")
        XCTAssertNil(unsafe.managedFileName)
    }

    func testPCBRoundTripsThroughEditorAndFollowsItsBoard() throws {
        let service = InventoryEditingService()
        var boardDraft = InventoryDraft(kind: .board)
        boardDraft.name = "Neo65"
        var snapshot = try service.saving(boardDraft, newPhotos: [], in: .empty).snapshot
        let boardID = try XCTUnwrap(snapshot.boards.first?.id)

        var draft = InventoryDraft(kind: .pcb)
        draft.name = " Neo65 Tri-Mode PCB "
        draft.manufacturer = "Qwertykeys"
        draft.format = "65%"
        draft.switchType = "MX"
        draft.mounting = "Hotswap"
        draft.firmware = " VIAL "
        draft.connection = "Tri-Mode"
        draft.listEntries = ["ANSI", "Split Backspace", "ansi", " "]
        draft.status = BoardStatus.ordered.rawValue
        draft.mountedBoardID = boardID
        snapshot = try service.saving(draft, newPhotos: [], in: snapshot).snapshot

        let pcb = try XCTUnwrap(snapshot.pcbs.first)
        XCTAssertEqual(pcb.name, "Neo65 Tri-Mode PCB")
        XCTAssertEqual(pcb.firmware, "VIAL")
        XCTAssertEqual(pcb.features, ["ANSI", "Split Backspace"])
        XCTAssertEqual(pcb.status, .ordered)
        XCTAssertEqual(snapshot.counts.pcbs, 1)
        XCTAssertEqual(snapshot.libraryValues.valuesByKey["pcbFirmwares"], ["VIAL"])
        XCTAssertNil(snapshot.libraryValues.valuesByKey["pcbs"], "Das Board-Feld PCB hat eine eigene Liste.")
        XCTAssertEqual(InventoryDraft(kind: .pcb, id: pcb.id, in: snapshot)?.listEntries, pcb.features)

        let boardSummary = try XCTUnwrap(InventoryQuery.items(in: snapshot, kind: .board).first)
        XCTAssertTrue(boardSummary.metadata.contains { $0.value == "Neo65 Tri-Mode PCB" })
        let pcbSummary = try XCTUnwrap(InventoryQuery.items(in: snapshot, kind: .pcb).first)
        XCTAssertEqual(pcbSummary.mountedBoardSummary, "Neo65")
        XCTAssertEqual(pcbSummary.status, BoardStatus.ordered.title)

        let withoutBoard = try service.deleting(kind: .board, id: boardID, in: snapshot).snapshot
        XCTAssertNil(withoutBoard.pcbs.first?.mountedBoardID)
        let withoutPCB = try service.deleting(kind: .pcb, id: pcb.id, in: snapshot).snapshot
        XCTAssertTrue(withoutPCB.pcbs.isEmpty)
    }

    func testSnapshotsSavedBeforePCBsExistedStillDecode() throws {
        var snapshot = InventorySnapshot.empty
        snapshot.boards = [Board(id: "board-a", name: "Alt")]
        let data = try JSONEncoder().encode(snapshot)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(object.removeValue(forKey: "pcbs"))
        let oldData = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(InventorySnapshot.self, from: oldData)
        XCTAssertEqual(decoded.boards.map(\.name), ["Alt"])
        XCTAssertTrue(decoded.pcbs.isEmpty)
    }

    func testSnapshotCountsAllInventoryKinds() {
        var snapshot = InventorySnapshot.empty
        snapshot.boards = [Board(id: "board-a")]
        snapshot.keycapSets = [KeycapSet(id: "keycap-a")]
        snapshot.artisanSets = [ArtisanSet(id: "artisan-a")]
        snapshot.switchSets = [SwitchSet(id: "switch-a")]
        snapshot.pcbs = [PCB(id: "pcb-a")]

        XCTAssertEqual(snapshot.counts.totalItems, 5)
        XCTAssertEqual(snapshot.counts.value(for: .pcb), 1)
        XCTAssertEqual(snapshot.counts.value(for: .switchSet), 1)
    }

    func testPresentationKeepsUniqueExternalImportImagesSeparateFromLocalPhotos() throws {
        var snapshot = InventorySnapshot.empty
        snapshot.keycapSets = [
            KeycapSet(
                id: "keycap-a",
                name: "Imported",
                photoIDs: ["local-photo"],
                coverURL: "https://example.com/cover.png",
                externalImageURLs: [
                    "https://example.com/cover.png",
                    "https://example.com/detail.png"
                ]
            )
        ]

        let item = try XCTUnwrap(
            InventoryQuery.items(in: snapshot, kind: .keycapSet).first
        )

        XCTAssertEqual(item.photoCount, 1)
        XCTAssertEqual(item.externalImageCount, 2)
        XCTAssertEqual(
            item.externalImageURLs,
            [
                "https://example.com/cover.png",
                "https://example.com/detail.png"
            ]
        )
    }

    func testBoardSpotlightMetadataIncludesLinkedKeycapsAndSwitchQuantities() throws {
        var snapshot = InventorySnapshot.empty
        snapshot.boards = [Board(id: "board-a", name: "Board", keycapSetID: "keycap-a")]
        snapshot.keycapSets = [KeycapSet(id: "keycap-a", name: "Keycaps")]
        snapshot.switchSets = [SwitchSet(id: "switch-a", name: "Switches")]
        snapshot.switchInstallations = [
            SwitchInstallation(switchSetID: "switch-a", boardID: "board-a", quantity: 68)
        ]

        let item = try XCTUnwrap(InventoryQuery.items(in: snapshot, kind: .board).first)
        let metadata = Dictionary(uniqueKeysWithValues: item.metadata.map { ($0.label, $0.value) })

        XCTAssertEqual(metadata[L10n.text("Keycaps")], "Keycaps")
        XCTAssertEqual(metadata[L10n.text("Switches")], "Switches · 68 Stück")
    }

    func testOverviewPresentationRestoresV1RelationsStockAndListsForAllKinds() throws {
        var snapshot = InventorySnapshot.empty
        snapshot.boards = [
            Board(
                id: "board-a",
                name: "Board A",
                keycapSetID: "keycap-a",
                photoIDs: ["board-photo"],
                mainPhotoID: "board-photo"
            )
        ]
        snapshot.keycapSets = [
            KeycapSet(
                id: "keycap-a",
                name: "Keycaps A",
                kits: ["Base", "Numpad"],
                mountedBoardID: "board-a"
            )
        ]
        snapshot.artisanSets = [
            ArtisanSet(
                id: "artisan-a",
                name: "Artisan A",
                tags: ["Resin", "Blue"],
                mountedBoardID: "board-a"
            )
        ]
        snapshot.switchSets = [
            SwitchSet(
                id: "switch-a",
                name: "Switch A",
                switchType: "Linear",
                operatingForce: "55g",
                quantity: 105
            )
        ]
        snapshot.switchInstallations = [
            SwitchInstallation(
                switchSetID: "switch-a",
                boardID: "board-a",
                quantity: 87
            )
        ]

        let board = try XCTUnwrap(
            InventoryQuery.items(in: snapshot, kind: .board).first
        )
        XCTAssertEqual(board.keycapsSummary, "Keycaps A")
        XCTAssertEqual(board.switchesSummary, "Switch A · 87 Stück")
        XCTAssertEqual(board.mainPhotoID, "board-photo")

        let keycaps = try XCTUnwrap(
            InventoryQuery.items(in: snapshot, kind: .keycapSet).first
        )
        XCTAssertEqual(keycaps.contentsSummary, "Base, Numpad")
        XCTAssertEqual(keycaps.mountedBoardSummary, "Board A")

        let artisan = try XCTUnwrap(
            InventoryQuery.items(in: snapshot, kind: .artisanSet).first
        )
        XCTAssertEqual(artisan.contentsSummary, "Resin, Blue")
        XCTAssertEqual(artisan.mountedBoardSummary, "Board A")

        let switches = try XCTUnwrap(
            InventoryQuery.items(in: snapshot, kind: .switchSet).first
        )
        XCTAssertEqual(switches.stockSummary, "105 / 87 / 18")
        XCTAssertEqual(switches.mountedBoardSummary, "Board A (87)")
        XCTAssertEqual(switches.operatingForce, "55g")
    }

    func testOverviewBoardUsesLegacyNamesUntilRelationsCanBeResolved() throws {
        var snapshot = InventorySnapshot.empty
        snapshot.boards = [
            Board(
                id: "board-a",
                name: "Board A",
                legacyKeycapsName: "Legacy Caps",
                legacySwitchesName: "Legacy Switches"
            )
        ]

        let board = try XCTUnwrap(
            InventoryQuery.items(in: snapshot, kind: .board).first
        )

        XCTAssertEqual(board.keycapsSummary, "Legacy Caps")
        XCTAssertEqual(board.switchesSummary, "Legacy Switches")
    }

    func testPerformanceFilteringAndSortingLargeBoardInventory() {
        var snapshot = InventorySnapshot.empty
        snapshot.boards = (0..<5_000).map { index in
            Board(
                id: "board-\(index)",
                name: index.isMultiple(of: 10) ? "Aurora \(index)" : "Board \(index)",
                manufacturer: index.isMultiple(of: 2) ? "Maker A" : "Maker B",
                format: index.isMultiple(of: 3) ? "65%" : "TKL",
                remark: "Performance fixture \(index)"
            )
        }
        let filters = InventoryFilters(searchText: "Aurora", manufacturer: "Maker A")

        measure {
            let results = InventoryQuery.results(
                in: snapshot,
                kind: .board,
                filters: filters,
                sort: .name
            )
            XCTAssertEqual(results.count, 500)
        }
    }
}
