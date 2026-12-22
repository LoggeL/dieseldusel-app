# DieselDusel

DieselDusel ist ein Android-Fahrtenbuch für Tankstopps. Das **Cockpit** zeigt die letzte Füllung als Tankanzeige im Vergleich zum eigenen Schnitt, der **Verlauf** ordnet alle Stopps nach Monaten, die **Statistik** vergleicht Zeiträume und nennt Bestwerte. Der Knopf in der Mitte öffnet die Erfassung, per Foto oder von Hand.

## Umzug aus älteren Versionen

Bei einem Update bleiben App-ID `de.logge.dieseldusel`, Datenbankdatei `dieseldusel.db`, SQLite-Schema v4, Eintrags-IDs, Fotos und Einstellungen gleich. Beim ersten Start von Version 3 liest `LegacyMigration` alle Zeilen, legt die geprüfte Kopie `dieseldusel_vor_v3.db` daneben ab, öffnet das Fahrtenbuch und vergleicht Zeile für Zeile. Danach zeigt die App, wie viele Tankstopps und Fotos übernommen wurden. Datenbanken der Versionen 1 bis 3 erhalten dabei die fehlende Bordcomputer-Spalte und den Datumsindex.

Für ein Update muss die APK mit dem bisherigen Schlüssel signiert sein. Die alte App nicht deinstallieren, das würde die Daten entfernen.

Ab Version 3 meldet das Cockpit neue Versionen mit einer Karte. Der Download läuft weiter, während die App benutzt wird, und wird nach einem Abbruch fortgesetzt. Installiert wird nur eine Datei, deren SHA-256-Prüfsumme mit der Angabe von GitHub übereinstimmt. Beim ersten Mal fragt Android nach der Erlaubnis. Danach kommen Updates ab Android 12 ohne diese Rückfrage aus, Google Play Protect kann sich aber weiterhin melden.

Ein Release entsteht aus einem Tag: Version in `pubspec.yaml` erhöhen, Abschnitt in `CHANGELOG.md` ergänzen, Tag `v<Version>` pushen. Der Build bricht ab, wenn Tag, Version und Neuerungen nicht zusammenpassen.

Auf einem neuen Handy lässt sich ein Fahrtenbuch im leeren Cockpit über **Aus Datei übernehmen** (ZIP, CSV, Excel, JSON) oder **Vom Server wiederherstellen** zurückholen.

Die **DieselDusel Vorschau** hat die eigene App-ID `de.logge.dieseldusel.preview` und ein eigenes, leeres Fahrtenbuch. Sie sucht nicht nach Updates.

## Remote-Backup

Unter **Mehr → Remote-Backup** verbindet sich die App mit Google Drive oder einem WebDAV-Speicher, zum Beispiel Nextcloud, Hetzner Storage Box, Synology oder Koofr. Nach jeder Änderung lädt sie einen verschlüsselten Stand hoch. Schlägt das fehl, holt sie es bei der nächsten Änderung oder beim nächsten Start nach. Eine Sicherung bei geschlossener App gibt es nicht.

- **Verschlüsselung:** Alle Inhalte werden auf dem Handy mit AES-256-GCM verschlüsselt. Der Schlüssel entsteht per Argon2id aus dem Backup-Passwort. Der Server sieht nur Dateigrößen, Zeitpunkte und zufällig wirkende Namen. Das Backup-Passwort wird nicht gespeichert und lässt sich nicht zurücksetzen.
- **Ablage:** `DieselDusel/vault.json` enthält die Schlüsselparameter, `blobs/` jedes Foto einmal, `snapshots/` die Stände. Die 20 neuesten Stände und der letzte jedes Monats bleiben erhalten. Fotos werden auf dem Server nie automatisch gelöscht, weil ältere Stände sie brauchen können.
- **Wiederherstellen:** Jeder Stand lässt sich vorab ansehen. Eingespielt werden nur fehlende Einträge und Fotos, Vorhandenes bleibt unverändert.
- **Zugang:** Nur HTTPS. HTTP ist ausschließlich im privaten Netz erlaubt und wird angezeigt. Server-Passwort und Schlüssel liegen im verschlüsselten Speicher des Geräts. Weiterleitungen werden abgelehnt, damit die Zugangsdaten nicht an fremde Server gehen.
- Ein leeres Fahrtenbuch wird nie automatisch gesichert.

