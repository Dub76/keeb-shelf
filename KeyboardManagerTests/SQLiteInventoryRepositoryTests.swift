import Foundation
import SQLite3
import XCTest
@testable import KeyboardManager

final class SQLiteInventoryRepositoryTests: XCTestCase {
    func testMissingDatabaseLoadsEmptySnapshotWithoutCreatingFiles() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let repository = SQLiteInventoryRepository(databaseURL: fixture.databaseURL)

        let snapshot = try await repository.loadSnapshot()

        XCTAssertEqual(snapshot, .empty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.databaseURL.path))
    }

    func testChosenFolderWithoutDatabaseIsNeverTreatedAsAnEmptyCollection() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let folder = fixture.directory.appendingPathComponent("Sammlung", isDirectory: true)
        let databaseURL = InventoryStorageLayout(rootURL: folder).currentDatabaseURL
        try SQLiteInventoryRepository.createEmptyDatabase(at: databaseURL)
        let repository = SQLiteInventoryRepository(databaseURL: databaseURL, requiresDatabase: true)
        let empty = try await repository.loadSnapshot()
        XCTAssertEqual(empty.counts.totalItems, 0)
        try await repository.saveSnapshot(sampleSnapshot())

        let moved = fixture.directory.appendingPathComponent("Verschoben", isDirectory: true)
        try FileManager.default.moveItem(at: folder, to: moved)
        do {
            _ = try await repository.loadSnapshot()
            XCTFail("A moved folder must not load as an empty collection")
        } catch let SQLiteInventoryRepositoryError.collectionMissing(path) {
            XCTAssertTrue(path.hasSuffix("/Sammlung"), path)
        }
        do {
            try await repository.saveSnapshot(sampleSnapshot())
            XCTFail("Saving must not start a second collection at the old place")
        } catch SQLiteInventoryRepositoryError.collectionMissing {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))

        try FileManager.default.moveItem(at: moved, to: folder)
        let loaded = try await repository.loadSnapshot()
        XCTAssertEqual(loaded, sampleSnapshot())
    }

    func testSnapshotRoundTripsThroughSQLiteAndPassesIntegrityCheck() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let repository = SQLiteInventoryRepository(databaseURL: fixture.databaseURL)
        let expected = sampleSnapshot()

        try await repository.saveSnapshot(expected)
        let loaded = try await repository.loadSnapshot()
        try await repository.verifyIntegrity()

        XCTAssertEqual(loaded, expected)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.databaseURL.path))
    }

    func testSavingASecondSnapshotReplacesTheSingleCommittedState() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let repository = SQLiteInventoryRepository(databaseURL: fixture.databaseURL)
        var replacement = sampleSnapshot()
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        replacement.boards.append(Board(
            id: "board_2",
            name: "Zweites Board",
            createdAt: timestamp,
            updatedAt: timestamp
        ))

        try await repository.saveSnapshot(sampleSnapshot())
        try await repository.saveSnapshot(replacement)
        let loaded = try await repository.loadSnapshot()

        XCTAssertEqual(loaded, replacement)
    }

    func testSaveKeepsAStateWrittenByAnotherMac() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let here = SQLiteInventoryRepository(databaseURL: fixture.databaseURL)
        let otherMac = SQLiteInventoryRepository(databaseURL: fixture.databaseURL)
        try await here.saveSnapshot(sampleSnapshot())
        var foreign = try await otherMac.loadSnapshot()
        foreign.boards[0].name = "Vom anderen Mac"
        try await otherMac.saveSnapshot(foreign)

        do {
            try await here.saveSnapshot(sampleSnapshot())
            XCTFail("A foreign change must not be overwritten")
        } catch SQLiteInventoryRepositoryError.changedElsewhere {}

        let reloaded = try await here.loadSnapshot()
        XCTAssertEqual(reloaded, foreign)
        try await here.saveSnapshot(sampleSnapshot())
    }

    func testSaveDetectsACollectionThatAppearedAfterAnEmptyStart() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let here = SQLiteInventoryRepository(databaseURL: fixture.databaseURL)
        let empty = try await here.loadSnapshot()
        try await SQLiteInventoryRepository(databaseURL: fixture.databaseURL).saveSnapshot(sampleSnapshot())

        do {
            try await here.saveSnapshot(empty)
            XCTFail("The synced collection must not be replaced by an empty one")
        } catch SQLiteInventoryRepositoryError.changedElsewhere {}
    }

    func testSaveCreatesMissingParentDirectories() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let databaseURL = fixture.directory
            .appendingPathComponent("Neu/Current", isDirectory: true)
            .appendingPathComponent("inventory.sqlite")
        let repository = SQLiteInventoryRepository(databaseURL: databaseURL)

        try await repository.saveSnapshot(sampleSnapshot())
        let loaded = try await repository.loadSnapshot()

        XCTAssertEqual(loaded, sampleSnapshot())
    }

    func testDatabaseKeepsOneRowSchemaVersionAndSingleFileJournal() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let repository = SQLiteInventoryRepository(databaseURL: fixture.databaseURL)

        try await repository.saveSnapshot(sampleSnapshot())
        try await repository.saveSnapshot(sampleSnapshot())

        XCTAssertEqual(
            try queryText("SELECT COUNT(*) || '/' || MAX(schema_version) FROM app_snapshot;", at: fixture.databaseURL),
            "1/\(SQLiteInventoryRepository.schemaVersion)"
        )
        XCTAssertEqual(try queryText("PRAGMA user_version;", at: fixture.databaseURL), "1")
        XCTAssertEqual(try queryText("PRAGMA journal_mode;", at: fixture.databaseURL), "delete")
        // Only the main file may remain: iCloud Drive must never see a lone -wal or -journal file.
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path),
            ["inventory.sqlite"]
        )
    }

    func testDatabaseWithoutSnapshotRowLoadsEmptySnapshot() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let repository = SQLiteInventoryRepository(databaseURL: fixture.databaseURL)
        try await repository.saveSnapshot(sampleSnapshot())
        try execute("DELETE FROM app_snapshot;", at: fixture.databaseURL)

        let loaded = try await repository.loadSnapshot()

        XCTAssertEqual(loaded, .empty)
    }

    func testUnreadableSnapshotJSONThrowsDecodeError() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let repository = SQLiteInventoryRepository(databaseURL: fixture.databaseURL)
        try await repository.saveSnapshot(sampleSnapshot())
        try execute(
            "UPDATE app_snapshot SET snapshot_json = CAST('kein json' AS BLOB) WHERE id = 1;",
            at: fixture.databaseURL
        )

        do {
            _ = try await repository.loadSnapshot()
            XCTFail("Ein unlesbarer Snapshot darf nicht als Bestand geladen werden.")
        } catch let error as SQLiteInventoryRepositoryError {
            guard case .decode = error else {
                return XCTFail("Unerwarteter Fehler: \(error)")
            }
        }
    }

    func testFileThatIsNotADatabaseIsNeitherLoadedNorOverwritten() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let garbage = Data(repeating: 0x41, count: 4_096)
        try garbage.write(to: fixture.databaseURL)
        let repository = SQLiteInventoryRepository(databaseURL: fixture.databaseURL)

        do {
            _ = try await repository.loadSnapshot()
            XCTFail("Eine beschädigte Datenbank darf nicht als leerer Bestand gelten.")
        } catch {
            XCTAssertTrue(error is SQLiteInventoryRepositoryError, "Unerwarteter Fehler: \(error)")
        }
        do {
            try await repository.saveSnapshot(sampleSnapshot())
            XCTFail("Speichern über eine beschädigte Datenbank muss scheitern.")
        } catch {
            XCTAssertTrue(error is SQLiteInventoryRepositoryError, "Unerwarteter Fehler: \(error)")
        }

        XCTAssertEqual(try Data(contentsOf: fixture.databaseURL), garbage)
    }

    func testIntegrityCheckFailsWhenDatabaseFileIsMissing() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let repository = SQLiteInventoryRepository(databaseURL: fixture.databaseURL)

        do {
            try await repository.verifyIntegrity()
            XCTFail("Ohne Datenbankdatei darf die Integritätsprüfung nicht bestehen.")
        } catch let error as SQLiteInventoryRepositoryError {
            guard case .integrity = error else {
                return XCTFail("Unerwarteter Fehler: \(error)")
            }
        }
    }

    private func openRawDatabase(at url: URL) throws -> OpaquePointer {
        var database: OpaquePointer?
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              let database else {
            sqlite3_close(database)
            throw RawSQLiteError(message: "open \(url.path)")
        }
        return database
    }

    private func execute(_ sql: String, at url: URL) throws {
        let database = try openRawDatabase(at: url)
        defer { sqlite3_close(database) }
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
            throw RawSQLiteError(message: String(cString: sqlite3_errmsg(database)))
        }
    }

    private func queryText(_ sql: String, at url: URL) throws -> String? {
        let database = try openRawDatabase(at: url)
        defer { sqlite3_close(database) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            throw RawSQLiteError(message: String(cString: sqlite3_errmsg(database)))
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let text = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: text)
    }

    private func makeFixture() throws -> (directory: URL, databaseURL: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyboardManagerSQLiteTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (directory, directory.appendingPathComponent("inventory.sqlite"))
    }

    private func sampleSnapshot() -> InventorySnapshot {
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        return InventorySnapshot(
            metadata: AppMetadata(
                schemaVersion: 1,
                createdAt: timestamp,
                updatedAt: timestamp,
                preferredLanguage: "de"
            ),
            libraryValues: LibraryValues(valuesByKey: ["manufacturer": ["Test"]]),
            boards: [
                Board(
                    id: "board_1",
                    name: "Testboard",
                    manufacturer: "Test",
                    photoIDs: ["photo_1"],
                    mainPhotoID: "photo_1",
                    createdAt: timestamp,
                    updatedAt: timestamp
                )
            ],
            keycapSets: [],
            artisanSets: [],
            switchSets: [],
            switchInstallations: [],
            photos: [
                PhotoRecord(
                    id: "photo_1",
                    owner: PhotoOwner(type: .board, id: "board_1"),
                    originalName: "Test.png",
                    mimeType: .png,
                    pixelWidth: 1,
                    pixelHeight: 1,
                    addedAt: timestamp,
                    relativeFileName: "Photos/photo_1.png"
                )
            ]
        )
    }
}

private struct RawSQLiteError: Error {
    var message: String
}
