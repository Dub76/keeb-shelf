import Foundation

struct InventoryStorageLayout: Hashable, Sendable {
    static let applicationDirectoryName = "de.r3d42.KeyboardManagerV2"

    var rootURL: URL

    init(rootURL: URL) {
        self.rootURL = rootURL.standardizedFileURL
    }

    /// Path of a data folder the user chose instead of Application Support,
    /// e.g. in iCloud Drive to share the collection between two Macs.
    static let dataFolderPathKey = "dataFolderPath"

    static var `default`: InventoryStorageLayout {
        if let path = UserDefaults.standard.string(forKey: dataFolderPathKey), !path.isEmpty {
            return InventoryStorageLayout(rootURL: URL(fileURLWithPath: path, isDirectory: true))
        }
        return localDefault
    }

    /// The user chose this folder, so it must already exist and hold a collection.
    static var usesChosenFolder: Bool {
        `default`.rootURL.path != localDefault.rootURL.path
    }

    static var localDefault: InventoryStorageLayout {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return InventoryStorageLayout(
            rootURL: applicationSupport.appendingPathComponent(applicationDirectoryName, isDirectory: true)
        )
    }

    var currentDirectoryURL: URL {
        rootURL.appendingPathComponent("Current", isDirectory: true)
    }

    var currentDatabaseURL: URL {
        currentDirectoryURL.appendingPathComponent("inventory.sqlite")
    }

    var currentPhotosDirectoryURL: URL {
        currentDirectoryURL.appendingPathComponent("Photos", isDirectory: true)
    }

    var currentThumbnailsDirectoryURL: URL {
        currentDirectoryURL.appendingPathComponent("Thumbnails", isDirectory: true)
    }

    var stagingRootURL: URL {
        rootURL.appendingPathComponent("Staging", isDirectory: true)
    }

    var backupsRootURL: URL {
        rootURL.appendingPathComponent("Backups", isDirectory: true)
    }

    /// Daily ZIP backups, kept apart from the `<restore-id>-previous`
    /// folders that a restore moves into `Backups/`.
    var automaticBackupsRootURL: URL {
        backupsRootURL.appendingPathComponent("Automatic", isDirectory: true)
    }

    /// Photos of the most recent deletion, kept until it can no longer be undone.
    var deletedPhotosRootURL: URL {
        rootURL.appendingPathComponent("DeletedPhotos", isDirectory: true)
    }

    /// Restore reports. The folder name is kept from earlier versions.
    var reportsRootURL: URL {
        rootURL.appendingPathComponent("MigrationReports", isDirectory: true)
    }
}

/// Ensures only one app process works on a data folder. Every process keeps
/// its own copy of the collection in memory, so a second one could overwrite
/// the first one's changes. The system releases the lock when the process
/// ends, even after a crash.
final class InstanceLock: @unchecked Sendable {
    private let directoryURL: URL
    private var descriptor: Int32 = -1

    init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    deinit {
        release()
    }

    /// Returns false only if another process holds the lock. If the lock file
    /// cannot be created at all, the app must still be able to start.
    func acquire() -> Bool {
        guard descriptor < 0 else { return true }
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let path = directoryURL.appendingPathComponent(".instance.lock").path
        let candidate = open(path, O_CREAT | O_RDWR, 0o644)
        guard candidate >= 0 else { return true }
        guard flock(candidate, LOCK_EX | LOCK_NB) == 0 else {
            let lockedByOtherProcess = errno == EWOULDBLOCK
            close(candidate)
            return !lockedByOtherProcess
        }
        descriptor = candidate
        return true
    }

    func release() {
        guard descriptor >= 0 else { return }
        close(descriptor)
        descriptor = -1
    }
}

enum DataFolderSwitchError: LocalizedError, Equatable {
    case sameFolder
    case insideCurrentFolder
    case unfinishedFolder

    var errorDescription: String? {
        switch self {
        case .sameFolder:
            L10n.text("Dieser Ordner wird bereits verwendet.")
        case .insideCurrentFolder:
            L10n.text("Der neue Datenordner darf nicht im bisherigen Datenordner liegen.")
        case .unfinishedFolder:
            L10n.text("Der Ordner enthält einen Ordner „Current“ ohne Datenbank. Bitte einen anderen oder leeren Ordner wählen.")
        }
    }
}

