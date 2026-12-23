import AppKit
import SwiftUI

@main
struct KeyboardManagerApp: App {
    @NSApplicationDelegateAdaptor private var quitGuard: QuitGuard
    @State private var store: InventoryStore
    @State private var updateController = AppUpdateController()
    @AppStorage(AppLanguage.preferenceKey) private var preferredLanguage = AppLanguage.german.rawValue
    @AppStorage("followSystemAppearance") private var followSystemAppearance = true
    private let shouldAdoptStoredLanguage: Bool
    /// View settings (`@AppStorage`). UI tests get a fresh, separate area so
    /// they neither depend on nor change the user's own settings.
    private let viewDefaults: UserDefaults

    init() {
        shouldAdoptStoredLanguage = UserDefaults.standard.object(
            forKey: AppLanguage.preferenceKey
        ) == nil
        let environment = ProcessInfo.processInfo.environment
        // A unit-test host must not compete with the user's running app.
        // Locking would create a missing chosen folder, an empty one next to the moved original.
        let isChosenFolderMissing = InventoryStorageLayout.usesChosenFolder
            && !FileManager.default.fileExists(atPath: InventoryStorageLayout.default.rootURL.path)
        if environment["XCTestConfigurationFilePath"] == nil, !isChosenFolderMissing {
            let lockDirectory = environment["KEYBOARD_MANAGER_UI_TEST_ROOT"]
                .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
                ?? InventoryStorageLayout.default.rootURL
            let lock = InstanceLock(directoryURL: lockDirectory)
            guard lock.acquire() else {
                RunningInstance.handOver()
            }
            RunningInstance.lock = lock
            if environment["KEYBOARD_MANAGER_UI_TEST_ROOT"]?.isEmpty ?? true {
                RunningInstance.claimDataFolder()
            }
        }
        if let testRoot = environment["KEYBOARD_MANAGER_UI_TEST_ROOT"], !testRoot.isEmpty {
            let suiteName = "de.r3d42.KeyboardManagerV2.uitests"
            let testDefaults = UserDefaults(suiteName: suiteName) ?? .standard
            testDefaults.removePersistentDomain(forName: suiteName)
            viewDefaults = testDefaults
            let rootURL = URL(fileURLWithPath: testRoot, isDirectory: true)
            let databaseURL = rootURL
                .appendingPathComponent("inventory.sqlite")
            let layout = InventoryStorageLayout(
                rootURL: rootURL.appendingPathComponent("Migration", isDirectory: true)
            )
            _store = State(
                initialValue: InventoryStore(
                    repository: SQLiteInventoryRepository(databaseURL: databaseURL),
                    backupRestoreService: BackupRestoreService(layout: layout),
                    photoService: PhotoImportService(layout: layout),
                    automaticBackupService: AutomaticBackupService(
                        directoryURL: rootURL.appendingPathComponent(
                            "AutomaticBackups",
                            isDirectory: true
                        )
                    ),
                    automaticBackupsEnabled: {
                        testDefaults.object(
                            forKey: InventoryStore.automaticBackupsPreferenceKey
                        ) as? Bool ?? true
                    },
                    backupDefaults: testDefaults
                )
            )
        } else {
            viewDefaults = .standard
            _store = State(
                initialValue: InventoryStore(
                    automaticBackupService: AutomaticBackupService()
                )
            )
        }
    }

    var body: some Scene {
        WindowGroup("Keeb Shelf") {
            ContentView(
                store: store,
                updateController: updateController,
                preferredLanguage: $preferredLanguage,
                shouldAdoptStoredLanguage: shouldAdoptStoredLanguage,
                shouldCheckForUpdates: ProcessInfo.processInfo.environment[
                    "KEYBOARD_MANAGER_UI_TEST_ROOT"
                ] == nil
            )
                .onAppear { quitGuard.store = store }
                .frame(minWidth: 980, minHeight: 640)
                .preferredColorScheme(followSystemAppearance ? nil : .light)
                .defaultAppStorage(viewDefaults)
                .environment(
                    \.locale,
                    AppLanguage.normalized(preferredLanguage).locale
                )
        }
        .defaultSize(width: 1600, height: 900)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("Über Keeb Shelf") {
                    AboutPanel.show()
                }
            }

            // Replaces File > New Window, which also claimed ⌘N; the app runs as a single window.
            CommandGroup(replacing: .newItem) {
                Button("Neues Board") {
                    store.prepareNewItem(.board)
                }
                .keyboardShortcut("n", modifiers: .command)
            }