### Google Drive

Die App legt in Google Drive den Ordner `DieselDusel` an und sieht nur Dateien, die sie selbst erstellt hat. Der Ordner darf umbenannt und verschoben werden.

- **Ohne eigenes Passwort** genügt die Google-Anmeldung zum Wiederherstellen. Der Schlüssel liegt dann als `unlock.json` neben dem Backup. Wer Zugriff auf das Google-Konto hat, kann es lesen, theoretisch auch Google.
- **Mit eigenem Passwort** gilt dieselbe Verschlüsselung wie auf dem eigenen Server. Vergessen lässt es sich nicht zurücksetzen.
- **Im Browser** gilt die Anmeldung etwa eine Stunde. Danach sichert die Web-App erst nach **Bei Google anmelden** weiter.

Die einmalige Registrierung bei Google beschreibt [docs/google-drive.md](docs/google-drive.md).

### Web-App und eigener Server mit Dokploy

`server/` enthält einen Container für beides: DieselDusel im Browser unter `/` und das Backup-Ziel (WebDAV) unter `/backup`.

1. In Dokploy einen Dienst vom Typ **Compose** mit diesem Repository anlegen, Compose-Pfad `server/docker-compose.yml`.
2. Für das Backup unter **Environment** `BACKUP_USER` und `BACKUP_PASSWORD` setzen. Ohne beide läuft nur die Web-App: ohne Anmeldung, gespeichert wird im Browser. Ein langes zufälliges Passwort liefert `openssl rand -hex 24`.
3. Unter **Domains** die gewünschte Adresse auf den Dienst `dieseldusel`, Port `8080`, mit HTTPS legen und deployen.
4. In der Handy-App **Mehr → Remote-Backup → Anderer WebDAV-Server** wählen und `https://<deine-adresse>/backup`, Benutzer und Passwort eintragen.
5. Die Adresse im Browser öffnen, **Aus Backup wiederherstellen** wählen und dieselben Zugangsdaten und das Backup-Passwort eingeben.

Der Server sieht nur verschlüsselte Dateien. Wer das Volume `backups` löscht, löscht alle Stände.

Die Web-App hält ihr eigenes Fahrtenbuch im Browser (SQLite und Fotos in IndexedDB) und sichert jede Änderung in denselben Tresor. Handy und Browser gleichen sich nicht von selbst ab: Neue Einträge des anderen Geräts kommen über **Remote-Backup → Gesicherte Stände → Ansehen** dazu. Das Einspielen ergänzt nur Fehlendes, geänderte oder gelöschte Einträge überträgt es nicht. Wer die Browserdaten löscht, holt das Fahrtenbuch vom Server zurück. Zugangsdaten liegen im Browser weniger geschützt als auf dem Handy, deshalb nur auf eigenen Geräten verbinden.

## Fotos und ZIP-Backup

1. Der mittlere Knopf öffnet die Erfassung mit Cockpit und Beleg. Für jedes Foto Kamera oder Galerie auswählen. Mit **Neue Fotos lokal behalten** werden die ausgewählten Dateien beim Speichern des Tankstopps in das private App-Verzeichnis kopiert. Ohne gespeicherte Präferenz ist diese Option aktiv. Eine frühere Wahl bleibt erhalten. Der Standard lässt sich unter **Mehr → Scan-Fotos behalten** ändern.
   Neue Fotos werden vorher optimiert: aufrecht gedreht, auf höchstens 2048 Pixel Kantenlänge verkleinert und als JPEG gespeichert, ohne Standort und Kameradaten. Fotos, die schon klein genug sind, bleiben unverändert, ebenso bereits gespeicherte und wiederhergestellte.
