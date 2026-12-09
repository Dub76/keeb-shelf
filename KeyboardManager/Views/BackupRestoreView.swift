import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Restores the collection from a ZIP backup: pick, check, confirm.
struct BackupRestoreView: View {
    @Bindable var store: InventoryStore
    @State private var isSelectingFile = false
    @State private var isConfirmingReplacement = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Backup wiederherstellen", systemImage: "arrow.counterclockwise")
                .font(.title2.weight(.semibold))

            content

            HStack {
                if case .ready = store.backupFileRestoreState {
                    Button("Anderes Backup …") { isSelectingFile = true }
                }
                Spacer()
                if case .succeeded = store.backupFileRestoreState {
                    Button("Fertig") { store.closeBackupRestore() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Abbrechen", role: .cancel) { store.closeBackupRestore() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(store.isBackupFileRestoreBusy)
                    switch store.backupFileRestoreState {
                    case .idle, .failed:
                        Button("Backup auswählen …") { isSelectingFile = true }
                            .keyboardShortcut(.defaultAction)
                    case .ready:
                        Button("Wiederherstellen …") { isConfirmingReplacement = true }
                            .keyboardShortcut(.defaultAction)
                            .disabled(!store.canRestoreInspectedBackup)
                    case .inspecting, .restoring, .succeeded:
                        EmptyView()
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 500, alignment: .leading)
        .fileImporter(isPresented: $isSelectingFile, allowedContentTypes: [.zip]) { result in
            guard case let .success(url) = result else { return }
            Task { await store.inspectBackup(at: url) }
        }
        .confirmationDialog(
            "Aktuelle Sammlung ersetzen?",
            isPresented: $isConfirmingReplacement,
            titleVisibility: .visible
        ) {
            Button("Sammlung wiederherstellen", role: store.hasExistingData ? .destructive : nil) {
                Task { await store.restoreInspectedBackup() }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text(
                store.hasExistingData
                    ? L10n.text("Das Backup ersetzt die aktuelle Sammlung. Der bisherige Bestand wird vorher im Ordner „Backups“ aufbewahrt.")
                    : L10n.text("Die Sammlung wird aus dem Backup aufgebaut.")
            )
        }
    }

    @ViewBuilder
    private var content: some View {
        switch store.backupFileRestoreState {
        case .idle:
            Text("Wähle ein ZIP-Backup aus Keeb Shelf. Es wird zuerst geprüft; ersetzt wird erst nach deiner Bestätigung.")
                .foregroundStyle(.secondary)
        case let .inspecting(fileName):
            ProgressView("„\(fileName)“ wird geprüft …")
        case let .ready(report):
            reportView(report)
        case let .restoring(fileName):
            ProgressView("„\(fileName)“ wird wiederhergestellt …")
        case let .succeeded(report, previousCollectionURL):
            Label("Sammlung wiederhergestellt", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.green)
            Text("\(report.counts.totalItems) Einträge und \(report.counts.photos) Fotos aus „\(report.sourceFileName)“.")
            if let previousCollectionURL {
                Button("Vorherigen Bestand im Finder zeigen") {
                    NSWorkspace.shared.activateFileViewerSelecting([previousCollectionURL])
                }
            }
        case let .failed(message):
            Label {
                Text(message).textSelection(.enabled)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
    }

    private func reportView(_ report: BackupInspectionReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(report.sourceFileName, systemImage: "doc.zipper")
                .font(.headline)
                .textSelection(.enabled)
            Text("Erstellt mit Version \(report.sourceVersion) · \(ByteCountFormatter.string(fromByteCount: report.sourceByteCount, countStyle: .file))")
                .font(.caption)
                .foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                ForEach(InventoryItemKind.allCases) { kind in
                    GridRow {
                        Text(kind.displayName)
                        Text(report.counts.value(for: kind), format: .number)
                            .gridColumnAlignment(.trailing)
                    }
                }
                GridRow {
                    Text("Fotos")
                    Text(report.counts.photos, format: .number)
                }
            }
            .monospacedDigit()

            ForEach(report.issues) { issue in
                Label {
                    Text(issue.localizedMessage)
                } icon: {
                    Image(systemName: issue.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(issue.severity == .error ? .red : .orange)
                }
                .font(.callout)
            }
            if !report.canImport {
                Text("Dieses Backup kann wegen der Fehler oben nicht wiederhergestellt werden.")
                    .foregroundStyle(.red)
            }
        }
    }
}