            CommandMenu("Sammlung") {
                Menu("Neuer Eintrag") {
                    ForEach(InventoryItemKind.allCases) { kind in
                        Button(kind.singularName) {
                            store.prepareNewItem(kind)
                        }
                    }
                }

                Button(store.undoableDeletion?.change.menuTitle ?? L10n.text("Löschen rückgängig machen")) {
                    Task {
                        await store.undoLastDeletion()
                    }
                }
                .keyboardShortcut("z", modifiers: [.command, .option])
                .disabled(store.undoableDeletion == nil)

                Button("Eintrag duplizieren") {
                    guard let id = store.overviewSelectionByKind[store.selectedKind] else { return }
                    Task {
                        await store.duplicateItem(kind: store.selectedKind, id: id)
                    }
                }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(
                    store.route != .overview
                        || store.overviewSelectionByKind[store.selectedKind] == nil
                )

                Divider()

                Button("Backup wiederherstellen …") {
                    store.showBackupRestore()
                }
            }
        }

        Settings {
            SettingsView(
                store: store,
                updateController: updateController,
                preferredLanguage: $preferredLanguage
            )
            .preferredColorScheme(followSystemAppearance ? nil : .light)
            .defaultAppStorage(viewDefaults)
            .environment(
                \.locale,
                AppLanguage.normalized(preferredLanguage).locale
            )
        }
    }
}

/// Keeps the single-instance lock for the lifetime of the process and hands
/// a second launch over to the instance that is already running.
@MainActor
enum RunningInstance {
    static var lock: InstanceLock?
    private static var ownership: DataFolderOwnership?
    private static var terminationObserver: NSObjectProtocol?

    /// Warns when another Mac has the shared data folder open, then marks it
    /// as used by this Mac until the app quits.
    static func claimDataFolder() {
        let ownership = DataFolderOwnership(rootURL: InventoryStorageLayout.default.rootURL)
        if let other = ownership.otherHolder() {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L10n.text("Die Sammlung ist auf „%@“ geöffnet.", arguments: other.name)
            alert.informativeText = L10n.text(
                "Seit %@. Wenn beide Macs gleichzeitig arbeiten, gehen Änderungen verloren. Beende Keeb Shelf auf dem anderen Mac und warte, bis iCloud synchronisiert hat. War die App dort abgestürzt, kannst du trotzdem öffnen.",
                arguments: other.since.formatted(date: .abbreviated, time: .shortened)
            )
            alert.addButton(withTitle: L10n.text("Beenden"))
            alert.addButton(withTitle: L10n.text("Trotzdem öffnen"))
            if alert.runModal() == .alertFirstButtonReturn {
                exit(0)
            }
        }
        ownership.claim()
        self.ownership = ownership
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                RunningInstance.ownership?.release()
            }
        }
    }

    static func handOver() -> Never {
        let others = NSRunningApplication
            .runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0 != NSRunningApplication.current }
        if let other = others.first {
            other.activate(options: [.activateAllWindows])
        } else {
            let alert = NSAlert()
            alert.messageText = L10n.text("Keeb Shelf läuft bereits.")
            alert.informativeText = L10n.text("Ein anderer Vorgang verwendet gerade dieselben Daten. Bitte beende ihn und starte die App erneut.")
            alert.runModal()
        }
        exit(0)
    }
}

/// The standard macOS About panel with license, source and data location.
@MainActor
enum AboutPanel {
    static func show() {
        let dataPath = InventoryStorageLayout.default.rootURL.path
            .replacingOccurrences(of: NSHomeDirectory(), with: "~")
        let text = [
            L10n.text("Mechanische Tastatur-Sammlungen lokal erfassen, verwalten und sichern."),
            L10n.text("Lizenz: GNU GPL Version 3 oder später."),
            L10n.text("Quellcode: %@", arguments: "https://github.com/\(GitHubReleaseUpdateService.repository)"),
            L10n.text("Daten: %@", arguments: dataPath)
        ].joined(separator: "\n")
        let credits = NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        )
        NSApplication.shared.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApplication.shared.activate()
    }
}

/// Quitting waits for running saves and asks before an unsaved entry is lost.
@MainActor
final class QuitGuard: NSObject, NSApplicationDelegate {
    weak var store: InventoryStore?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store else { return .terminateNow }
        Task {
            var isIdle = false
            Task {
                await store.waitForPendingWrites()
                isIdle = true
            }
            // At most ten seconds: a stuck cloud folder must not keep the app from quitting.
            let deadline = ContinuousClock.now + .seconds(10)
            while !isIdle, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(20))
            }
            sender.reply(toApplicationShouldTerminate: !store.needsDiscardConfirmation || confirmDiscard())
        }
        return .terminateLater
    }

    private func confirmDiscard() -> Bool {
        let alert = NSAlert()
        alert.messageText = L10n.text("Ungespeicherte Änderungen verwerfen?")
        alert.informativeText = L10n.text("Der geöffnete Eintrag ist nicht gespeichert.")
        alert.addButton(withTitle: L10n.text("Weiter bearbeiten"))
        alert.addButton(withTitle: L10n.text("Änderungen verwerfen und beenden")).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
}
