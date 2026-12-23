import Foundation
import XCTest
import ZIPFoundation
@testable import KeyboardManager

final class BackupArchiveReaderTests: XCTestCase {
    func testValidSchemaSixBackupProducesReadOnlyDryRun() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let before = try Data(contentsOf: fixture.archiveURL)
        let result = try await BackupArchiveReader().inspect(at: fixture.archiveURL)
        let after = try Data(contentsOf: fixture.archiveURL)

        XCTAssertEqual(before, after, "Der Prüflauf darf die Quelle nicht verändern.")
        XCTAssertEqual(result.report.schemaVersion, 6)
        XCTAssertEqual(result.report.sourceVersion, "1.3.2-test")
        XCTAssertEqual(result.report.counts.boards, 1)
        XCTAssertEqual(result.report.counts.photos, 1)
        XCTAssertEqual(result.snapshot.boards.first?.id, "board_1")
        XCTAssertEqual(result.snapshot.photos.first?.owner, PhotoOwner(type: .board, id: "board_1"))
        XCTAssertTrue(result.report.canImport)
        XCTAssertEqual(result.report.errorCount, 0)
    }

    func testUnexpectedTraversalEntryIsRejected() async throws {
        let fixture = try makeFixture(extraEntries: ["../escape.txt": Data("nope".utf8)])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        do {
            _ = try await BackupArchiveReader().inspect(at: fixture.archiveURL)
            XCTFail("Ein unerwarteter Pfad muss blockiert werden.")
        } catch let error as BackupArchiveReaderError {
            guard case .unsafeArchiveEntry = error else {
                return XCTFail("Unerwarteter Fehler: \(error)")
            }
        }
    }

    func testSchemasThreeThroughFiveAreNormalized() async throws {
        for schemaVersion in 3...5 {
            let fixture = try makeFixture(schemaVersion: schemaVersion)
            defer { try? FileManager.default.removeItem(at: fixture.directory) }

            let result = try await BackupArchiveReader().inspect(at: fixture.archiveURL)

            XCTAssertEqual(result.report.schemaVersion, schemaVersion)
            XCTAssertEqual(result.report.counts.keycapSets, schemaVersion >= 4 ? 1 : 0)
            XCTAssertEqual(result.report.counts.artisanSets, schemaVersion >= 5 ? 1 : 0)
            XCTAssertEqual(result.report.counts.switchSets, 0)
            XCTAssertEqual(result.snapshot.photos.first?.owner, PhotoOwner(type: .board, id: "board_1"))
            XCTAssertEqual(issueCount("legacy-zip-schema", in: result.report), 1)
            XCTAssertTrue(result.report.canImport)
        }
    }

    func testUnsupportedSchemaIsRejectedBeforeTransformation() async throws {
        let fixture = try makeFixture(schemaVersion: 2)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        do {
            _ = try await BackupArchiveReader().inspect(at: fixture.archiveURL)
            XCTFail("Schema 2 ist kein ZIP-Backup-Schema.")
        } catch let error as BackupArchiveReaderError {
            guard case let .unsupportedSchema(version) = error else {
                return XCTFail("Unerwarteter Fehler: \(error)")
            }
            XCTAssertEqual(version, 2)
        }
    }

    /// Backup written by the Windows/Linux desktop app (github.com/Dub76/keeb-shelf-desktop).
    func testDesktopAppBackupIsImportable() async throws {
        let path = ProcessInfo.processInfo.environment["KEYBOARD_MANAGER_DESKTOP_BACKUP"] ?? ""
        try XCTSkipIf(path.isEmpty, "Set KEYBOARD_MANAGER_DESKTOP_BACKUP to a desktop backup ZIP.")

        let result = try await BackupArchiveReader().inspect(at: URL(fileURLWithPath: path))

        XCTAssertEqual(result.report.errorCount, 0, "Issues: \(result.report.issues)")
        XCTAssertTrue(result.report.canImport)
        let board = try XCTUnwrap(result.snapshot.boards.first { $0.name == "Desktop Testboard" })
        XCTAssertEqual(board.status, .ordered)
        XCTAssertEqual(board.purchasePrice, Decimal(string: "199.5"))
        XCTAssertNotNil(board.keycapSetID)
        XCTAssertEqual(board.photoIDs.count, 1)
        let pcb = try XCTUnwrap(result.snapshot.pcbs.first)
        XCTAssertEqual(pcb.features, ["ISO", "Per-Key RGB"])
        XCTAssertEqual(pcb.mountedBoardID, board.id)
        XCTAssertEqual(result.snapshot.switchInstallations.map(\.quantity), [70])
        print("Desktop backup issues:", result.report.issues.map { "\($0.code) \($0.severity)" })
    }

    func testUnreadableValuesAreLeftOutInsteadOfRejectingTheBackup() async throws {
        let fixture = try makeFixture(boardFields: [
            "purchasePrice": ["a": 1], "weightGrams": 12.5, "remark": 5, "manufacturer": "KBDfans",
            "switchSetIds": [7], "switchSetQuantities": ["switch_1": 1.5]
        ], keycapSets: [[
            "id": "keycap_1", "name": "Olivia", "kits": "Base", "purchasePrice": NSDecimalNumber(string: "349.99"),
            "kitPrices": ["Base": NSDecimalNumber(string: "120.1"), "Alt": "x"]
        ]])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let result = try await BackupArchiveReader().inspect(at: fixture.archiveURL)

        XCTAssertTrue(result.report.canImport)
        XCTAssertEqual(issueCount("unreadable-values", in: result.report), 7)
        let board = try XCTUnwrap(result.snapshot.boards.first)
        XCTAssertEqual(board.name, "Testboard")
        XCTAssertEqual(board.manufacturer, "KBDfans")
        XCTAssertNil(board.purchasePrice)
        XCTAssertEqual(board.photoIDs, ["photo_1"])
        let keycaps = try XCTUnwrap(result.snapshot.keycapSets.first)
        XCTAssertEqual(keycaps.purchasePrice, Decimal(string: "349.99"))
        XCTAssertEqual(keycaps.kitPrices?["Base"], Decimal(string: "120.1"))
        XCTAssertEqual(keycaps.kitPrices?.count, 1)
    }

    func testDamagedSectionStillRejectsTheBackup() async throws {
        for damaged: Any in [5, ["x"], [["id": 5, "name": "Ohne ID"]]] {
            let fixture = try makeFixture(manifestFields: ["keycapSets": damaged])
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            do {
                _ = try await BackupArchiveReader().inspect(at: fixture.archiveURL)
                XCTFail("Accepted a damaged section: \(damaged)")
            } catch is BackupArchiveReaderError {}
        }
    }

    private func issueCount(_ code: String, in report: BackupInspectionReport) -> Int {
        report.issues.first(where: { $0.code == code })?.affectedItems ?? 0
    }

    private func makeFixture(
        schemaVersion: Int = 6,
        extraEntries: [String: Data] = [:],
        boardFields: [String: Any] = [:],
        keycapSets customKeycapSets: [[String: Any]]? = nil,
        manifestFields: [String: Any] = [:]
    ) throws -> (directory: URL, archiveURL: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyboardManagerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let archiveURL = directory.appendingPathComponent("fixture.zip")
        let archive = try Archive(url: archiveURL, accessMode: .create)

        let imageData = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        var photo: [String: Any] = [
            "id": "photo_1",
            "name": "pixel.png",
            "type": "image/png",
            "width": 1,
            "height": 1,
            "addedAt": 1_700_000_000_000,
            "file": "photos/photo_1.png"
        ]
        if schemaVersion >= 4 {
            photo["ownerType"] = "board"
            photo["ownerId"] = "board_1"
        } else {
            photo["boardId"] = "board_1"
        }
        let keycapSets: [[String: Any]] = customKeycapSets ?? ((4...5).contains(schemaVersion)
            ? [["id": "keycap_1", "name": "Historisches Keycap-Set"]]
            : [])
        let artisanSets: [[String: Any]] = schemaVersion == 5
            ? [["id": "artisan_1", "name": "Historischer Artisan"]]
            : []
        let board: [String: Any] = [
            "id": "board_1",
            "name": "Testboard",
            "photoIds": ["photo_1"],
            "mainPhotoId": "photo_1"
        ]
        let manifest: [String: Any] = [
            "schemaVersion": schemaVersion,
            "format": "keyboard-manager-zip",
            "meta": [
                "version": "1.3.2-test",
                "createdAt": 1_700_000_000_000,
                "updatedAt": 1_700_000_001_000,
                "language": "de"
            ],
            "lists": [String: [String]](),
            "boards": [board.merging(boardFields) { $1 }],
            "keycapSets": keycapSets,
            "artisanSets": artisanSets,
            "switchSets": [],
            "photos": [photo]
        ]

        try add(JSONSerialization.data(withJSONObject: manifest.merging(manifestFields) { $1 }, options: [.sortedKeys]), at: "manifest.json", to: archive)
        try add(imageData, at: "photos/photo_1.png", to: archive)
        for (path, data) in extraEntries {
            try add(data, at: path, to: archive)
        }
        return (directory, archiveURL)
    }

    private func add(_ data: Data, at path: String, to archive: Archive) throws {
        try archive.addEntry(
            with: path,
            type: .file,
            uncompressedSize: Int64(data.count),
            compressionMethod: .deflate
        ) { position, size in
            let start = Int(position)
            return data.subdata(in: start..<(start + size))
        }
    }
}
