import Foundation
import XCTest
import ZIPFoundation
@testable import KeyboardManager

final class BackupRestoreServiceTests: XCTestCase {
    func testCommitBuildsVerifiedCurrentStateWithoutChangingSource() async throws {
        let fixture = try makeBackupFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let layout = InventoryStorageLayout(
            rootURL: fixture.directory.appendingPathComponent("Data", isDirectory: true)
        )
        let before = try Data(contentsOf: fixture.archiveURL)
        let dryRun = try await BackupArchiveReader().inspect(at: fixture.archiveURL)

        let result = try await BackupRestoreService(layout: layout).restore(
            backupURL: fixture.archiveURL,
            expected: dryRun
        )
        let committedSnapshot = try await SQLiteInventoryRepository(
            databaseURL: layout.currentDatabaseURL
        ).loadSnapshot()

        XCTAssertEqual(try Data(contentsOf: fixture.archiveURL), before)
        XCTAssertEqual(committedSnapshot, dryRun.snapshot)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: layout.currentPhotosDirectoryURL
                .appendingPathComponent("photo_1.png").path
        ))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.reportURL.path))
        XCTAssertNil(result.backupURL)
        XCTAssertEqual(result.report.databaseIntegrityCheck, "ok")
        XCTAssertEqual(result.report.copiedPhotoByteCount, Int64(fixture.imageData.count))
        XCTAssertTrue(try directoryContents(at: layout.stagingRootURL).isEmpty)
    }

    func testReplacingCurrentStateCreatesReadableBackup() async throws {
        let fixture = try makeBackupFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let layout = InventoryStorageLayout(
            rootURL: fixture.directory.appendingPathComponent("Data", isDirectory: true)
        )
        let previousSnapshot = oldSnapshot()
        try await SQLiteInventoryRepository(
            databaseURL: layout.currentDatabaseURL
        ).saveSnapshot(previousSnapshot)
        let dryRun = try await BackupArchiveReader().inspect(at: fixture.archiveURL)

        let result = try await BackupRestoreService(layout: layout).restore(
            backupURL: fixture.archiveURL,
            expected: dryRun
        )

        let backupURL = try XCTUnwrap(result.backupURL)
        let backupSnapshot = try await SQLiteInventoryRepository(
            databaseURL: backupURL.appendingPathComponent("inventory.sqlite")
        ).loadSnapshot()
        let currentSnapshot = try await SQLiteInventoryRepository(
            databaseURL: layout.currentDatabaseURL
        ).loadSnapshot()
        XCTAssertEqual(backupSnapshot, previousSnapshot)
        XCTAssertEqual(currentSnapshot, dryRun.snapshot)
        XCTAssertTrue(result.report.replacedExistingData)
    }

    func testActivationFailureRestoresPreviousCurrentState() async throws {
        let fixture = try makeBackupFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let layout = InventoryStorageLayout(
            rootURL: fixture.directory.appendingPathComponent("Data", isDirectory: true)
        )
        let previousSnapshot = oldSnapshot()
        try await SQLiteInventoryRepository(
            databaseURL: layout.currentDatabaseURL
        ).saveSnapshot(previousSnapshot)
        let markerURL = layout.currentDirectoryURL.appendingPathComponent("previous-marker")
        try Data("old".utf8).write(to: markerURL)
        let dryRun = try await BackupArchiveReader().inspect(at: fixture.archiveURL)
        let service = BackupRestoreService(
            layout: layout,
            failurePoint: .afterBackupMove
        )

        do {
            _ = try await service.restore(
                backupURL: fixture.archiveURL,
                expected: dryRun
            )
            XCTFail("Der simulierte Aktivierungsfehler muss den Commit abbrechen.")
        } catch let error as BackupRestoreServiceError {
            guard case .simulatedFailure = error else {
                return XCTFail("Unerwarteter Fehler: \(error)")
            }
        }
        let restoredSnapshot = try await SQLiteInventoryRepository(
            databaseURL: layout.currentDatabaseURL
        ).loadSnapshot()

        XCTAssertEqual(restoredSnapshot, previousSnapshot)
        XCTAssertTrue(FileManager.default.fileExists(atPath: markerURL.path))
        XCTAssertTrue(try directoryContents(at: layout.stagingRootURL).isEmpty)
    }

    func testBlockedDryRunIsRejectedBeforeTouchingTheDataFolder() async throws {
        let fixture = try makeBackupFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let layout = InventoryStorageLayout(
            rootURL: fixture.directory.appendingPathComponent("Data", isDirectory: true)
        )
        var dryRun = try await BackupArchiveReader().inspect(at: fixture.archiveURL)
        dryRun.report.issues.append(BackupIssue(
            code: "test-error",
            severity: .error,
            message: "Testfehler",
            affectedItems: 1
        ))

        do {
            _ = try await BackupRestoreService(layout: layout).restore(
                backupURL: fixture.archiveURL,
                expected: dryRun
            )
            XCTFail("Eine Prüfung mit Fehlern darf nicht wiederhergestellt werden.")
        } catch let error as BackupRestoreServiceError {
            guard case .dryRunBlocked = error else {
                return XCTFail("Unerwarteter Fehler: \(error)")
            }
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: layout.rootURL.path))
    }

    func testBackupChangedAfterDryRunKeepsCurrentStateAndCleansStaging() async throws {
        let fixture = try makeBackupFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let layout = InventoryStorageLayout(
            rootURL: fixture.directory.appendingPathComponent("Data", isDirectory: true)
        )
        let previousSnapshot = oldSnapshot()
        try await SQLiteInventoryRepository(
            databaseURL: layout.currentDatabaseURL
        ).saveSnapshot(previousSnapshot)
        let dryRun = try await BackupArchiveReader().inspect(at: fixture.archiveURL)
        try FileManager.default.removeItem(at: fixture.archiveURL)
        try writeArchive(to: fixture.archiveURL, boardName: "Nachträglich geändert", imageData: fixture.imageData)

        do {
            _ = try await BackupRestoreService(layout: layout).restore(
                backupURL: fixture.archiveURL,
                expected: dryRun
            )
            XCTFail("Ein nach der Prüfung geändertes Backup darf nicht übernommen werden.")
        } catch let error as BackupRestoreServiceError {
            guard case .sourceChanged = error else {
                return XCTFail("Unerwarteter Fehler: \(error)")
            }
        }
        let currentSnapshot = try await SQLiteInventoryRepository(
            databaseURL: layout.currentDatabaseURL
        ).loadSnapshot()

        XCTAssertEqual(currentSnapshot, previousSnapshot)
        XCTAssertTrue(try directoryContents(at: layout.stagingRootURL).isEmpty)
        XCTAssertTrue(try directoryContents(at: layout.backupsRootURL).isEmpty)
    }

    func testCurrentPathThatIsNotADirectoryIsNeverReplaced() async throws {
        let fixture = try makeBackupFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let layout = InventoryStorageLayout(
            rootURL: fixture.directory.appendingPathComponent("Data", isDirectory: true)
        )
        try FileManager.default.createDirectory(at: layout.rootURL, withIntermediateDirectories: true)
        let unexpectedContent = Data("keine Sammlung".utf8)
        XCTAssertTrue(FileManager.default.createFile(
            atPath: layout.currentDirectoryURL.path,
            contents: unexpectedContent
        ))
        let dryRun = try await BackupArchiveReader().inspect(at: fixture.archiveURL)

        do {
            _ = try await BackupRestoreService(layout: layout).restore(
                backupURL: fixture.archiveURL,
                expected: dryRun
            )
            XCTFail("Eine Datei an Stelle von Current darf nicht ersetzt werden.")
        } catch let error as BackupRestoreServiceError {
            guard case .unsafeCurrentDirectory = error else {
                return XCTFail("Unerwarteter Fehler: \(error)")
            }
        }

        XCTAssertEqual(
            FileManager.default.contents(atPath: layout.currentDirectoryURL.path),
            unexpectedContent
        )
        XCTAssertTrue(try directoryContents(at: layout.stagingRootURL).isEmpty)
        XCTAssertTrue(try directoryContents(at: layout.backupsRootURL).isEmpty)
    }

    func testReportIsWrittenNextToCollectionAndArchived() async throws {
        let fixture = try makeBackupFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let layout = InventoryStorageLayout(
            rootURL: fixture.directory.appendingPathComponent("Data", isDirectory: true)
        )
        let dryRun = try await BackupArchiveReader().inspect(at: fixture.archiveURL)

        let result = try await BackupRestoreService(layout: layout).restore(
            backupURL: fixture.archiveURL,
            expected: dryRun
        )

        XCTAssertEqual(
            result.reportURL,
            layout.currentDirectoryURL.appendingPathComponent(BackupRestoreService.reportFileName)
        )
        let archivedURL = layout.reportsRootURL
            .appendingPathComponent("\(result.report.restoreID).json")
        let reportData = try Data(contentsOf: result.reportURL)
        XCTAssertEqual(try Data(contentsOf: archivedURL), reportData)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(BackupRestoreReport.self, from: reportData)
        XCTAssertEqual(decoded.restoreID, result.report.restoreID)
        XCTAssertEqual(decoded.sourceSHA256, dryRun.report.sourceSHA256)
        XCTAssertEqual(decoded.sourceSchemaVersion, 6)
        XCTAssertEqual(decoded.counts, dryRun.snapshot.counts)
        XCTAssertEqual(decoded.copiedPhotoByteCount, Int64(fixture.imageData.count))
        XCTAssertFalse(decoded.replacedExistingData)
        XCTAssertNil(decoded.backupDirectoryName)
    }

    func testSecondRestoreKeepsFirstRestoreAsPreviousCollection() async throws {
        let fixture = try makeBackupFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let layout = InventoryStorageLayout(
            rootURL: fixture.directory.appendingPathComponent("Data", isDirectory: true)
        )
        let dryRun = try await BackupArchiveReader().inspect(at: fixture.archiveURL)
        let service = BackupRestoreService(layout: layout)

        let first = try await service.restore(backupURL: fixture.archiveURL, expected: dryRun)
        let second = try await service.restore(backupURL: fixture.archiveURL, expected: dryRun)

        XCTAssertNotEqual(first.report.restoreID, second.report.restoreID)
        let backupURL = try XCTUnwrap(second.backupURL)
        XCTAssertEqual(backupURL.lastPathComponent, "\(second.report.restoreID)-previous")
        XCTAssertEqual(second.report.backupDirectoryName, backupURL.lastPathComponent)
        XCTAssertTrue(second.report.replacedExistingData)
        let previousSnapshot = try await SQLiteInventoryRepository(
            databaseURL: backupURL.appendingPathComponent("inventory.sqlite")
        ).loadSnapshot()
        XCTAssertEqual(previousSnapshot, dryRun.snapshot)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: backupURL.appendingPathComponent("Photos/photo_1.png").path
        ))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: layout.currentPhotosDirectoryURL.appendingPathComponent("photo_1.png").path
        ))
        XCTAssertEqual(
            try directoryContents(at: layout.reportsRootURL).sorted(),
            ["\(first.report.restoreID).json", "\(second.report.restoreID).json"].sorted()
        )
        XCTAssertTrue(try directoryContents(at: layout.stagingRootURL).isEmpty)
    }

    private func oldSnapshot() -> InventorySnapshot {
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        return InventorySnapshot(
            metadata: AppMetadata(
                schemaVersion: 1,
                createdAt: timestamp,
                updatedAt: timestamp,
                preferredLanguage: "de"
            ),
            libraryValues: .empty,
            boards: [
                Board(
                    id: "old_board",
                    name: "Vorheriger Bestand",
                    createdAt: timestamp,
                    updatedAt: timestamp
                )
            ],
            keycapSets: [],
            artisanSets: [],
            switchSets: [],
            switchInstallations: [],
            photos: []
        )
    }

    private func makeBackupFixture() throws -> (
        directory: URL,
        archiveURL: URL,
        imageData: Data
    ) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyboardManagerCommitTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let archiveURL = directory.appendingPathComponent("fixture.zip")
        let imageData = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        try writeArchive(to: archiveURL, boardName: "Testboard", imageData: imageData)
        return (directory, archiveURL, imageData)
    }

    private func writeArchive(to archiveURL: URL, boardName: String, imageData: Data) throws {
        let archive = try Archive(url: archiveURL, accessMode: .create)
        let manifest: [String: Any] = [
            "schemaVersion": 6,
            "format": "keyboard-manager-zip",
            "meta": [
                "version": "1.3.2-test",
                "createdAt": 1_700_000_000_000,
                "updatedAt": 1_700_000_001_000,
                "language": "de"
            ],
            "lists": [String: [String]](),
            "boards": [[
                "id": "board_1",
                "name": boardName,
                "photoIds": ["photo_1"],
                "mainPhotoId": "photo_1"
            ]],
            "keycapSets": [],
            "artisanSets": [],
            "switchSets": [],
            "photos": [[
                "id": "photo_1",
                "ownerType": "board",
                "ownerId": "board_1",
                "name": "pixel.png",
                "type": "image/png",
                "width": 1,
                "height": 1,
                "addedAt": 1_700_000_000_000,
                "file": "photos/photo_1.png"
            ]]
        ]
        try add(
            JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys]),
            at: "manifest.json",
            to: archive
        )
        try add(imageData, at: "photos/photo_1.png", to: archive)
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

    private func directoryContents(at url: URL) throws -> [String] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: url.path)
    }
}
