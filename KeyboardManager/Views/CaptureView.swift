import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct CaptureView: View {
    @Bindable var store: InventoryStore
    @Environment(\.undoManager) private var undoManager
    @State private var draft = InventoryDraft(kind: .board)
    @State private var baseline = InventoryDraft(kind: .board)
    @State private var preparedPhotos: [PreparedPhoto] = []
    @State private var isPhotoImporterPresented = false
    @State private var isExternalPhotoConfirmationPresented = false
    @State private var isDownloadingExternalPhotos = false
    @State private var externalPhotoDownloadTask: Task<Void, Never>?
    @State private var isDeleteConfirmationPresented = false
    @State private var photoImportError: String?
    @State private var isPhotoDropTargeted = false
    @State private var isLoadingDroppedPhotos = false
    @State private var pasteMonitor: Any?
    @FocusState private var isNameFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            let layout = CaptureLayout(availableWidth: geometry.size.width)

            VStack(spacing: 0) {
                editorHeader
                Divider()
                HStack(spacing: 0) {
                    editorForm
                        .frame(width: layout.formWidth)
                        .clipped()

                    Divider()

                    preview
                        .frame(width: layout.previewWidth)
                        .clipped()
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            // The editor closes after saving, so input made meanwhile would be lost.
            .disabled(store.editorSaveState == .saving)
            .overlay {
                if isPhotoDropTargeted {
                    photoDropOverlay
                }
            }
            .onDrop(of: DroppedPhotoLoader.acceptedTypes, isTargeted: $isPhotoDropTargeted) { providers in
                handlePhotoDrop(providers)
            }
        }
        .task(id: store.editorIdentity) {
            loadDraft()
        }
        .onChange(of: draft) {
            updateDirtiness()
        }
        .onChange(of: preparedPhotos) {
            updateDirtiness()
        }
        .onAppear {
            installPasteMonitor()
        }
        .onDisappear {
            removePasteMonitor()
            externalPhotoDownloadTask?.cancel()
            externalPhotoDownloadTask = nil
            isDownloadingExternalPhotos = false
        }
        .fileImporter(
            isPresented: $isPhotoImporterPresented,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true,
            onCompletion: handlePhotoSelection
        )
        .alert("Fotoimport fehlgeschlagen", isPresented: photoErrorPresented) {
            Button("OK", role: .cancel) {
                photoImportError = nil
            }
        } message: {
            Text(photoImportError ?? "")
        }
        .confirmationDialog(
            "Externe Importbilder lokal übernehmen?",
            isPresented: $isExternalPhotoConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Herunterladen und lokal übernehmen") {
                downloadExternalPhotos()
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text(
                "Keeb Shelf verbindet sich einmalig mit \(externalImageHostSummary). Die Antworten werden nur über HTTPS geladen, als Bilder geprüft und erst beim Speichern in den lokalen Fotobestand übernommen. Die externen Bildadressen werden danach aus diesem Eintrag entfernt."
            )
        }
        .confirmationDialog(
            "Ungespeicherte Änderungen verwerfen?",
            isPresented: $store.isDiscardConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Änderungen verwerfen", role: .destructive) {
                store.confirmDiscardAndContinue()
            }
            Button("Weiter bearbeiten", role: .cancel) {
                store.cancelDiscard()
            }
        } message: {
            Text("Der aktuelle Entwurf wurde noch nicht gespeichert.")
        }
        .confirmationDialog(
            "\(draft.kind.singularName) wirklich löschen?",
            isPresented: $isDeleteConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Löschen", role: .destructive) {
                Task {
                    _ = await store.deleteItem(kind: draft.kind, id: draft.id)
                }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Der Eintrag und seine verwalteten Fotos werden dauerhaft entfernt. Verknüpfungen werden konsistent gelöst.")
        }
    }

    private var editorHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                inventoryKindPicker
                    .layoutPriority(1)

                Spacer(minLength: 8)

                editorActionButtons
            }

            VStack(alignment: .trailing, spacing: 10) {
                inventoryKindPicker
                editorActionButtons
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var inventoryKindPicker: some View {
        HStack(spacing: 10) {
            Text("Inventartyp")
                .font(.callout.weight(.medium))
                .fixedSize()

            Picker("Inventartyp", selection: kindSelection) {
                ForEach(InventoryItemKind.allCases) { kind in
                    Label(kind.displayName, systemImage: kind.systemImage)
                        .tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 520)
        }
    }

    private var editorActionButtons: some View {
        HStack(spacing: 10) {
            Button("Verwerfen", role: .cancel) {
                store.requestRoute(.overview)
            }
            .accessibilityIdentifier("capture.discard")
            .disabled(isSaving)

            if store.selectedItemID != nil {
                Button("Löschen", role: .destructive) {
                    isDeleteConfirmationPresented = true
                }
            }

            Button("Speichern") {
                save()
            }
            .accessibilityIdentifier("capture.save")
            .keyboardShortcut("s", modifiers: .command)
            .buttonStyle(.borderedProminent)
            .disabled(isSaving)
        }
        .fixedSize()
    }

    private var editorForm: some View {
        Form {
            identitySection
            kindSpecificSections
            relationshipSection
            photoSection
            notesSection
            importWarningsSection
        }
        .formStyle(.grouped)
    }

    private var identitySection: some View {
        Section("Basisdaten") {
            TextField("Name", text: $draft.name)
                .accessibilityIdentifier("capture.name")
                .focused($isNameFocused)
                .accessibilityLabel("Name, Pflichtfeld")
            if draft.kind != .switchSet {
                LibraryTextField(
                    title: "Hersteller",
                    text: $draft.manufacturer,
                    values: store.libraryValues(for: manufacturerLibraryKey),
                    onDelete: deleteValue(from: manufacturerLibraryKey)
                )
            }

            if draft.kind == .keycapSet || draft.kind == .artisanSet {
                LibraryTextField(
                    title: "Profil",
                    text: $draft.profile,
                    values: store.libraryValues(for: draft.kind == .keycapSet ? "keycapProfiles" : "artisanProfiles"),
                    onDelete: deleteValue(from: draft.kind == .keycapSet ? "keycapProfiles" : "artisanProfiles")
                )
                LibraryTextField(
                    title: "Material",
                    text: $draft.material,
                    values: store.libraryValues(for: draft.kind == .keycapSet ? "keycapMaterials" : "artisanMaterials"),
                    onDelete: deleteValue(from: draft.kind == .keycapSet ? "keycapMaterials" : "artisanMaterials")
                )
                if draft.kind == .keycapSet {
                    LibraryTextField(title: "Beschriftung", text: $draft.legendMethod, values: store.legendMethodSuggestions(), onDelete: deleteValue(from: "keycapLegendMethods"))
                } else {
                    LibraryTextField(
                        title: "Status",
                        text: $draft.status,
                        values: store.libraryValues(for: "artisanStatuses"),
                        onDelete: deleteValue(from: "artisanStatuses")
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var kindSpecificSections: some View {
        switch draft.kind {
        case .board:
            Section("Keyboard") {
                LibraryTextField(title: "Format", text: $draft.format, values: store.libraryValues(for: "formats"), onDelete: deleteValue(from: "formats"))
                LibraryTextField(title: "Farbe", text: $draft.color, values: store.libraryValues(for: "boardColors"), onDelete: deleteValue(from: "boardColors"))
                LibraryTextField(title: "Gewicht-Material", text: $draft.weightMaterial, values: store.weightMaterialSuggestions(), onDelete: deleteValue(from: "boardWeightMaterials"))
                TextField("Gewicht (g)", text: $draft.weightGramsText)
                LibraryTextField(title: "Layout", text: $draft.layout, values: store.layoutSuggestions(), onDelete: deleteValue(from: "boardLayouts"))
                LibraryTextField(title: "Mounting", text: $draft.mounting, values: store.mountingSuggestions(), onDelete: deleteValue(from: "boardMountings"))
                LibraryTextField(title: "Case-Material", text: $draft.caseMaterial, values: store.caseMaterialSuggestions(), onDelete: deleteValue(from: "boardCaseMaterials"))
                TextField("Tippwinkel", text: $draft.typingAngle)
                LibraryTextField(title: "Plate (verbaut)", text: $draft.plate, values: store.libraryValues(for: "plates"), onDelete: deleteValue(from: "plates"))
                LibraryTextField(title: "Zusätzliche Plates", text: $draft.sparePlates, values: store.libraryValues(for: "plates"), onDelete: deleteValue(from: "plates"))
                LibraryTextField(title: "PCB", text: $draft.pcb, values: store.libraryValues(for: "pcbs"), onDelete: deleteValue(from: "pcbs"))
                LibraryTextField(title: "Stabilisatoren", text: $draft.stabilizers, values: store.libraryValues(for: "stabs"), onDelete: deleteValue(from: "stabs"))
                LibraryTextField(title: "Stab-Montage", text: $draft.stabMount, values: store.stabMountSuggestions(), onDelete: deleteValue(from: "boardStabMounts"))
            }
            Section("Kauf") {
                Picker("Status", selection: $draft.status) {
                    ForEach(BoardStatus.allCases) { status in
                        Text(status.title).tag(status.rawValue)
                    }
                }
                TextField("Preis (€)", text: $draft.purchasePriceText)
                purchaseDateFields
                LibraryTextField(title: "Shop", text: $draft.purchaseShop, values: store.libraryValues(for: "boardShops"), onDelete: deleteValue(from: "boardShops"))
            }
        case .keycapSet:
            Section("Set-Inhalt") {
                TextField("Kits, durch Komma getrennt", text: listEntriesBinding)
                TextField("HTTPS-Quelladresse", text: $draft.sourceURL)
                    .textContentType(.URL)
            }
            Section("Kauf") {
                Picker("Status", selection: $draft.status) {
                    ForEach(BoardStatus.allCases) { status in
                        Text(status.title).tag(status.rawValue)
                    }
                    ForEach(store.customKeycapStatuses(including: draft.status), id: \.self) { status in
                        Text(status).tag(status)
                    }
                }
                TextField("Preis (€)", text: $draft.purchasePriceText)
                ForEach(draft.normalizedListEntries, id: \.self) { kit in
                    TextField(L10n.text("Preis für %@ (€)", arguments: kit), text: kitPriceBinding(kit))
                }
                purchaseDateFields
                LibraryTextField(title: "Shop", text: $draft.sourceShop, values: store.keycapShopSuggestions(), onDelete: deleteValue(from: "keycapShops"))
            }
        case .artisanSet:
            Section("Artisan") {
                TextField("Tags, durch Komma getrennt", text: listEntriesBinding)
                sourceFields
            }
        case .switchSet:
            switchTechnicalSection
        case .pcb:
            Section("PCB") {
                LibraryTextField(title: "Format", text: $draft.format, values: store.pcbFormatSuggestions(), onDelete: deleteValue(from: "pcbFormats"))
                LibraryTextField(title: "Typ", text: $draft.switchType, values: store.pcbSwitchTypeSuggestions(), onDelete: deleteValue(from: "pcbSwitchTypes"))
                LibraryTextField(title: "Hotswap/Löten", text: $draft.mounting, values: store.pcbMountingSuggestions(), onDelete: deleteValue(from: "pcbMountings"))
                LibraryTextField(title: "Firmware", text: $draft.firmware, values: store.pcbFirmwareSuggestions(), onDelete: deleteValue(from: "pcbFirmwares"))
                LibraryTextField(title: "Verbindung", text: $draft.connection, values: store.pcbConnectionSuggestions(), onDelete: deleteValue(from: "pcbConnections"))
                Picker("Status", selection: $draft.status) {
                    ForEach(BoardStatus.allCases) { status in
                        Text(status.title).tag(status.rawValue)
                    }
                }
                LibraryTextField(title: "Shop", text: $draft.sourceShop, values: store.libraryValues(for: "pcbShops"), onDelete: deleteValue(from: "pcbShops"))
                TextField("HTTPS-Quelladresse", text: $draft.sourceURL)
                    .textContentType(.URL)
            }
            Section("Layout und Beleuchtung") {
                ForEach(PCB.featureOptions, id: \.self) { option in
                    Toggle(option, isOn: featureBinding(option))
                }
            }
        }
    }

    /// Adds or removes one entry of the PCB feature list.
    private func featureBinding(_ option: String) -> Binding<Bool> {
        Binding(
            get: { draft.normalizedListEntries.contains(option) },
            set: { isOn in
                let others = draft.normalizedListEntries.filter { $0 != option }
                draft.listEntries = isOn
                    ? PCB.featureOptions.filter { $0 == option || others.contains($0) }
                        + others.filter { !PCB.featureOptions.contains($0) }
                    : others
            }
        )
    }

    @ViewBuilder
    private var purchaseDateFields: some View {
        Toggle("Kaufdatum angeben", isOn: hasPurchaseDate)
        if draft.purchaseDate != nil {
            DatePicker("Kaufdatum", selection: purchaseDate, displayedComponents: .date)
        }
    }

    private var sourceFields: some View {
        Group {
            TextField("Shop", text: $draft.sourceShop)
            TextField("HTTPS-Quelladresse", text: $draft.sourceURL)
                .textContentType(.URL)
        }
    }

    private var switchTechnicalSection: some View {
        Group {
            Section("Switch") {
                LibraryTextField(title: "Typ", text: $draft.switchType, values: store.libraryValues(for: "switchTypes"), onDelete: deleteValue(from: "switchTypes"))
                Picker("Pins", selection: $draft.pins) {
                    ForEach(SwitchPins.allCases) { pins in
                        Text(pins.displayName).tag(pins)
                    }
                }
                TextField("Gesamtbestand", value: $draft.quantity, format: .number)
                Toggle("LED-Diffusor", isOn: $draft.hasLEDDiffuser)
                Toggle("Werkseitig geschmiert", isOn: $draft.isFactoryLubed)
            }

            Section("Kauf") {
                Picker("Status", selection: $draft.status) {
                    ForEach(BoardStatus.allCases) { status in
                        Text(status.title).tag(status.rawValue)
                    }
                }
                TextField("Preis je 10 Stück (€)", text: $draft.purchasePriceText)
                purchaseDateFields
                LibraryTextField(title: "Shop", text: $draft.sourceShop, values: store.libraryValues(for: "switchShops"), onDelete: deleteValue(from: "switchShops"))
            }

            Section("Materialien") {
                LibraryTextField(title: "Top Housing", text: $draft.topHousingMaterial, values: store.libraryValues(for: "switchTopHousingMaterials"), onDelete: deleteValue(from: "switchTopHousingMaterials"))
                LibraryTextField(title: "Bottom Housing", text: $draft.bottomHousingMaterial, values: store.libraryValues(for: "switchBottomHousingMaterials"), onDelete: deleteValue(from: "switchBottomHousingMaterials"))
                LibraryTextField(title: "Stem", text: $draft.stemMaterial, values: store.libraryValues(for: "switchStemMaterials"), onDelete: deleteValue(from: "switchStemMaterials"))
                LibraryTextField(title: "Federlänge", text: $draft.springLength, values: store.libraryValues(for: "switchSpringLengths"), onDelete: deleteValue(from: "switchSpringLengths"))
                LibraryTextField(title: "Federtyp", text: $draft.springType, values: store.libraryValues(for: "switchSpringTypes"), onDelete: deleteValue(from: "switchSpringTypes"))
            }

            Section("Wege und Kräfte") {
                LibraryTextField(title: "Pre-Travel", text: $draft.preTravel, values: store.libraryValues(for: "switchPreTravels"), onDelete: deleteValue(from: "switchPreTravels"))
                LibraryTextField(title: "Total Travel", text: $draft.totalTravel, values: store.libraryValues(for: "switchTotalTravels"), onDelete: deleteValue(from: "switchTotalTravels"))
                LibraryTextField(title: "Operating Force", text: $draft.operatingForce, values: store.libraryValues(for: "switchOperatingForces"), onDelete: deleteValue(from: "switchOperatingForces"))
                LibraryTextField(title: "Bottom-out Force", text: $draft.bottomOutForce, values: store.libraryValues(for: "switchBottomOutForces"), onDelete: deleteValue(from: "switchBottomOutForces"))
            }
        }
    }

    @ViewBuilder
    private var relationshipSection: some View {
        switch draft.kind {
        case .board:
            Section("Komponenten") {
                Picker("Keycap-Set", selection: optionalSelection($draft.keycapSetID)) {
                    Text("Nicht zugeordnet").tag("")
                    ForEach(store.snapshot.keycapSets.sorted(by: nameSort)) { item in
                        Text(item.name).tag(item.id)
                    }
                }
                if store.snapshot.switchSets.isEmpty {
                    Text("Noch keine Switch-Sets vorhanden.")
                        .foregroundStyle(.secondary)
                } else {
                    boardSwitchInstallations
                }
            }
        case .keycapSet, .artisanSet, .pcb:
            Section("Montage") {
                Picker("Board", selection: optionalSelection($draft.mountedBoardID)) {
                    Text("Nicht montiert").tag("")
                    ForEach(store.snapshot.boards.sorted(by: nameSort)) { board in
                        Text(board.name).tag(board.id)
                    }
                }
            }
        case .switchSet:
            Section("Installationen") {
                if store.snapshot.boards.isEmpty {
                    Text("Noch keine Boards vorhanden.")
                        .foregroundStyle(.secondary)
                } else {
                    switchBoardInstallations
                    LabeledContent("Verbaut") {
                        Text(draft.installations.values.reduce(0, +), format: .number)
                            .monospacedDigit()
                    }
                    LabeledContent("Verfügbar") {
                        Text(max(draft.quantity - draft.installations.values.reduce(0, +), 0), format: .number)
                            .monospacedDigit()
                    }
                }
            }
        }
    }

    private var photoSection: some View {
        Section("Fotos") {
            if allPhotoIDs.isEmpty {
                Text("Noch keine lokalen Fotos.")
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(allPhotoIDs, id: \.self) { photoID in
                            PhotoEditorTile(
                                photoID: photoID,
                                image: image(for: photoID),
                                isMain: draft.mainPhotoID == photoID,
                                canMoveBack: allPhotoIDs.first != photoID,
                                canMoveForward: allPhotoIDs.last != photoID,
                                setMain: {
                                    registerStructuralUndo()
                                    draft.mainPhotoID = photoID
                                },
                                remove: {
                                    registerStructuralUndo()
                                    removePhoto(photoID)
                                },
                                move: { offset in
                                    registerStructuralUndo()
                                    draft.movePhoto(photoID, by: offset)
                                },
                                receiveDrop: { payloads in
                                    guard let movedID = payloads.lazy.compactMap(PhotoReorderDrag.photoID(from:)).first,
                                          movedID != photoID,
                                          draft.photoIDs.contains(movedID) else { return false }
                                    registerStructuralUndo()
                                    withAnimation(.snappy) {
                                        draft.movePhoto(movedID, onto: photoID)
                                    }
                                    return true
                                }
                            )
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(height: 140)
            }

            HStack {
                Button {
                    isPhotoImporterPresented = true
                } label: {
                    Label("Fotos hinzufügen …", systemImage: "photo.badge.plus")
                }
                Button {
                    pastePhotos()
                } label: {
                    Label("Aus Zwischenablage einfügen", systemImage: "doc.on.clipboard")
                }
                .help("Fotos aus der Zwischenablage einfügen (⌘V, wenn kein Textfeld aktiv ist)")
                if isLoadingDroppedPhotos {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            Text("Oder Fotos aus Finder, Fotos oder dem Browser hierher ziehen. Die Reihenfolge änderst du, indem du ein Foto auf ein anderes ziehst.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            if !externalImageURLs.isEmpty {
                Divider()
                LabeledContent("Externe Importbilder") {
                    Text(externalImageURLs.count, format: .number)
                        .monospacedDigit()
                }
                Text("Diese importierten Bildadressen werden nicht automatisch aufgerufen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    isExternalPhotoConfirmationPresented = true
                } label: {
                    Label(
                        isDownloadingExternalPhotos
                            ? "Importbilder werden geladen …"
                            : "Importbilder herunterladen und lokal übernehmen …",
                        systemImage: "icloud.and.arrow.down"
                    )
                }
                .disabled(isDownloadingExternalPhotos)

                if isDownloadingExternalPhotos {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            Text("JPEG, PNG, GIF, WebP und HEIC; maximal 30 MiB. Große Bilder werden auf höchstens 1920 × 1080 Pixel skaliert.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var notesSection: some View {
        Section("Notizen") {
            TextEditor(text: $draft.notes)
                .font(.body)
                .frame(minHeight: 100)
                .accessibilityLabel("Notizen")
        }
    }

    @ViewBuilder
    private var importWarningsSection: some View {
        if draft.kind == .switchSet, !draft.importWarnings.isEmpty {
            Section("Importhinweise") {
                ForEach(draft.importWarnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle")
                }
            }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 18) {
            Group {
                if let mainPhotoID = draft.mainPhotoID, let image = image(for: mainPhotoID) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 220)
                        .clipShape(.rect(cornerRadius: 10))
                } else {
                    ContentUnavailableView(
                        "Kein Hauptfoto",
                        systemImage: draft.kind.systemImage,
                        description: Text("Ein hinzugefügtes Foto kann als Hauptfoto markiert werden.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 190)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(draft.normalizedName.isEmpty ? "Unbenannter Entwurf" : draft.normalizedName)
                    .font(.title2.weight(.semibold))
                if !draft.manufacturer.isEmpty {
                    Text(draft.manufacturer)
                        .foregroundStyle(.secondary)
                }
                Label("\(allPhotoIDs.count) Fotos", systemImage: "photo.on.rectangle")
                previewDetails
            }

            Divider()
            saveStatus
            Spacer()
        }
        .padding(20)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private var previewDetails: some View {
        switch draft.kind {
        case .board:
            if !draft.format.isEmpty { Label(draft.format, systemImage: "rectangle.split.3x1") }
            if !draft.color.isEmpty { Label(draft.color, systemImage: "paintpalette") }
            if !draft.weightMaterial.isEmpty { Label("Gewicht-Material: \(draft.weightMaterial)", systemImage: "scalemass") }
            if !draft.pcb.isEmpty { Label("PCB: \(draft.pcb)", systemImage: "cpu") }
            if !draft.plate.isEmpty { Label("Plate: \(draft.plate)", systemImage: "square.grid.3x3") }
        case .keycapSet:
            if !draft.profile.isEmpty { Label(draft.profile, systemImage: "square.grid.3x3") }
            if !draft.normalizedListEntries.isEmpty {
                Text(draft.normalizedListEntries.joined(separator: " · "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .artisanSet:
            if !draft.normalizedListEntries.isEmpty {
                Text(draft.normalizedListEntries.map { "#\($0)" }.joined(separator: " "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .pcb:
            if !draft.format.isEmpty { Label(draft.format, systemImage: "rectangle.split.3x1") }
            if !draft.switchType.isEmpty { Label(draft.switchType, systemImage: "cpu") }
            if !draft.mounting.isEmpty { Label(draft.mounting, systemImage: "wrench.and.screwdriver") }
            if !draft.normalizedListEntries.isEmpty {
                Text(draft.normalizedListEntries.joined(separator: " · "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .switchSet:
            Label(draft.pins.displayName, systemImage: "switch.2")
            Label("\(draft.quantity) gesamt · \(max(draft.quantity - draft.installations.values.reduce(0, +), 0)) verfügbar", systemImage: "number")
        }
    }

    @ViewBuilder
    private var saveStatus: some View {
        switch store.editorSaveState {
        case .idle:
            Label(store.isEditorDirty ? "Ungespeicherte Änderungen" : "Keine Änderungen", systemImage: store.isEditorDirty ? "circle.fill" : "checkmark.circle")
                .foregroundStyle(store.isEditorDirty ? .orange : .secondary)
        case .saving:
            HStack {
                ProgressView().controlSize(.small)
                Text("Wird gespeichert …")
            }
        case let .saved(message):
            Label(message, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }

    private var kindSelection: Binding<InventoryItemKind> {
        Binding(
            get: { store.selectedKind },
            set: { store.prepareNewItem($0) }
        )
    }

    private var listEntriesBinding: Binding<String> {
        Binding(
            get: { draft.listEntries.joined(separator: ", ") },
            set: { draft.updateListEntries($0.components(separatedBy: ",")) }
        )
    }

    private func kitPriceBinding(_ kit: String) -> Binding<String> {
        Binding(
            get: { draft.kitPriceTexts[kit] ?? "" },
            set: { draft.kitPriceTexts[kit] = $0 }
        )
    }

    private var allPhotoIDs: [String] {
        draft.photoIDs
    }

    private func deleteValue(from key: String) -> (String) -> Void {
        { value in
            Task { await store.deleteLibraryValue(value, for: key) }
        }
    }

    private var manufacturerLibraryKey: String {
        switch draft.kind {
        case .board: "manufacturers"
        case .keycapSet: "keycapManufacturers"
        case .artisanSet: "artisanManufacturers"
        case .switchSet: ""
        case .pcb: "pcbManufacturers"
        }
    }

    private var isSaving: Bool {
        if isDownloadingExternalPhotos { return true }
        if case .saving = store.editorSaveState { return true }
        return false
    }

    private var externalImageURLs: [String] {
        var seen = Set<String>()
        return ([draft.coverURL] + draft.externalImageURLs).filter { value in
            !value.isEmpty && seen.insert(value).inserted
        }
    }

    private var externalImageHostSummary: String {
        let hosts = externalImageURLs.compactMap {
            URLComponents(string: $0)?.host
        }
        let uniqueHosts = Array(Set(hosts)).sorted()
        if uniqueHosts.isEmpty {
            return L10n.text("den hinterlegten Bildservern")
        }
        if uniqueHosts.count <= 3 {
            return uniqueHosts.joined(separator: ", ")
        }
        return L10n.text(
            "%@ und %lld weiteren Hosts",
            arguments: uniqueHosts.prefix(3).joined(separator: ", "),
            uniqueHosts.count - 3
        )
    }

    private var photoErrorPresented: Binding<Bool> {
        Binding(
            get: { photoImportError != nil },
            set: { if !$0 { photoImportError = nil } }
        )
    }

    private func optionalSelection(_ binding: Binding<String?>) -> Binding<String> {
        Binding(
            get: { binding.wrappedValue ?? "" },
            set: { binding.wrappedValue = $0.isEmpty ? nil : $0 }
        )
    }

    private func installationRows(
        values: [(id: String, name: String, total: Int?)],
        label: String,
        removeLabel: String
    ) -> some View {
        Group {
            Text(label)
                .font(.headline)
            ForEach(values, id: \.id) { value in
                let installedQuantity = draft.installations[value.id, default: 0]
                HStack {
                    Text(value.name)
                    Spacer()
                    if let total = value.total {
                        Text("\(installedQuantity) von \(total) verbaut")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    } else {
                        Text("\(installedQuantity) verbaut")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Stepper(
                        value: installationBinding(value.id),
                        in: 1 ... max(value.total ?? 10_000, 1)
                    ) {
                        EmptyView()
                    }
                    .labelsHidden()

                    Button(removeLabel, systemImage: "minus.circle") {
                        draft.installations.removeValue(forKey: value.id)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(value.name) entfernen")
                }
            }
        }
    }

    @ViewBuilder
    private var boardSwitchInstallations: some View {
        let installed = store.snapshot.switchSets
            .filter { (draft.installations[$0.id] ?? 0) > 0 }
            .sorted(by: nameSort)
            .map { ($0.id, $0.name, Optional($0.quantity)) }
        let available = store.snapshot.switchSets
            .filter { draft.installations[$0.id] == nil }
            .sorted(by: nameSort)

        if installed.isEmpty {
            Text("Noch keine Switches zugeordnet.")
                .foregroundStyle(.secondary)
        } else {
            installationRows(
                values: installed,
                label: "Verbaute Switches",
                removeLabel: "Switch entfernen"
            )
        }

        Menu("Switch hinzufügen …") {
            ForEach(available) { switchSet in
                Button(switchSet.name) {
                    draft.installations[switchSet.id] = 1
                }
            }
        }
        .disabled(available.isEmpty)
    }

    @ViewBuilder
    private var switchBoardInstallations: some View {
        let installed = store.snapshot.boards
            .filter { (draft.installations[$0.id] ?? 0) > 0 }
            .sorted(by: nameSort)
            .map { ($0.id, $0.name, Optional<Int>.none) }
        let available = store.snapshot.boards
            .filter { draft.installations[$0.id] == nil }
            .sorted(by: nameSort)

        if installed.isEmpty {
            Text("Noch auf keinem Board installiert.")
                .foregroundStyle(.secondary)
        } else {
            installationRows(
                values: installed,
                label: "Installierte Boards",
                removeLabel: "Board entfernen"
            )
        }

        Menu("Board hinzufügen …") {
            ForEach(available) { board in
                Button(board.name) {
                    draft.installations[board.id] = 1
                }
            }
        }
        .disabled(available.isEmpty)
    }

    private func installationBinding(_ id: String) -> Binding<Int> {
        Binding(
            get: { draft.installations[id, default: 0] },
            set: {
                if $0 == 0 {
                    draft.installations.removeValue(forKey: id)
                } else {
                    draft.installations[id] = $0
                }
            }
        )
    }

    private func loadDraft() {
        externalPhotoDownloadTask?.cancel()
        externalPhotoDownloadTask = nil
        isDownloadingExternalPhotos = false
        photoImportError = nil
        store.clearEditorStatus()
        if let duplicate = store.takePendingDuplicate() {
            // The copy counts as unsaved, so leaving asks before discarding it.
            draft = duplicate.draft
            baseline = InventoryDraft(
                kind: duplicate.draft.kind,
                id: duplicate.draft.id,
                createdAt: duplicate.draft.createdAt
            )
            preparedPhotos = duplicate.photos
            updateDirtiness()
        } else {
            let loaded = store.editorDraft()
            draft = loaded
            baseline = loaded
            preparedPhotos = []
            store.isEditorDirty = false
        }
        Task { @MainActor in
            isNameFocused = true
        }
    }

    private func updateDirtiness() {
        store.isEditorDirty = draft != baseline || !preparedPhotos.isEmpty
        if store.isEditorDirty {
            store.clearEditorStatus()
        }
    }

    private func save() {
        Task {
            let succeeded = await store.save(draft, preparedPhotos: preparedPhotos)
            if succeeded {
                baseline = draft
                preparedPhotos = []
            }
        }
    }

    private var hasPurchaseDate: Binding<Bool> {
        Binding(
            get: { draft.purchaseDate != nil },
            set: { draft.purchaseDate = $0 ? (draft.purchaseDate ?? .now) : nil }
        )
    }

    private var purchaseDate: Binding<Date> {
        Binding(
            get: { draft.purchaseDate ?? .now },
            set: { draft.purchaseDate = $0 }
        )
    }

    private func handlePhotoSelection(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            Task {
                await addPhotos(from: urls)
            }
        case let .failure(error):
            photoImportError = error.localizedDescription
        }
    }

    /// Shared by the file dialog and drag and drop, so dropped photos get the
    /// same checks, scaling and GPS removal as chosen ones.
    private func addPhotos(from urls: [URL]) async {
        guard !urls.isEmpty else { return }
        do {
            let photos = try await store.preparePhotos(urls: urls, for: draft)
            registerStructuralUndo()
            preparedPhotos.append(contentsOf: photos)
            draft.photoIDs.append(contentsOf: photos.map(\.record.id))
            if draft.mainPhotoID == nil {
                draft.mainPhotoID = photos.first?.record.id
            }
        } catch {
            photoImportError = error.localizedDescription
        }
    }

    private func handlePhotoDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty, !isLoadingDroppedPhotos else { return false }
        isLoadingDroppedPhotos = true
        let loader = DroppedPhotoLoader()
        Task {
            let result = await loader.load(providers)
            await addPhotos(from: result.urls)
            loader.removeTemporaryFiles()
            isLoadingDroppedPhotos = false
            if result.skippedCount > 0, photoImportError == nil {
                photoImportError = L10n.text(
                    "%lld abgelegte Elemente sind keine Bilder und wurden übersprungen.",
                    arguments: result.skippedCount
                )
            }
        }
        return true
    }

    private var photoDropOverlay: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
            .background(Color.accentColor.opacity(0.08), in: .rect(cornerRadius: 12))
            .overlay {
                Label("Fotos hier ablegen", systemImage: "photo.badge.plus")
                    .font(.title2.bold())
                    .padding(14)
                    .background(.regularMaterial, in: .capsule)
            }
            .padding(8)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// ⌘V adds photos when the clipboard holds images, unless a text field
    /// has focus and the clipboard could just as well be text for it.
    private func installPasteMonitor() {
        removePasteMonitor()
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "v" else {
                return event
            }
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard event.window?.isKeyWindow == true,
                      store.route == .capture,
                      !isSaving,
                      event.window?.attachedSheet == nil else { return false }
                let textHasFocus = event.window?.firstResponder is NSText
                guard PhotoPasteboard.shouldPasteAsPhotos(.general, textHasFocus: textHasFocus) else {
                    return false
                }
                pastePhotos()
                return true
            }
            return handled ? nil : event
        }
    }

    private func removePasteMonitor() {
        if let pasteMonitor {
            NSEvent.removeMonitor(pasteMonitor)
        }
        pasteMonitor = nil
    }

    private func pastePhotos() {
        guard !isLoadingDroppedPhotos else { return }
        let pasteboard = NSPasteboard.general
        guard PhotoPasteboard.containsImages(pasteboard) else {
            photoImportError = L10n.text("In der Zwischenablage ist kein Bild.")
            return
        }
        let loader = DroppedPhotoLoader()
        do {
            let urls = try PhotoPasteboard.imageURLs(
                from: pasteboard,
                temporaryDirectory: loader.temporaryDirectory
            )
            isLoadingDroppedPhotos = true
            Task {
                await addPhotos(from: urls)
                loader.removeTemporaryFiles()
                isLoadingDroppedPhotos = false
            }
        } catch {
            loader.removeTemporaryFiles()
            photoImportError = error.localizedDescription
        }
    }

    private func downloadExternalPhotos() {
        guard !isDownloadingExternalPhotos, !externalImageURLs.isEmpty else { return }
        let urls = externalImageURLs
        isDownloadingExternalPhotos = true

        externalPhotoDownloadTask = Task {
            defer {
                isDownloadingExternalPhotos = false
                externalPhotoDownloadTask = nil
            }
            do {
                let photos = try await store.prepareExternalPhotos(urlStrings: urls, for: draft)
                try Task.checkCancellation()
                registerStructuralUndo()
                preparedPhotos.append(contentsOf: photos)
                draft.photoIDs.append(contentsOf: photos.map(\.record.id))
                if draft.mainPhotoID == nil {
                    draft.mainPhotoID = photos.first?.record.id
                }
                draft.coverURL = ""
                draft.externalImageURLs = []
            } catch is CancellationError {
                return
            } catch {
                photoImportError = error.localizedDescription
            }
        }
    }

    private func removePhoto(_ id: String) {
        draft.photoIDs.removeAll { $0 == id }
        preparedPhotos.removeAll { $0.record.id == id }
        if draft.mainPhotoID == id {
            draft.mainPhotoID = draft.photoIDs.first
        }
    }

    private func image(for photoID: String) -> NSImage? {
        if let prepared = preparedPhotos.first(where: { $0.record.id == photoID }) {
            return NSImage(data: prepared.data)
        }
        guard let record = store.snapshot.photos.first(where: { $0.id == photoID }) else {
            return nil
        }
        guard let fileName = record.managedFileName else { return nil }
        let url = InventoryStorageLayout.default.currentPhotosDirectoryURL
            .appendingPathComponent(fileName)
        return NSImage(contentsOf: url)
    }

    private func registerStructuralUndo() {
        let oldDraft = draft
        let oldPhotos = preparedPhotos
        undoManager?.registerUndo(withTarget: UndoBridge.shared) { _ in
            MainActor.assumeIsolated {
                draft = oldDraft
                preparedPhotos = oldPhotos
            }
        }
        undoManager?.setActionName("Editoränderung")
    }

    private func nameSort<T: Identifiable>(_ lhs: T, _ rhs: T) -> Bool where T: NamedInventoryItem {
        lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
}

struct CaptureLayout: Equatable {
    static let minimumPreviewWidth: CGFloat = 280
    static let maximumPreviewWidth: CGFloat = 360
    static let previewFraction = 0.32
    static let dividerWidth: CGFloat = 1

    var availableWidth: CGFloat

    var previewWidth: CGFloat {
        min(
            Self.maximumPreviewWidth,
            max(Self.minimumPreviewWidth, availableWidth * Self.previewFraction)
        )
    }

    var formWidth: CGFloat {
        max(0, availableWidth - previewWidth - Self.dividerWidth)
    }
}

private protocol NamedInventoryItem {
    var name: String { get }
}

extension Board: NamedInventoryItem {}
extension KeycapSet: NamedInventoryItem {}
extension SwitchSet: NamedInventoryItem {}

@MainActor
private final class UndoBridge: NSObject {
    static let shared = UndoBridge()
}

private struct PhotoEditorTile: View {
    var photoID: String
    var image: NSImage?
    var isMain: Bool
    var canMoveBack: Bool
    var canMoveForward: Bool
    var setMain: () -> Void
    var remove: () -> Void
    var move: (Int) -> Void
    var receiveDrop: ([String]) -> Bool
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .font(.title)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 104, height: 82)
            .background(.quaternary)
            .clipShape(.rect(cornerRadius: 8))
            .overlay(alignment: .topTrailing) {
                if isMain {
                    Image(systemName: "star.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .tint)
                        .padding(5)
                }
            }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                }
            }
            .draggable(PhotoReorderDrag.payload(for: photoID)) {
                Group {
                    if let image {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo")
                    }
                }
                .frame(width: 80, height: 62)
                .clipShape(.rect(cornerRadius: 6))
            }
            .dropDestination(for: String.self) { payloads, _ in
                receiveDrop(payloads)
            } isTargeted: {
                isDropTargeted = $0
            }
            .contextMenu {
                Button("Als Hauptfoto", systemImage: "star", action: setMain)
                    .disabled(isMain)
                Button("Nach vorne", systemImage: "arrow.left") { move(-1) }
                    .disabled(!canMoveBack)
                Button("Nach hinten", systemImage: "arrow.right") { move(1) }
                    .disabled(!canMoveForward)
                Divider()
                Button("Foto entfernen", systemImage: "trash", role: .destructive, action: remove)
            }

            HStack(spacing: 8) {
                Button(isMain ? "Hauptfoto" : "Als Hauptfoto", action: setMain)
                    .font(.caption)
                    .buttonStyle(.plain)
                    .disabled(isMain)
                Button(role: .destructive, action: remove) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct LibraryTextField: View {
    var title: LocalizedStringKey
    @Binding var text: String
    var values: [String]
    var onDelete: ((String) -> Void)?

    var body: some View {
        HStack {
            TextField(title, text: $text)
            if !values.isEmpty {
                Menu {
                    ForEach(values, id: \.self) { value in
                        Button(value) {
                            text = value
                        }
                    }
                    if let onDelete {
                        LibraryDeleteMenu(values: values, onDelete: onDelete)
                    }
                } label: {
                    Label("\(Text(title))-Bibliothek", systemImage: "chevron.down")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Vorhandenen Wert auswählen; freie Eingabe bleibt möglich.")
            }
        }
    }
}

/// Submenu at the end of a value list that takes single values off the list.
struct LibraryDeleteMenu: View {
    var values: [String]
    var onDelete: (String) -> Void

    var body: some View {
        Divider()
        Menu("Aus der Liste löschen") {
            ForEach(values, id: \.self) { value in
                Button(value, role: .destructive) {
                    onDelete(value)
                }
            }
        }
    }
}

/// Turns dropped items into local image files: Finder files are used where
/// they are, image data from Photos or a browser is first copied into a
/// private temporary folder that `removeTemporaryFiles()` deletes again.
@MainActor
final class DroppedPhotoLoader {
    static let acceptedTypes: [UTType] = [.fileURL, .image]

    struct Result: Sendable {
        var urls: [URL]
        var skippedCount: Int
    }

    let temporaryDirectory: URL

    init(fileManager: FileManager = .default) {
        temporaryDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("KeyboardManagerDrop-\(UUID().uuidString)", isDirectory: true)
    }

    func load(_ providers: [NSItemProvider]) async -> Result {
        var urls: [URL] = []
        var skipped = 0
        for provider in providers {
            if let url = await localImageURL(from: provider) {
                urls.append(url)
            } else {
                skipped += 1
            }
        }
        return Result(urls: urls, skippedCount: skipped)
    }

    func removeTemporaryFiles() {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    private func localImageURL(from provider: NSItemProvider) async -> URL? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
           let url = await fileURL(from: provider) {
            return Self.isImageFile(url) ? url : nil
        }
        guard let typeIdentifier = provider.registeredTypeIdentifiers.first(where: {
            UTType($0)?.conforms(to: .image) == true
        }) else {
            return nil
        }
        return await copiedImageFile(from: provider, typeIdentifier: typeIdentifier)
    }

    private func fileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                let url = data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                continuation.resume(returning: url?.isFileURL == true ? url : nil)
            }
        }
    }

    /// The system deletes the provided file when the callback returns, so it
    /// is copied while still inside the callback.
    private func copiedImageFile(from provider: NSItemProvider, typeIdentifier: String) async -> URL? {
        let directory = temporaryDirectory
        let fallbackName = provider.suggestedName ?? L10n.text("Abgelegtes Foto")
        return await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
                guard let url else {
                    continuation.resume(returning: nil)
                    return
                }
                do {
                    let fileManager = FileManager.default
                    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                    let ext = url.pathExtension.isEmpty
                        ? (UTType(typeIdentifier)?.preferredFilenameExtension ?? "img")
                        : url.pathExtension
                    let baseName = url.deletingPathExtension().lastPathComponent
                    let name = (baseName.isEmpty ? fallbackName : baseName) + "." + ext
                    let target = directory
                        .appendingPathComponent(UUID().uuidString, isDirectory: true)
                        .appendingPathComponent(name)
                    try fileManager.createDirectory(
                        at: target.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try fileManager.copyItem(at: url, to: target)
                    continuation.resume(returning: target)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    nonisolated static func isImageFile(_ url: URL) -> Bool {
        if let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType {
            return type.conforms(to: .image)
        }
        return UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }
}
