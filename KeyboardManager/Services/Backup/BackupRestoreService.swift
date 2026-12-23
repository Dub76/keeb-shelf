import Foundation
import ZIPFoundation

enum BackupRestoreServiceError: LocalizedError, Sendable {
    case dryRunBlocked
    case sourceChanged
    case invalidPhotoPlan
    case photoExtraction(String)
    case verification(String)
    case unsafeCurrentDirectory
    case simulatedFailure

    var errorDescription: String? {
        switch self {
        case .dryRunBlocked:
            L10n.text("Die Wiederherstellung ist durch Fehler in der Prüfung blockiert.")
        case .sourceChanged:
            L10n.text("Das Backup hat sich seit der Prüfung verändert. Bitte erneut prüfen.")
        case .invalidPhotoPlan:
            L10n.text("Der interne Foto-Stagingplan ist ungültig.")
        case let .photoExtraction(message):
            L10n.text("Fotos konnten nicht sicher bereitgestellt werden: %@", arguments: message)
        case let .verification(message):
            L10n.text(
                "Der wiederhergestellte Bestand hat die Abschlussprüfung nicht bestanden: %@",
                arguments: message
            )
        case .unsafeCurrentDirectory:
            L10n.text("Der vorhandene Datenordner ist kein reguläres Verzeichnis.")
        case .simulatedFailure:
            L10n.text("Simulierter Aktivierungsfehler.")
        }
    }
}

/// Replaces the collection with a checked ZIP backup. The backup is copied
/// into a private staging folder and checked again there, the new collection
/// is built and verified next to the current one, and only then swapped in.
/// The replaced collection is kept in `Backups/<id>-previous`.
struct BackupRestoreService: Sendable {
    let layout: InventoryStorageLayout
    let failurePoint: BackupRestoreFailurePoint?

    init(
        layout: InventoryStorageLayout = .default,
        failurePoint: BackupRestoreFailurePoint? = nil
    ) {
        self.layout = layout
        self.failurePoint = failurePoint
    }

    func restore(
        backupURL: URL,
        expected inspection: BackupInspection
    ) async throws -> BackupRestoreResult {
        guard inspection.report.canImport else {
            throw BackupRestoreServiceError.dryRunBlocked
        }

        let restoreID = UUID().uuidString.lowercased()
        let startedAt = Date.now
        let stageDirectoryURL = layout.stagingRootURL
            .appendingPathComponent(restoreID, isDirectory: true)
        let stagedSourceURL = stageDirectoryURL.appendingPathComponent("Source.zip")
        let stagedCurrentURL = stageDirectoryURL.appendingPathComponent("Current", isDirectory: true)

        do {
            try await prepareStagedSource(
                sourceURL: backupURL,
                stageDirectoryURL: stageDirectoryURL,
                stagedSourceURL: stagedSourceURL
            )

            let staged = try await BackupArchiveReader().inspect(at: stagedSourceURL)
            guard staged.report.sourceSHA256 == inspection.report.sourceSHA256,
                  staged.snapshot == inspection.snapshot,
                  staged.photoPlans == inspection.photoPlans else {
                throw BackupRestoreServiceError.sourceChanged
            }

            let copiedPhotoByteCount = try await extractPhotos(
                from: stagedSourceURL,
                plans: staged.photoPlans,
                snapshot: staged.snapshot,
                stagedCurrentURL: stagedCurrentURL
            )

            let stagedDatabaseURL = stagedCurrentURL.appendingPathComponent("inventory.sqlite")
            let stagedRepository = SQLiteInventoryRepository(databaseURL: stagedDatabaseURL)
            try await stagedRepository.saveSnapshot(staged.snapshot)
            let reloadedSnapshot = try await stagedRepository.loadSnapshot()
            guard reloadedSnapshot == staged.snapshot else {
                throw BackupRestoreServiceError.verification(
                    L10n.text("SQLite-Rückleseprobe weicht ab.")
                )
            }
            try await stagedRepository.verifyIntegrity()
            try await verifyStagedPhotos(
                plans: staged.photoPlans,
                stagedCurrentURL: stagedCurrentURL
            )

            let replacedExistingData = try currentDirectoryExistsSafely()
            let backupDirectoryName = replacedExistingData ? "\(restoreID)-previous" : nil
            let report = BackupRestoreReport(
                restoreID: restoreID,
                sourceFileName: inspection.report.sourceFileName,
                sourceSHA256: inspection.report.sourceSHA256,
                sourceVersion: staged.report.sourceVersion,
                sourceSchemaVersion: staged.report.schemaVersion,
                startedAt: startedAt,
                completedAt: .now,
                counts: staged.snapshot.counts,
                switchInstallationCount: staged.snapshot.switchInstallations.count,
                copiedPhotoByteCount: copiedPhotoByteCount,
                warnings: staged.report.issues.filter { $0.severity == .warning },
                replacedExistingData: replacedExistingData,
                backupDirectoryName: backupDirectoryName,
                databaseIntegrityCheck: "ok"
            )

            try await writeReport(
                report,
                to: stagedCurrentURL.appendingPathComponent(Self.reportFileName)
            )
            let previousCollectionURL = try await activate(
                stagedCurrentURL: stagedCurrentURL,
                stageDirectoryURL: stageDirectoryURL,
                backupDirectoryName: backupDirectoryName,
                restoreID: restoreID
            )

            return BackupRestoreResult(
                snapshot: staged.snapshot,
                report: report,
                reportURL: layout.currentDirectoryURL.appendingPathComponent(Self.reportFileName),
                backupURL: previousCollectionURL
            )
        } catch {
            try? await removeOwnedStagingDirectory(stageDirectoryURL)
            throw error
        }
    }

