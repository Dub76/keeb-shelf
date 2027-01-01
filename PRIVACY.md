# Datenschutz

Keeb Shelf speichert die Sammlung, Fotos, Sicherungen und Migrationsberichte standardmäßig lokal im eigenen Application-Support-Verzeichnis. In den Einstellungen lässt sich stattdessen ein eigener Datenordner wählen, zum Beispiel in iCloud Drive; dann synchronisiert iCloud die Daten. Die App schreibt weder in die V1-Datenbank noch in V1-Fotoordner.

GPS-Standortdaten in Fotos werden beim Import entfernt, ohne das Bild neu zu komprimieren, soweit das Bildformat dies erlaubt; sonst wird das Bild ohne Metadaten neu gespeichert. Auch ZIP-Backups enthalten keine Standortdaten, selbst wenn ältere Fotos sie lokal noch tragen. Die Ausrichtung und übrige Kameradaten bleiben erhalten.

Automatische Backups liegen unter `Backups/Automatic/` im Datenordner. Sie verlassen den Mac nur, wenn der Datenordner oder der optionale zweite Speicherort für Backups in einem Cloud-Ordner oder auf einem externen Laufwerk liegt.

Eine Netzwerkverbindung erfolgt ausschließlich für sichtbare Funktionen:

- Beim bestätigten Übernehmen externer, bereits importierter Bildadressen ruft die App ausschließlich die im Dialog genannten HTTPS-Hosts ab. Cookies und persistenter Netzwerkcache werden dafür nicht verwendet.
- Beim Öffnen eines vom Nutzer ausgewählten HTTPS-Links übergibt die App die Adresse an den Standardbrowser.
- Beim Start, höchstens einmal täglich, fragt die App den öffentlichen GitHub-Endpunkt des Keeb-Shelf-Repositories nach dem neuesten stabilen Release ab. Dabei werden nur die feste Kennung `KeyboardManager/1` und die Systemsprache übertragen, keine Versionsnummer und keine Sammlungs-, Geräte- oder Nutzerdaten. Die Prüfung hat ein kurzes Zeitlimit und eine nicht erreichbare Updatequelle beeinträchtigt die restliche App nicht.
- Erst nach dem ausdrücklichen Klick auf „Jetzt laden“ lädt die App das veröffentlichte DMG sowie dessen SHA-256-Datei. Beim Laden des DMG sendet macOS App-Name, Build-Nummer, Systemversion und Systemsprache mit. Das DMG wird nur geöffnet, wenn seine lokale Prüfsumme exakt mit der veröffentlichten Prüfsumme übereinstimmt. Der geprüfte Installer wird im Ordner `Downloads/Keeb Shelf Updates` abgelegt.

Es gibt keine Telemetrie und kein Nutzerkonto.