2. Unter **Verlauf → Mit Fotos** öffnet ein Tipp aufs Vorschaubild die Galerie. Wischen wechselt das Bild, Doppeltippen vergrößert es. Über den Stift im Tankstopp kannst du fehlende Fotos ergänzen. Ein bereits gespeichertes Bild bleibt dabei erhalten, auch das einzelne Scan-Foto aus älteren Versionen.
3. **Mehr → Dateien → ZIP-Backup erstellen** öffnet die Android-Dateiauswahl. Einen privaten Speicherort wählen. Das unverschlüsselte ZIP enthält das Fahrtenbuch und alle zugeordneten Fotos samt etwaiger Metadaten. API-Key, Profil und Einstellungen bleiben auf dem Gerät. Die App merkt sich den Zeitpunkt des letzten erfolgreichen Exports.
4. **Mehr → Dateien → Backup einspielen** prüft die Sicherung und zeigt fehlende Einträge, neue Fotos sowie Konflikte. Erst nach Bestätigung ergänzt die App die Daten. Fotos lassen sich auch nach einem CSV-Import an vorhandene Tankstopps anfügen. Abweichende Bilder derselben Art werden gemeldet und übersprungen.

ZIP v1 enthält `manifest.json`, `manifest.sha256` und die Fotos unter `photos/<id>/`. Die App prüft die Dateinamen, Größen und Prüfsummen. Das Format unterstützt unkomprimierte ZIPs unter 4 GiB mit einem Manifest bis 16 MiB. Für den Export oder das Einspielen wird temporär zusätzlicher Gerätespeicher benötigt. Für die Wiederherstellung das von DieselDusel erzeugte ZIP unverändert verwenden.

## Tabellen und JSON

- Unter **Mehr → Dateien → Daten importieren** zeigt die App vor dem Schreiben an, wie viele Zeilen neu, vorhanden oder ungültig sind. Abbrechen verändert nichts.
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
flutter run -d chrome
flutter build apk --debug --target-platform android-arm64
```

Der Debug-Build verwendet die App-ID der Hauptversion und eine Entwicklungssignatur. Für einen parallelen Test auf einem ARM64-Gerät die separate Vorschau bauen.

```bash
ORG_GRADLE_PROJECT_standalonePreview=true flutter build apk --profile --split-per-abi --target-platform android-arm64
```

Die Vorschau liegt unter `build/app/outputs/flutter-apk/app-arm64-v8a-profile.apk`. Die Option `standalonePreview` deaktiviert das Android-Debugging für die Weitergabe eines lokalen Testbuilds. Der reguläre Release-Build benötigt weiterhin die bestehende Release-Signatur.

## Code und Tests

`MainShell` aktualisiert alle Ansichten mit einem gemeinsamen `Logbook`. `LiquidTank` zeichnet die Flüssigkeit, `lib/widgets/motion.dart` enthält die Übergänge, beide beachten „Animationen entfernen“. `RemoteBackupService` verwaltet die verschlüsselten Sicherungen und nutzt zum Einspielen denselben geprüften Weg wie das ZIP. `FuelLogRepository` koordiniert SQLite und Scan-Fotos. `ImportService` liest die Dateien, `ImportPlan` ermittelt die fehlenden Einträge. `FullBackup` erstellt und prüft das Fotoarchiv, `BackupExport` übernimmt die Übergabe an Android. `FuelEntry` und `ScanSession` kapseln Eingaberegeln und die Übernahme der Scanergebnisse.

Die Tests verwenden synthetische Einträge und getrennte Testdatenbanken. Sie prüfen unter anderem das Öffnen der Datenbankversionen 1 bis 4, parallele Importe, Rollback, CSV-, JSON- und ZIP-Rundläufe, Feldgenauigkeit, die Fotozuordnung und das Layout auf kleinen Displays. Tests des KI-Scans simulieren die Antworten des Anbieters.
