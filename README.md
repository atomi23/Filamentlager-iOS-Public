# Filamentlager für iPhone (SwiftUI)

Native iOS-App ab iOS 16. Mehrere HTTPS-Lager-Server speichern, testen oder wechseln. Bestand, Druckerplätze, Träger und Refill-Packungen werden direkt gelesen. Der Server bleibt die zentrale Datenquelle. Ein Serverwechsel löscht den vorherigen Scan und das sichtbare Lager; IDs sind nicht serverübergreifend.

- NFC: Standard-NDEF-URL/Text lesen. Eigene NFC-Aufkleber werden nur bei bestätigtem aktiven Träger, exakt passender Server-URL, expliziter Einzelfreigabe und lesbarem, leerem NDEF-Inhalt beschrieben. Original-Bambu-Tags, fremde Daten und unlesbare Tags werden nicht umgeschrieben. Refills nutzen QR.
- Kamera: Barcode und QR via VisionKit (unterstütztes iPhone erforderlich).
- Foto: Vision-OCR lokal auf dem iPhone; Labeldaten und exakte Katalogvorschläge prüfen. Fotos werden nicht hochgeladen.
- WonderMaker-Kopfzuordnung und Freigabe direkt in der App, nur nach physischer Bestätigung. Der zentrale manuelle Serverstand wird gespeichert und erneut gelesen. Bei unklarer Antwort bleibt genau derselbe Vorgang pro Server gespeichert. Keine Druckerbefehle und keine automatische Verbrauchsbuchung. Neue Artikel, Refills und Träger weiterhin in der vorhandenen Weboberfläche.
- Die Netzwerkverbindung benötigt vertrauenswürdiges HTTPS; keine Zertifikatsprüfung umgehen.

## Build
GitHub Actions → **Filamentlager iOS – unsigned IPA** → Run workflow. Der manuelle Workflow erzeugt ein einziges Artefakt mit IPA und SHA256-Prüfsumme; Aufbewahrung ein Tag. Kein automatischer Build bei Push.

Lokal macOS: `python3 scripts/generate_project.py --check`, `python3 scripts/validate.py`, `swift test`, anschließend Xcode-Projekt öffnen. Die IPA ist bewusst unsigniert. Für Installation und CoreNFC muss sie mit einem passenden iOS-Provisioning-Profil und der NFC-Entitlement (`TAG`) signiert werden. Die originale Entitlements-Datei liegt unter App. Hardware-NFC, Kamera und reale LAN-Verbindung müssen nach dem Signieren auf dem iPhone geprüft werden; der Build ist kein Hardwaretest.

## Einrichtungs-QR
Im Filament Manager den Einrichtungs-QR anzeigen, dann in der iPhone-App unter **Server → Einrichtungs-QR vom Filament Manager scannen**. Die App prüft die exakt vier JSON-Felder, zeigt Name und kanonische HTTPS-Adresse und verbindet sich erst nach **Server speichern und verbinden**. Alternativ denselben JSON-Text einfügen. Jede Serveridentität bleibt getrennt; der Wechsel löscht sichtbare alte Scans und Bestände, aber nie noch offene Zuordnungsvorgänge.

Kompatibles Format (QR-Text/NDEF-Text, keine URL):

```json
{"type":"filamentlager-server","version":1,"origin":"https://filament.example.lan","name":"Filamentlager"}
```

Keine Zugangsdaten, Tokens, Pfade, Query-Parameter oder Fragmente in Version 1. Das Verfahren ist Profileinrichtung, keine Benutzeranmeldung.

Die oeffentliche Build-Variante startet ohne vorkonfigurierten Server. Bundle-ID: `org.filamentlager.mobile`. Im Setup den eigenen Server per QR oder HTTPS-Adresse hinzufuegen.