/// Moves the app to another data folder. Takes effect after a restart,
/// because every service resolves `InventoryStorageLayout.default` once.
enum DataFolderSwitch {
    static func containsCollection(_ rootURL: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: InventoryStorageLayout(rootURL: rootURL).currentDatabaseURL.path
        )
    }

    /// Only the local folder's `Current` is parked when leaving it. A shared
    /// folder (iCloud Drive) keeps its collection for the other Mac.
    static func parksOldCollection(leaving current: InventoryStorageLayout) -> Bool {
        current.rootURL.resolvingSymlinksInPath().path
            == InventoryStorageLayout.localDefault.rootURL.resolvingSymlinksInPath().path
    }

    /// A collection already in `targetRoot` is used as is (the second Mac);
    /// otherwise the current one is copied there. Leaving the local folder,
    /// its `Current` folder is then parked in its `Backups` folder, so
    /// switching back later never picks up an outdated collection.
    static func perform(
        from current: InventoryStorageLayout,
        to targetRoot: URL,
        parkOldCollection: Bool? = nil,
        fileManager: FileManager = .default,
        now: Date = .now
    ) throws {
        let target = InventoryStorageLayout(rootURL: targetRoot.resolvingSymlinksInPath())
        let currentRoot = current.rootURL.resolvingSymlinksInPath()
        guard target.rootURL.path != currentRoot.path else {
            throw DataFolderSwitchError.sameFolder
        }
        guard !target.rootURL.path.hasPrefix(currentRoot.path + "/") else {
            throw DataFolderSwitchError.insideCurrentFolder
        }
        let hasCurrentData = fileManager.fileExists(atPath: current.currentDirectoryURL.path)
        if !containsCollection(target.rootURL) {
            guard !fileManager.fileExists(atPath: target.currentDirectoryURL.path) else {
                throw DataFolderSwitchError.unfinishedFolder
            }
            try fileManager.createDirectory(at: target.rootURL, withIntermediateDirectories: true)
            if hasCurrentData {
                do {
                    try fileManager.copyItem(at: current.currentDirectoryURL, to: target.currentDirectoryURL)
                } catch {
                    try? fileManager.removeItem(at: target.currentDirectoryURL)
                    throw error
                }
            }
            // A chosen folder without a database counts as missing at the next launch.
            if !containsCollection(target.rootURL) {
                try SQLiteInventoryRepository.createEmptyDatabase(at: target.currentDatabaseURL)
            }
        }
        if hasCurrentData, parkOldCollection ?? parksOldCollection(leaving: current) {
            try fileManager.createDirectory(at: current.backupsRootURL, withIntermediateDirectories: true)
            try fileManager.moveItem(
                at: current.currentDirectoryURL,
                to: current.backupsRootURL.appendingPathComponent(
                    "Current-before-folder-switch-\(Int(now.timeIntervalSince1970))",
                    isDirectory: true
                )
            )
        }
    }

    static func remember(_ rootURL: URL, defaults: UserDefaults = .standard) {
        if rootURL.standardizedFileURL.path == InventoryStorageLayout.localDefault.rootURL.path {
            defaults.removeObject(forKey: InventoryStorageLayout.dataFolderPathKey)
        } else {
            defaults.set(rootURL.standardizedFileURL.path, forKey: InventoryStorageLayout.dataFolderPathKey)
        }
    }
}

/// Notes in the data folder which Mac has it open. `InstanceLock` only works
/// on one Mac; this note travels with a shared folder (iCloud Drive) to the
/// other Mac. It only warns, because iCloud delivers it with a delay.
struct DataFolderOwnership {
    struct Holder: Codable, Equatable {
        var deviceID: String
        var name: String
        var since: Date
    }

    static let deviceIDKey = "dataFolderDeviceID"

    let fileURL: URL
    let me: Holder

    init(rootURL: URL, defaults: UserDefaults = .standard, name: String? = nil, now: Date = .now) {
        fileURL = rootURL.appendingPathComponent("in-use.json")
        let deviceID = defaults.string(forKey: Self.deviceIDKey) ?? {
            let id = UUID().uuidString
            defaults.set(id, forKey: Self.deviceIDKey)
            return id
        }()
        me = Holder(
            deviceID: deviceID,
            name: name ?? Host.current().localizedName ?? "Mac",
            since: now
        )
    }

    /// The other Mac that has the folder open, if any. A note left by this
    /// Mac (after a crash) does not count.
    func otherHolder() -> Holder? {
        guard let data = try? Data(contentsOf: fileURL),
              let holder = try? JSONDecoder().decode(Holder.self, from: data),
              holder.deviceID != me.deviceID else { return nil }
        return holder
    }

    func claim() {
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? JSONEncoder().encode(me).write(to: fileURL, options: .atomic)
    }

    func release() {
        guard let data = try? Data(contentsOf: fileURL),
              let holder = try? JSONDecoder().decode(Holder.self, from: data),
              holder.deviceID == me.deviceID else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }
}
