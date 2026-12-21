# DieselDusel

DieselDusel ist ein lokales Android-Fahrtenbuch für Tankstopps. Die Übersicht zeigt den letzten Tankstopp, den Verbrauchsverlauf sowie Kosten und Strecke. Im Fahrtenbuch lassen sich Datum, Kilometerstand, Kosten und Notizen durchsuchen. Die Statistik bietet Gesamt-, Monats- und Jahreswerte.

## Bestehendes Fahrtenbuch behalten

Bei einem Update bleiben die Android-App-ID `de.logge.dieseldusel`, die Datei `dieseldusel.db` und das SQLite-Schema v4 gleich. Die App öffnet den Bestand direkt. Ältere Datenbanken erhalten bei Bedarf die Bordcomputer-Spalte und den Datumsindex. Die IDs und damit die Zuordnung der gespeicherten Fotos bleiben erhalten.

Für ein Update der Hauptversion muss die APK zum bisherigen Signaturschlüssel passen. Die bisherige App installiert lassen. Ein erneuter Import ist beim Update nicht nötig. Vor einem Gerätewechsel die Daten in den Einstellungen sichern. Die Backups enthalten keine Fotos, Zugangsdaten oder Einstellungen.

Die **DieselDusel Vorschau** hat die eigene App-ID `de.logge.dieseldusel.preview`. Sie startet mit einem eigenen, leeren Fahrtenbuch. Mit *Daten & Backup öffnen* und *Daten importieren* lässt sich eine Sicherung einlesen. Änderungen in der Vorschau werden nicht in die Hauptversion übertragen. Die Vorschau sucht nicht nach Updates der Hauptversion.

## Import und Sicherungen

- Vor dem Schreiben zeigt die App an, wie viele Zeilen neu, vorhanden oder ungültig sind. Abbrechen verändert nichts.
- CSV und TXT in UTF-8, XLS, XLSX und DieselDusel-JSON werden unterstützt. Dezimalpunkt und Dezimalkomma werden beim Import verstanden. Die Spalte `Verbrauch` der [alten Vorlage](assets/vorlage_fahrtenbuch.csv) enthält den berechneten Wert. Für einen abgelesenen Wert heißt die Spalte `Verbrauch Bordcomputer`.
- Der Abgleich vergleicht alle acht Fahrtenbuchfelder und die Anzahl gleicher Zeilen. Steht ein Eintrag zweimal in der Datei und einmal im Fahrtenbuch, ergänzt die App genau eine Kopie. Gleicher Tag und Kilometerstand mit abweichenden Angaben werden in der Vorschau gemeldet und als separate Einträge behandelt.
- Der Import gleicht den Bestand in einer SQLite-Transaktion erneut ab und ergänzt nur fehlende Zeilen. Bei einem Schreibfehler wird der gesamte Import zurückgerollt. Vorhandene Datensätze und Fotos bleiben unverändert.
- CSV enthält alle fachlichen Werte. JSON speichert zusätzlich die lokalen IDs und vorhandenen Erstellungszeiten. Beim Import vergibt SQLite neue IDs, damit bestehende Fotos ihren bisherigen Einträgen zugeordnet bleiben.

Der aktuelle CSV-Export hat diese Kopfzeile.

```text
Datum;Gesamt-km;Trip-km;Liter;Kosten;EUR/Liter;Verbrauch Bordcomputer;Notiz
```

## Erfassung und Statistik

Bei der Erfassung reichen zwei Angaben aus Menge, Betrag und Literpreis. Die dritte wird berechnet und kann von Hand geändert werden. Beim Bearbeiten bleiben nicht geänderte Felder mit ihrer gespeicherten Genauigkeit erhalten.

Für die manuelle Erfassung ist kein Konto erforderlich. Beim Fotoscan werden die ausgewählten Bilder als verkleinerte Kopien ohne EXIF-Metadaten an OpenRouter und das konfigurierte Modell geschickt. Cockpit und Tankbeleg können einzeln oder in beliebiger Reihenfolge erfasst werden. Vor dem Speichern lässt sich das Ergebnis korrigieren. Die optionale lokale Fotoablage behält das erste Bild am Eintrag.

Explizite Nullen in alten Einträgen bleiben erhalten. Für die Auswertung müssen Strecke, Kosten und Liter positiv sein. Ein fehlender Einzelpreis ist unproblematisch, da der Durchschnittspreis aus Gesamtkosten und Gesamtmenge berechnet wird. Der Verbrauch entspricht der Summe der Liter geteilt durch die Summe der Trip-Kilometer mal 100. Bordcomputerwerte werden nur bei positiver Ablesung nach Strecke gewichtet. Über den Filter *Ohne Statistik* lassen sich unvollständige Einträge finden.

## Entwicklung

Benötigt werden Flutter 3.41 oder neuer, Android SDK 36 und Android NDK `28.2.13676358`.

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug --target-platform android-arm64
```

Der Debug-Build verwendet die App-ID der Hauptversion und eine Entwicklungssignatur. Für einen parallelen Test auf einem ARM64-Gerät die separate Vorschau bauen.

```bash
ORG_GRADLE_PROJECT_standalonePreview=true flutter build apk --profile --split-per-abi --target-platform android-arm64
```

Die Vorschau liegt unter `build/app/outputs/flutter-apk/app-arm64-v8a-profile.apk`. Die Option `standalonePreview` deaktiviert das Android-Debugging für die Weitergabe eines lokalen Testbuilds. Der reguläre Release-Build benötigt weiterhin die bestehende Release-Signatur.

## Code und Tests

`MainShell` aktualisiert alle Ansichten mit einem gemeinsamen `Logbook`. `FuelLogRepository` koordiniert SQLite und Scan-Fotos. `ImportService` liest die Dateien, `ImportPlan` ermittelt die fehlenden Einträge. `FuelEntry` und `ScanSession` kapseln Eingaberegeln und die Übernahme der Scanergebnisse.

Die Tests verwenden synthetische Einträge und getrennte Testdatenbanken. Sie prüfen unter anderem das Öffnen der Datenbankversionen 1 bis 4, parallele Importe, Rollback, CSV- und JSON-Rundläufe, Feldgenauigkeit, die Fotozuordnung und das Layout auf kleinen Displays. Tests des KI-Scans simulieren die Antworten des Anbieters.
