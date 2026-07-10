# DieselDusel

DieselDusel ist ein lokales Android-Fahrtenbuch für Tankkosten, gefahrene Kilometer und den realen Kraftstoffverbrauch. Tankstopps können manuell oder per KI-gestütztem Foto-Scan erfasst werden.

## Funktionen

- Dashboard mit gewichteten Verbrauchs-, Kosten- und Streckenwerten
- Durchsuchbares Fahrtenbuch mit Detailbearbeitung und sicherem Löschen
- Gesamt-, Monats- und Jahresauswertungen
- Dreistufiger Scan für Armaturenbrett und Kassenbeleg
- Deutsches Zahlenformat mit automatischer Berechnung von Liter, Kosten oder Literpreis
- CSV-/Excel-/JSON-Import sowie CSV- und JSON-Datenbackups
- Optionale lokale Speicherung der Scan-Fotos
- In-App-Updateprüfung für GitHub-Releases

## Aufbau

```text
lib/
├── models/      Domänenmodelle und gewichtete Statistikberechnungen
├── screens/     Material-3-Oberflächen und App-Flows
├── services/    SQLite, Import, Bilder, KI-Scan und Updates
├── theme/       Farben, Typografie, Abstände und Komponenten-Themes
├── utils/       Strikte Datums- und Zahlenkonvertierung
└── widgets/     Wiederverwendbare Karten, Zustände und Datenzeilen
```

`FuelLogRepository` koordiniert Datenbankeinträge und zugehörige Bilder. Importe werden atomar gespeichert; ungültige Zeilen werden mit einem Grund abgewiesen. Statistiken verwenden strecken- beziehungsweise mengengewichtete Werte.

## Lokale Entwicklung

Voraussetzungen:

- Flutter 3.41 oder neuer
- Android SDK 36
- Android NDK `28.2.13676358`

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

Die OpenRouter-Konfiguration ist optional. Ohne API-Key bleibt die manuelle Erfassung vollständig nutzbar. Für einen Scan wird das ausgewählte Foto an den konfigurierten KI-Anbieter übertragen; die dauerhafte lokale Bildspeicherung ist separat abschaltbar. JSON-Backups lassen sich wieder importieren und enthalten alle Fahrtenbuchwerte, aber bewusst keine Scan-Fotos.

## Qualität

Die Tests decken unter anderem strikte deutsche/englische Zahlenformate, Datumsvalidierung, gewichtete Kennzahlen, CSV-Roundtrips, atomare Datenoperationen, Bildbereinigung, KI-Timeouts und responsive Formlayouts bei 200 % Textgröße ab.