    /// Name kept from earlier versions, so existing data folders stay consistent.
    static let reportFileName = "MigrationReport.json"

    private func prepareStagedSource(
        sourceURL: URL,
        stageDirectoryURL: URL,
        stagedSourceURL: URL
    ) async throws {
        let stagingRootURL = layout.stagingRootURL
        try await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: stagingRootURL, withIntermediateDirectories: true)
            guard !fileManager.fileExists(atPath: stageDirectoryURL.path) else {
                throw CocoaError(.fileWriteFileExists)
            }
            try fileManager.createDirectory(at: stageDirectoryURL, withIntermediateDirectories: false)
            try fileManager.copyItem(at: sourceURL, to: stagedSourceURL)
        }.value
    }

    private func extractPhotos(
        from archiveURL: URL,
        plans: [BackupPhotoPlan],
        snapshot: InventorySnapshot,
        stagedCurrentURL: URL
    ) async throws -> Int64 {
        try await Task.detached(priority: .userInitiated) {
            guard plans.count == snapshot.photos.count else {
                throw BackupRestoreServiceError.invalidPhotoPlan
            }
            let recordsByID = Dictionary(uniqueKeysWithValues: snapshot.photos.map { ($0.id, $0) })
            let archive = try Archive(url: archiveURL, accessMode: .read)
            let fileManager = FileManager.default
            let photosURL = stagedCurrentURL.appendingPathComponent("Photos", isDirectory: true)
            try fileManager.createDirectory(at: photosURL, withIntermediateDirectories: true)
            var copiedBytes: Int64 = 0

            for plan in plans {
                guard let record = recordsByID[plan.photoID],
                      record.managedFileName == plan.destinationRelativeFileName,
                      Self.isSafePhotoDestination(plan.destinationRelativeFileName, photoID: plan.photoID),
                      let entry = archive[plan.sourceEntryPath],
                      entry.type == .file,
                      Int64(entry.uncompressedSize) == plan.uncompressedByteCount,
                      entry.checksum == plan.checksum else {
                    throw BackupRestoreServiceError.invalidPhotoPlan
                }

                let destinationURL = photosURL
                    .appendingPathComponent(plan.destinationRelativeFileName)
                    .standardizedFileURL
                guard destinationURL.path.hasPrefix(photosURL.standardizedFileURL.path + "/") else {
                    throw BackupRestoreServiceError.invalidPhotoPlan
                }

                do {
                    let checksum = try archive.extract(entry, to: destinationURL, skipCRC32: false)
                    guard checksum == plan.checksum else {
                        throw BackupRestoreServiceError.photoExtraction(
                            L10n.text("CRC-Prüfung fehlgeschlagen: %@", arguments: plan.sourceEntryPath)
                        )
                    }
                } catch let error as BackupRestoreServiceError {
                    throw error
                } catch {
                    throw BackupRestoreServiceError.photoExtraction(error.localizedDescription)
                }
                copiedBytes += plan.uncompressedByteCount
            }
            return copiedBytes
        }.value
    }

    private func verifyStagedPhotos(
        plans: [BackupPhotoPlan],
        stagedCurrentURL: URL
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            for plan in plans {
                let url = stagedCurrentURL
                    .appendingPathComponent("Photos", isDirectory: true)
                    .appendingPathComponent(plan.destinationRelativeFileName)
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values.isRegularFile == true,
                      Int64(values.fileSize ?? -1) == plan.uncompressedByteCount else {
                    throw BackupRestoreServiceError.verification(
                        L10n.text("Fotodatei fehlt oder besitzt eine falsche Größe.")
                    )
                }
            }
        }.value
    }

    private func currentDirectoryExistsSafely() throws -> Bool {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: layout.currentDirectoryURL.path) else {
            return false
        }
        let values = try layout.currentDirectoryURL.resourceValues(
            forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        )
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw BackupRestoreServiceError.unsafeCurrentDirectory
        }
        return true
    }

    private func writeReport(
        _ report: BackupRestoreReport,
        to url: URL
    ) async throws {
        try await Task.detached(priority: .utility) {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(report)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: [.atomic])
        }.value
    }

    private func activate(
        stagedCurrentURL: URL,
        stageDirectoryURL: URL,
        backupDirectoryName: String?,
        restoreID: String
    ) async throws -> URL? {
        let layout = layout
        let failurePoint = failurePoint
        return try await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: layout.rootURL, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: layout.backupsRootURL, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: layout.reportsRootURL, withIntermediateDirectories: true)

            let backupURL = backupDirectoryName.map {
                layout.backupsRootURL.appendingPathComponent($0, isDirectory: true)
            }
            var movedPreviousData = false
            var activatedNewData = false

            do {
                if let backupURL {
                    guard !fileManager.fileExists(atPath: backupURL.path) else {
                        throw CocoaError(.fileWriteFileExists)
                    }
                    try fileManager.moveItem(at: layout.currentDirectoryURL, to: backupURL)
                    movedPreviousData = true
                }

                if failurePoint == .afterBackupMove {
                    throw BackupRestoreServiceError.simulatedFailure
                }

                try fileManager.moveItem(at: stagedCurrentURL, to: layout.currentDirectoryURL)
                activatedNewData = true

                let reportSourceURL = layout.currentDirectoryURL
                    .appendingPathComponent(Self.reportFileName)
                let archivedReportURL = layout.reportsRootURL
                    .appendingPathComponent("\(restoreID).json")
                try fileManager.copyItem(at: reportSourceURL, to: archivedReportURL)

                try fileManager.removeItem(at: stageDirectoryURL)
                return backupURL
            } catch {
                if activatedNewData,
                   fileManager.fileExists(atPath: layout.currentDirectoryURL.path) {
                    try? fileManager.removeItem(at: layout.currentDirectoryURL)
                }
                if movedPreviousData, let backupURL,
                   fileManager.fileExists(atPath: backupURL.path) {
                    try? fileManager.moveItem(at: backupURL, to: layout.currentDirectoryURL)
                }
                throw error
            }
        }.value
    }

    private func removeOwnedStagingDirectory(_ url: URL) async throws {
        let stagingRootURL = layout.stagingRootURL.standardizedFileURL
        let candidate = url.standardizedFileURL
        guard candidate.deletingLastPathComponent() == stagingRootURL else {
            throw BackupRestoreServiceError.invalidPhotoPlan
        }
        try await Task.detached(priority: .utility) {
            if FileManager.default.fileExists(atPath: candidate.path) {
                try FileManager.default.removeItem(at: candidate)
            }
        }.value
    }

    private static func isSafePhotoDestination(_ path: String, photoID: String) -> Bool {
        let filename = path
        guard URL(fileURLWithPath: filename).lastPathComponent == filename,
              filename.hasPrefix("\(photoID).") else { return false }
        let suffix = filename.dropFirst(photoID.count + 1).lowercased()
        return ["jpg", "png", "webp", "gif", "heic"].contains(suffix)
    }
}
