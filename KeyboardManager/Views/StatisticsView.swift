import SwiftUI

/// Key figures of the keyboards, keycap sets and switches: headline numbers as
/// tiles and one ranked bar list per property. Every bar shows its count as text, so no
/// information depends on color or on reading the bar length.
struct StatisticsView: View {
    @Bindable var store: InventoryStore

    var body: some View {
        let statistics = store.statistics
        let hasBoards = !store.snapshot.boards.isEmpty
        let hasKeycapSets = !store.snapshot.keycapSets.isEmpty
        let hasSwitches = !store.snapshot.switchSets.isEmpty
        Group {
            if !hasBoards && !hasKeycapSets && !hasSwitches {
                ContentUnavailableView(
                    "Noch keine Keyboards",
                    systemImage: "chart.bar",
                    description: Text("Sobald Keyboards, Keycap-Sets oder Switches erfasst sind, erscheinen hier die Kennzahlen.")
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if [hasBoards, hasKeycapSets, hasSwitches].count(where: { $0 }) > 1 {
                            tile(
                                "Sammlungswert",
                                BoardValueFormat.displayPrice(statistics.collectionValue),
                                detail: L10n.text("Keyboards, Keycap-Sets und Switches")
                            )
                        }
                        Text("Wert und Auswertungen zählen Vorhandenes und Bestelltes. Verkauftes und die Wunschliste erscheinen nur beim Status. Bei Keycap-Sets zählt der Preis als Gesamtpreis; fehlt er, zählt die Summe der Kit-Preise. Switches zählen mit Preis je 10 Stück mal Gesamtbestand.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if hasBoards {
                            section(
                                "Keyboards",
                                statistics.boards,
                                countTitle: "Keyboards in der Sammlung",
                                average: statistics.boards.averagePrice
                            ) {
                                breakdown("Status", statistics.boardsByStatus)
                                breakdown("Hersteller", statistics.boardsByManufacturer)
                                breakdown("Format", statistics.boardsByFormat)
                                breakdown("Farbe", statistics.boardsByColor)
                                breakdown("Gewicht-Material", statistics.boardsByWeightMaterial)
                            }
                        }
                        if hasKeycapSets {
                            section(
                                "Keycap-Sets",
                                statistics.keycapSets,
                                countTitle: "Keycap-Sets in der Sammlung",
                                average: statistics.keycapSets.averagePrice
                            ) {
                                breakdown("Status", statistics.keycapSetsByStatus)
                                breakdown("Hersteller", statistics.keycapSetsByManufacturer)
                                breakdown("Profil", statistics.keycapSetsByProfile)
                                breakdown("Material", statistics.keycapSetsByMaterial)
                                breakdown("Beschriftung", statistics.keycapSetsByLegendMethod)
                            }
                        }
                        if hasSwitches {
                            section(
                                "Switches",
                                statistics.switchSets,
                                countTitle: "Switch-Sets in der Sammlung",
                                countDetail: L10n.text("%lld Stück", arguments: statistics.switchQuantity),
                                averageTitle: "Durchschnitt je 10 Stück",
                                average: statistics.averageSwitchPricePerTen
                            ) {
                                breakdown("Status", statistics.switchSetsByStatus)
                                breakdown("Typ", statistics.switchSetsByType)
                                breakdown("Werkseitig geschmiert", statistics.switchSetsByFactoryLube)
                            }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .accessibilityIdentifier("statistics")
    }

    @ViewBuilder
    private func section(
        _ title: LocalizedStringKey,
        _ totals: InventoryStatistics.Totals,
        countTitle: LocalizedStringKey,
        countDetail: String? = nil,
        averageTitle: LocalizedStringKey = "Durchschnittspreis",
        average: Decimal?,
        @ViewBuilder breakdowns: () -> some View
    ) -> some View {
        Text(title)
            .font(.title2.bold())
            .accessibilityAddTraits(.isHeader)
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 180), spacing: 16)],
            alignment: .leading,
            spacing: 16
        ) {
            tile(
                "Wert",
                BoardValueFormat.displayPrice(totals.value),
                detail: totals.unpricedCount > 0
                    ? L10n.text("%lld ohne Preis", arguments: totals.unpricedCount)
                    : nil
            )
            tile(countTitle, totals.count.formatted(), detail: countDetail)
            tile(
                averageTitle,
                average.map { BoardValueFormat.displayPrice($0) } ?? "–"
            )
        }
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 300), spacing: 16, alignment: .top)],
            alignment: .leading,
            spacing: 16,
            content: breakdowns
        )
    }

    private func tile(_ title: LocalizedStringKey, _ value: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.title, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(detail ?? " ")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    private func breakdown(_ title: LocalizedStringKey, _ buckets: [InventoryStatistics.Bucket]) -> some View {
        let maximum = max(buckets.map(\.count).max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            if buckets.isEmpty {
                Text("Keine Daten")
                    .foregroundStyle(.secondary)
            }
            ForEach(buckets) { bucket in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(bucket.label)
                            .lineLimit(1)
                        Spacer()
                        Text(bucket.count, format: .number)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    GeometryReader { geometry in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.accentColor)
                            .frame(
                                width: max(6, geometry.size.width * Double(bucket.count) / Double(maximum)),
                                height: 6
                            )
                    }
                    .frame(height: 6)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(bucket.label): \(bucket.count)")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }
}
