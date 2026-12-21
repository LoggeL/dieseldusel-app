# DieselDusel

DieselDusel ist ein lokales Android-Fahrtenbuch für Tankstopps. In der Übersicht lässt sich zwischen Verbrauch, Literpreis und Kosten pro 100 km wechseln. Der Verlauf kombiniert Textsuche, Jahr, Einträge mit Fotos und unvollständige Einträge. Die Statistik bietet Gesamt-, Monats- und Jahreswerte.

## Bestehendes Fahrtenbuch behalten

Bei einem Update bleiben die Android-App-ID `de.logge.dieseldusel`, die Datei `dieseldusel.db` und das SQLite-Schema v4 gleich. Die App öffnet den Bestand direkt. Ältere Datenbanken erhalten bei Bedarf die Bordcomputer-Spalte und den Datumsindex. Die IDs und damit die Zuordnung der gespeicherten Fotos bleiben erhalten.

Für ein Update der Hauptversion muss die APK zum bisherigen Signaturschlüssel passen. Die bisherige App installiert lassen. Ein erneuter Import ist beim Update nicht nötig. Vor einem Gerätewechsel ein ZIP-Backup erstellen und es außerhalb des alten Geräts sichern. Eine Deinstallation entfernt die privaten App-Daten samt Fotos.

Die **DieselDusel Vorschau** hat die eigene App-ID `de.logge.dieseldusel.preview`. Sie startet bei der ersten Installation mit einem eigenen, leeren Fahrtenbuch. Änderungen werden nicht automatisch in die Hauptversion übertragen. Die Vorschau sucht nicht nach Updates der Hauptversion.

## Fotos und ZIP-Backup

1. **Scannen** öffnet das Formular mit Cockpit und Beleg. Für jedes Foto Kamera oder Galerie auswählen. Mit **Neue Fotos lokal behalten** werden die ausgewählten Dateien beim Speichern des Tankstopps in das private App-Verzeichnis kopiert. Ohne gespeicherte Präferenz ist diese Option aktiv. Eine frühere Wahl bleibt erhalten. Der Standard lässt sich unter **Mehr → Scan-Fotos behalten** ändern.
2. Unter **Verlauf → Mit Fotos** öffnet ein Tipp aufs Vorschaubild die Galerie. Wischen wechselt das Bild, Doppeltippen vergrößert es. Über den Stift im Tankstopp kannst du fehlende Fotos ergänzen. Ein bereits gespeichertes Bild bleibt dabei erhalten, auch das einzelne Scan-Foto aus älteren Versionen.
3. **Mehr → ZIP-Backup erstellen** öffnet die Android-Dateiauswahl. Einen privaten Speicherort wählen. Das unverschlüsselte ZIP enthält das Fahrtenbuch und alle zugeordneten Originalfotos samt etwaiger Metadaten. API-Key, Profil und Einstellungen bleiben auf dem Gerät. Die App merkt sich den Zeitpunkt des letzten erfolgreichen Exports.
4. **Mehr → Backup einspielen** prüft die Sicherung und zeigt fehlende Einträge, neue Fotos sowie Konflikte. Erst nach Bestätigung ergänzt die App die Daten. Fotos lassen sich auch nach einem CSV-Import an vorhandene Tankstopps anfügen. Abweichende Bilder derselben Art werden gemeldet und übersprungen.

ZIP v1 enthält `manifest.json`, `manifest.sha256` und die Fotos unter `photos/<id>/`. Die App prüft die Dateinamen, Größen und Prüfsummen. Das Format unterstützt unkomprimierte ZIPs unter 4 GiB mit einem Manifest bis 16 MiB. Für den Export oder das Einspielen wird temporär zusätzlicher Gerätespeicher benötigt. Für die Wiederherstellung das von DieselDusel erzeugte ZIP unverändert verwenden.

## Tabellen und JSON

- Unter **Mehr → Daten importieren** zeigt die App vor dem Schreiben an, wie viele Zeilen neu, vorhanden oder ungültig sind. Abbrechen verändert nichts.
- CSV und TXT in UTF-8, XLS, XLSX und DieselDusel-JSON werden unterstützt. Dezimalpunkt und Dezimalkomma werden beim Import verstanden. Die Spalte `Verbrauch` der [alten Vorlage](assets/vorlage_fahrtenbuch.csv) enthält den berechneten Wert. Für einen abgelesenen Wert heißt die Spalte `Verbrauch Bordcomputer`.
- Der Abgleich vergleicht alle acht Fahrtenbuchfelder und die Anzahl gleicher Zeilen. Steht ein Eintrag zweimal in der Datei und einmal im Fahrtenbuch, ergänzt die App genau eine Kopie. Gleicher Tag und Kilometerstand mit abweichenden Angaben werden in der Vorschau gemeldet und als separate Einträge behandelt.
- Der Import gleicht den Bestand in einer SQLite-Transaktion erneut ab und ergänzt nur fehlende Zeilen. Bei einem Schreibfehler wird der gesamte Import zurückgerollt. Vorhandene Datensätze und Fotos bleiben unverändert.
- **Daten exportieren** speichert CSV oder JSON ohne Fotos. CSV enthält alle fachlichen Werte. JSON speichert zusätzlich die lokalen IDs und vorhandenen Erstellungszeiten. Beim Import vergibt SQLite neue IDs, damit bestehende Fotos ihren bisherigen Einträgen zugeordnet bleiben.

Der aktuelle CSV-Export hat diese Kopfzeile.

```text
Datum;Gesamt-km;Trip-km;Liter;Kosten;EUR/Liter;Verbrauch Bordcomputer;Notiz
```

## Erfassung und Statistik

Bei der Erfassung reichen zwei Angaben aus Menge, Betrag und Literpreis. Die dritte wird berechnet und kann von Hand geändert werden. Beim Bearbeiten bleiben nicht geänderte Felder mit ihrer gespeicherten Genauigkeit erhalten.

Die manuelle Eingabe und das Anhängen von Bildern funktionieren offline. Die optionale Erkennung verwendet den Zugang unter **Mehr → Scan & Profil**. Bei aktivierter Erkennung werden die ausgewählten Bilder als verkleinerte Kopien ohne EXIF-Metadaten an OpenRouter und das konfigurierte Modell geschickt. Während der Erkennung kannst du weitere Fotos hinzufügen oder Felder korrigieren. Bei einem Fehler bleiben die ausgewählten Fotos im Entwurf. Mit **Selbst eintragen** werden noch ausstehende Antworten ignoriert.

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

`MainShell` aktualisiert alle Ansichten mit einem gemeinsamen `Logbook`. `FuelLogRepository` koordiniert SQLite und Scan-Fotos. `ImportService` liest die Dateien, `ImportPlan` ermittelt die fehlenden Einträge. `FullBackup` erstellt und prüft das Fotoarchiv, `BackupExport` übernimmt die Übergabe an Android. `FuelEntry` und `ScanSession` kapseln Eingaberegeln und die Übernahme der Scanergebnisse.

Die Tests verwenden synthetische Einträge und getrennte Testdatenbanken. Sie prüfen unter anderem das Öffnen der Datenbankversionen 1 bis 4, parallele Importe, Rollback, CSV-, JSON- und ZIP-Rundläufe, Feldgenauigkeit, die Fotozuordnung und das Layout auf kleinen Displays. Tests des KI-Scans simulieren die Antworten des Anbieters.
