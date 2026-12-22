# Google Drive einrichten

Damit sich Nutzer bei Google anmelden können, muss die App einmalig bei Google registriert werden. Das kostet nichts und dauert etwa 15 Minuten. Es entstehen keine geheimen Schlüssel für die App.

Google verlangt für die Konsole die Bestätigung in zwei Schritten im Google-Konto. Beim ersten Öffnen sind außerdem die Nutzungsbedingungen von Google Cloud anzunehmen.

## 1. Projekt anlegen

1. <https://console.cloud.google.com/projectcreate> öffnen, als Name `DieselDusel` eintragen und **Erstellen** wählen.
2. Oben prüfen, dass das neue Projekt ausgewählt ist. Alle weiteren Schritte gelten für dieses Projekt.
3. <https://console.cloud.google.com/apis/library/drive.googleapis.com> öffnen und die **Google Drive API** aktivieren.

## 2. Anmeldung beschreiben

1. <https://console.cloud.google.com/auth/overview> öffnen und **Get started** wählen.
2. App-Name `DieselDusel` und eine Support-E-Mail eintragen. Nutzer können diese Adresse sehen.
3. Bei **Audience** `External` wählen, eine Kontaktadresse eintragen, den Bedingungen zustimmen und erstellen.
4. Unter **Data Access → Add or remove scopes** nur diesen Bereich hinzufügen und speichern:

   ```text
   https://www.googleapis.com/auth/drive.file
   ```

   Damit sieht die App nur Dateien, die sie selbst angelegt hat.

## 3. Handy-App registrieren

Unter **Clients → Create client** den Typ `Android` wählen:

- Package name: `de.logge.dieseldusel`
- SHA-1 der Release-Signatur: `33:D6:4B:0C:80:1E:96:5A:9F:FC:ED:DD:5D:CC:C9:84:2A:8E:87:52`

Die Client-ID wird in der App nicht gebraucht, Google erkennt sie an Paketname und Signatur. Selbst signierte Builds brauchen einen eigenen Client mit ihrem Fingerabdruck.

## 4. Web-App registrieren

Unter **Clients → Create client** den Typ `Web application` wählen und bei **Authorized JavaScript origins** die Adresse der Web-App eintragen, zum Beispiel `https://dieseldusel.example.com`, ohne Schrägstrich am Ende. Redirect-URIs bleiben leer.

Die angezeigte **Client ID** (endet auf `.apps.googleusercontent.com`) ist öffentlich. Sie kommt in Dokploy unter **Environment** als `GOOGLE_WEB_CLIENT_ID` hinein, danach neu deployen. Das Client Secret wird nicht gebraucht. Ohne die Variable bietet die Web-App Google Drive nicht an.

## 5. Veröffentlichen

1. Unter **Branding** die Startseite `https://<deine-adresse>/` und die Datenschutzerklärung `https://<deine-adresse>/datenschutz.html` eintragen und speichern. Ohne diese Angaben sperrt Google die Veröffentlichung. Den Text in `web/datenschutz.html` vorher auf den eigenen Betrieb anpassen.
2. Unter **Audience → Publish app** den Status auf **In production** stellen. Im Status **Testing** enden Anmeldungen nach sieben Tagen, und nur eingetragene Testnutzer kommen hinein.

Für `drive.file` ist keine Prüfung durch Google Pflicht. Ohne bestätigtes Branding zeigt Google beim Anmelden statt Name und Logo nur die Domain an.

Neue Einträge greifen laut Google nach fünf Minuten bis zu einigen Stunden.

## Danach prüfen

1. Auf dem Handy unter **Mehr → Remote-Backup → Google Drive** anmelden und sichern.
2. In der Web-App dasselbe Konto wählen. Sie sollte das Backup des Handys finden, weil beide Clients zum selben Projekt gehören.
