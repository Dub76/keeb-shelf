import Foundation

enum BackupIssueSeverity: String, Codable, Hashable, Sendable {
    case warning
    case error
}

struct BackupIssue: Identifiable, Codable, Hashable, Sendable {
    var code: String
    var severity: BackupIssueSeverity
    var message: String
    var affectedItems: Int

    var id: String { "\(severity.rawValue):\(code)" }

    var localizedMessage: String {
        switch code {
        case "legacy-zip-schema":
            L10n.text("Ein älteres Backup-Schema wird auf das aktuelle Datenmodell umgestellt.")
        case "unreadable-values":
            L10n.text("Unlesbare Werte werden weggelassen.")
        case "empty-board-name":
            L10n.text("%@ ohne Namen können nicht importiert werden.", arguments: "Boards")
        case "empty-keycap-name":
            L10n.text("%@ ohne Namen können nicht importiert werden.", arguments: "Keycap-Sets")
        case "empty-artisan-name":
            L10n.text("%@ ohne Namen können nicht importiert werden.", arguments: "Artisans")
        case "empty-switch-name":
            L10n.text("%@ ohne Namen können nicht importiert werden.", arguments: "Switches")
        case "photo-dimension-mismatch":
            L10n.text("Dekodierte Bildabmessungen weichen von den Backup-Metadaten ab.")
        case "photo-mime-mismatch":
            L10n.text("Der dekodierte Bildtyp weicht vom Backup ab und wird anhand der Bilddaten korrigiert.")
        case "preserved-v1-import-warnings":
            L10n.text("Importhinweise aus dem Backup werden zur späteren Prüfung erhalten.")
        case "missing-photo-reference":
            L10n.text("Inventareinträge referenzieren nicht vorhandene Fotos.")
        case "invalid-main-photo":
            L10n.text("Hauptfotos gehören nicht zur Fotoliste ihres Eintrags.")
        case "missing-keycap-link":
            L10n.text("Boards referenzieren nicht vorhandene Keycap-Sets.")
        case "missing-switch-link":
            L10n.text("Boards referenzieren nicht vorhandene Switch-Sets.")
        case "missing-mounted-board":
            L10n.text("Komponenten referenzieren nicht vorhandene Boards.")
        case "invalid-photo-owner":
            L10n.text("Fotos besitzen keinen gültigen Inventar-Eigentümer.")
        case "one-sided-switch-installation":
            L10n.text("Switch-Installationen werden als kanonische Beziehung übernommen, obwohl die Board-Rückseite fehlt.")
        case "duplicate-switch-installation":
            L10n.text("Doppelte Switch-/Board-Installationen wurden zusammengeführt.")
        case "switch-quantity-conflict":
            L10n.text("Explizite Switch-Installationen gewinnen bei widersprüchlichen Board-Mengen.")
        case "unsafe-external-url":
            L10n.text("Nicht-HTTPS- oder ungültige externe URLs werden nicht übernommen.")
        default:
            L10n.text(message)
        }
    }
}

/// What a check of a ZIP backup found, before anything is replaced.
struct BackupInspectionReport: Codable, Hashable, Sendable {
    var sourceFileName: String
    var sourceByteCount: Int64
    var sourceSHA256: String
    var sourceVersion: String
    var schemaVersion: Int
    var counts: InventoryCounts
    var validatedPhotoByteCount: Int64
    var inspectedAt: Date
    var issues: [BackupIssue]

    var warningCount: Int {
        issues.filter { $0.severity == .warning }.reduce(0) { $0 + $1.affectedItems }
    }

    var errorCount: Int {
        issues.filter { $0.severity == .error }.reduce(0) { $0 + $1.affectedItems }
    }

    var canImport: Bool { errorCount == 0 }
}

struct BackupPhotoPlan: Codable, Hashable, Sendable {
    var photoID: String
    var sourceEntryPath: String
    var destinationRelativeFileName: String
    var uncompressedByteCount: Int64
    var checksum: UInt32
}

struct BackupInspection: Sendable {
    var report: BackupInspectionReport
    var snapshot: InventorySnapshot
    var photoPlans: [BackupPhotoPlan]
}

/// Written next to the restored collection and archived in `MigrationReports/`.
struct BackupRestoreReport: Codable, Hashable, Sendable {
    var restoreID: String
    var sourceFileName: String
    var sourceSHA256: String
    var sourceVersion: String
    var sourceSchemaVersion: Int
    var startedAt: Date
    var completedAt: Date
    var counts: InventoryCounts
    var switchInstallationCount: Int
    var copiedPhotoByteCount: Int64
    var warnings: [BackupIssue]
    var replacedExistingData: Bool
    var backupDirectoryName: String?
    var databaseIntegrityCheck: String
}

struct BackupRestoreResult: Sendable {
    var snapshot: InventorySnapshot
    var report: BackupRestoreReport
    var reportURL: URL
    /// Where the replaced collection was kept, if there was one.
    var backupURL: URL?
}

/// Restoring a ZIP backup the user picked: check it first, then replace.
enum BackupFileRestoreState: Equatable, Sendable {
    case idle
    case inspecting(fileName: String)
    case ready(BackupInspectionReport)
    case restoring(fileName: String)
    case succeeded(BackupRestoreReport, previousCollectionURL: URL?)
    case failed(String)
}

enum BackupRestoreFailurePoint: Sendable {
    case afterBackupMove
}
