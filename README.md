# Filamentlager für iPhone (SwiftUI)

Native iOS-App ab iOS 16. Mehrere HTTPS-Lager-Server speichern, testen oder wechseln. Bestand, Druckerplätze, Träger und Refill-Packungen werden direkt gelesen. Der Server bleibt die zentrale Datenquelle. Ein Serverwechsel löscht den vorherigen Scan und das sichtbare Lager; IDs sind nicht serverübergreifend.

- NFC: Standard-NDEF-URL/Text lesen. Eigene NFC-Aufkleber werden nur bei bestätigtem aktiven Träger, exakt passender Server-URL, expliziter Einzelfreigabe und lesbarem, leerem NDEF-Inhalt beschrieben. Original-Bambu-Tags, fremde Daten und unlesbare Tags werden nicht umgeschrieben. Refills nutzen QR.
- Kamera: Barcode und QR via VisionKit (unterstütztes iPhone erforderlich).
- Foto: Vision-OCR lokal auf dem iPhone; Labeldaten und exakte Katalogvorschläge prüfen. Fotos werden nicht hochgeladen.
- WonderMaker-Kopfzuordnung und Freigabe direkt in der App, nur nach physischer Bestätigung. Der zentrale manuelle Serverstand wird gespeichert und erneut gelesen. Bei unklarer Antwort bleibt genau derselbe Vorgang pro Server gespeichert. Keine Druckerbefehle und keine automatische Verbrauchsbuchung. Einzelner HC-Pilot und gemeinsame Produktdaten online auch nativ, neue Artikel und Refills weiterhin optional in der vorhandenen Weboberfläche.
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

## Native Offline-Synchronisierung (0.1.3)
Nach erfolgreicher Serververbindung werden Bestand, Druckerplätze, Träger und der mobile Bearbeitungsstand pro HTTPS-Server lokal gespeichert. Die mobile Bearbeitungsbasis enthält eine vom Server gelieferte stabile Server-ID, Rollenidentität und exakte alte Werte. Der Bestand bleibt bei WLAN-/Serverstörung sichtbar; sein Stand und offene Vorgänge werden angezeigt.

In **Bestand → Daten & Lagerort** können für ausdrücklich freigegebene, nicht geschützte Lagerrollen der Lagerort, eine Notiz und die Chargennummer geändert werden. Offline gespeicherte Änderungen sind sichtbar vorgemerkt. Sie werden bei aktivierter App und erneuter Erreichbarkeit mit exakt derselben Vorgangs-ID, derselben Server-/Rollenidentität sowie den alten Feldwerten am mobilen Endpunkt abgeglichen. Der Server entscheidet per CAS; Konflikte bleiben sichtbar, werden nicht automatisch überschrieben und erfordern Prüfung/Verwerfen. Eine unklare Antwort erzeugt keinen zweiten Vorgang. Es wird keine optimistische Änderung als verifiziert angezeigt. Lokale Bearbeitungsdaten liegen in der App-Sandbox, nicht in der Cloud. Ein Serverwechsel zeigt dessen getrennten Bestand, keine Übertragung aus fremden Servern.

Voraussetzung ist `GET /mobile/api/v1/state` Schema `mobile-inventory-edit-v1` und `POST /mobile/api/v1/edit` des zugehörigen Servers. Ohne zuvor erfolgreich verifizierten Bearbeitungsstand werden keine Offline-Änderungen erstellt. Die bestehenden Druckerkopf-/Träger- und NFC-Aktionen sind **nicht** Teil der Offline-Warteschlange; sie verlangen einen frischen bestätigten Online-Stand (maximal 45 s). Eigene NFC-Aufkleber dürfen nur mit der permanenten, vom Server bestätigten aktiven HC-URL beschrieben werden. Leere NFC-Tags und exakte Schreibkontrolle bleiben unterstützt; fremde Original-Tags bleiben geschützt.

Produktdaten wirken auf mehrere Rollen. Ein separater, bewusst bestätigter Online-Produkteditor ist für den gesonderten Produkt-CAS-Endpunkt vorbereitet. Gewicht, Verbrauch, Produktdaten sowie initiale physische HC-Ausgabe/Aktivierung werden in diesem Stand nicht offline geändert. Die App enthält bereits den nativen Online-Produkteditor und die einzelne HC-Ersteinrichtung; diese erfordern noch die tatsächliche CI-/Geräteprüfung. Neue Artikel und vollständige Refill-Übernahmen bleiben als manuell gewählte Browseroption verfügbar.

### Native Online-Produkt- und HC-Ersteinrichtung
Gemeinsame Produktdaten (Name, Material, Produktnotiz sowie freigegebene Düsen-/Betttemperaturwerte) werden im Spulendetail erst nach aktuellem Online-Abruf und ausdrücklich bestätigter Anzahl aller betroffenen Rollen gespeichert. Exakte alte Feldwerte, Produktidentität, Serveridentität und unveränderte betroffene Rollenanzahl werden vom spezialisierten Server-Endpunkt geprüft. Unklare Antworten bleiben als Original-Vorgang im lokalen Speicher; eine Wiederholung ist nur bewusst online möglich, nicht Teil der Offline-Warteschlange.

Ein noch unversorgter, nachweislich freigegebener physischer Komplettrollen-Träger kann im **einzigen aktuellen HC-Pilot** nativ eingerichtet werden: eigene Rolle bestätigen → permanente HC-ID ausgeben → ausdrücklich eigenen leeren NFC-Aufkleber mit der anhand des Server-Readbacks geprüften URL beschreiben → Schreibkontrolle → Aufkleber anbringen → erneut exakt die HC-URL lesen → Aktivierung ausdrücklich bestätigen. Fremde/geschützte Tagdaten sowie unbekannte, beladene oder native/pending Rollen werden nicht angetastet. Ein einmal ausgegebener, noch inaktiver Träger ist später fortsetzbar. Kein automatischer oder Offline-Carrier-Vorgang. Ein weiterer HC-Träger erfordert zunächst serverseitige Freigabe über den Ein-Pilot-Umfang hinaus; Refills und Gewicht/Verbrauch sind nicht Bestandteil dieser Edition.

## Native Online-Refill (0.1.4 Kandidat)
Die R6-API `/slots/carriers/api/issue_pack`, `confirm_release` und `refill` ist in diesem separaten Kandidaten nativ eingebunden. Für eine vorhandene, eindeutig als Refill registrierte, ungeschützte und unzugeordnete Packung mit positivem tatsächlichen Bestand kann nach physischer Bestätigung ein RP-Packungs-QR ausgegeben werden. Die App rendert die kanonische URL lokal als QR mit weißer Ruhezone; optional eine PNG zum Drucken/Teilen vorbereiten. Eine Refill-Packung erhält niemals ein NFC-Tag.

Beim Nachfüllen wird der physisch vorhandene aktive HC-Träger per eigenem NFC oder QR / exakt abgeglichenem Code gelesen. Der bisherige Fill muss im echten zentralen Bestand **genau 0 g** haben, tatsächlich entnommen und auch nativ freigegeben sein. Die App korrigiert kein Gewicht. Die Entnahme wird explizit bestätigt und der Release-Beleg vom Server erneut gelesen. Erst dann die physische neue, bereits registrierte und bereitstehende RP-Packung per QR/exaktem Code bestätigen, tatsächlichen Tausch ausdrücklich freigeben, anschließend den neuen Fill und die nächste Trägergeneration, verbrannte RP-Packung, gleiche permanente HC-URL, unveränderte Gewichte und exact history/readback prüfen.

Unsichere Antworten bleiben dauerhaft als ursprüngliche Vorgangs-ID mit ursprünglichen Daten erhalten. Eine erneute Prüfung erfolgt nur bewusst online nach physischer erneuter Bestätigung. Keine automatische oder offline Refill-/Gewichts-/Druckeränderung. Geschützte bzw. aktive native Belegung, unbekannte Identitäten oder Writer-Konflikte blockieren diese Änderungen. Die HC-Pilotbegrenzung des Servers bleibt unverändert.

Neue Artikel: Foto-OCR und Barcode liefern weiterhin überprüfbare Vorschläge. Der separate transaktionale Enrollment-Endpunkt für neue physische Rollen ist noch nicht endgültig vereinbart/aktiviert. Es werden daher keine direkten mehrstufigen Vendor/Filament/Spool-POSTs in der App eingeführt. Bis dahin bleibt die erweiterte Artikelerfassung manuell verfügbar. Der vorliegende 0.1.4-Kandidat ist source-only; Swift-/iOS-CI und physischer Carrier-Test sind noch ausstehend.

### 0.1.4 (Build 5)

- Native, nur online bestätigte Aufnahme neuer versiegelter physischer Rollen und Refills eines exakt vorhandenen Produkts. Artikelcode oder Etikettfoto liefert Vorschläge; unklare/neue Produkte bleiben ein lokaler Server-gebundener Entwurf. Keine automatische Produktanlage. Kaufart, tatsächliches Nettogewicht und physische Neuheit werden vor Speicherung bestätigt. Unklare Antwort: manueller Originalvorgang mit gleicher ID, kein automatisches Wiederholen.
- Native RP-QR-Ausgabe, bestätigtes Entfernen (exakt 0 g serverseitig, keine Druckerzuordnung), HC+RP-Scan und Refill-Wechsel. NFC bleibt ausschließlich am permanenten HC-Träger; keine Original-Tags ändern.
- Separate, frische serverseitige Verbrauchsschätzung für vollständig beobachtete Ein-Kopf-Drucke; nicht gemessen und keine Mehrkopf-Zusage.

Die Entwicklungsprüfung auf Windows beinhaltet Projektgenerator und statische Regeln. Swift/Xcode und echtes iPhone-NFC müssen separat geprüft werden. Keine Live-POST-Tests.
### 0.1.5 (Build 6)

- Separat antippbare Aktionen in Bestands- und Trägerlisten. In Spulendetails bleibt die Bearbeitungsmaske erhalten, während eine einzelne NFC-/QR-Aktion geöffnet ist.
- Scannen → NFC & Etikett erstellen: bekannte Rolle auswählen oder ihren Rollen-QR scannen; nur freigegebene Aktionen sichtbar bzw. aktiv. Keine automatische Etikettausgabe.
- Verifizierte HC-URI als QR zum Teilen und Drucken und identische permanente NFC-URI. Refill-Packungen bleiben RP-QR ohne NFC. Eigene leere NFC-Aufkleber nur nach ausdrücklicher Bestätigung und aktuellem Serverabgleich.

### 0.1.6 (Build 7)

- HC-Einrichtung in drei Schritten: ID reservieren, eigenen NFC prüfen/beschreiben, dauerhaft auf echte Rolle kleben und erneut lesen/aktivieren. Bei Außenfolie später abschließen; Reservierung bleibt serverseitig erhalten. Exakt vorhandene HC-URI ist eine erfolgreiche Prüfung ohne erneutes Schreiben. Andere Inhalte bleiben geschützt.
- Native A4-Rundetiketten 40 mm (4×6, links 16 mm, oben 13,5 mm, Raster 46 mm). Automatisch neue gültige HC/RP-Etiketten sammeln; Teilbogen ausdrücklich bestätigen. Teilen/Speichern als PDF oder AirPrint bei 100 % Originalgröße, keine automatische Druckauslösung. Erfolgreichen physischen Ausdruck ausdrücklich lokal bestätigen; Druckstatus pro Server-ID auf diesem iPhone; optionaler Nachdruck.

- Mit freigegebener Pool-API: 24 freie HC-IDs einmalig serverseitig reservieren und vordrucken, erst dann einen exakten aufgeklebten HC-QR mit einer bekannten physischen Rolle verbinden. Ausschließlich ausdrückliche Zuordnung/Bestätigung, danach noch inaktiv. Optional eigener NFC oder exakter Kamera-Scan des aufgeklebten HC-QR, tatsächliches serverseitiges Aktivierungslimit beachten. Geschützte Originaltags niemals überschreiben. Ersatzsticker behält dieselbe HC-ID; alten Sticker entfernen.
- Nach Aktivierung eigener HC direkt einen verfügbaren WonderMaker-Kopf auswählen und die genaue physische Rolle auf zentralem Server bestätigen. Bambu AMS und externe Zufuhr sind keine freigegebenen Schreibziele. Lagerort-Vorschläge und eigener Freitext speichern nur per bereits vorhandenem CAS-Feldschutz.

### 0.1.7 (Build 8)

- Unter Server wird die tatsächlich installierte App-Version samt Build aus dem Bundle angezeigt.
- Falls Farbe oder Herstellerdaten fehlen: manuelle Farbfelder, eigener Farbton und HEX-Wert; fehlende Hersteller-/Material-/Produkt-/Gewichts-/Durchmesser-/Dichteangaben einzeln ergänzen. Unbekannte Produkte bleiben lokale Entwürfe. Bestehende Produkte werden nicht umgefärbt; exakte passende bekannte Varianten werden vorgeschlagen.
- Mit freigegebener V4-Serverfähigkeit: vollständig manuell bestätigte neue Produktdaten und eine echte neue versiegelte Rolle werden atomar angelegt. Bei Katalogkonflikt erneut prüfen; unklare Antworten behalten exakt dieselbe Vorgangs-ID. Ohne V4 bleibt der Entwurf lokal.
- A4-Rundetikett mit dezent petrolfarbigem Ring, gebogenem FILAMENTLAGER-Schriftzug und kleinem Spulensymbol. QR bleibt schwarz/weiß, vier Module Ruhezone, unveränderte 40-mm-Positionen und vollständige HC/RP-ID.

### 0.1.8 (Build 9)

- Startseite mit vier großen Alltagsaktionen: Neue Rolle aufnehmen, Rolle zuweisen/umsetzen, Etiketten drucken, Rolle scannen/anzeigen. Bestand, Drucker und Server bleiben eigene Tabs.
- Geführte Rollenort-Zuordnung: exakten HL/HC QR oder NFC lesen, freier HC nur per exaktem Kamerascan einer bestehenden/neuen Rolle ausdrücklich zuordnen und physisch bestätigen; aktive Rollen gehen direkt zur Ortswahl. In einem Workflow statt doppelter Zuweisungsdialoge; für Umsetzung erst bisherigen exakt bestätigten Platz freigeben, danach neuen Kopf auswählen und physisch bestätigen. Nur freigegebene WonderMaker-Köpfe; Bambu AMS und externe Zufuhr beobachtet/geschützt. Lagerort nur über bestehendes freigegebenes CAS-Feld.
- Falls Rolle nicht im Bestand: prominente Foto-/manuelle Erfassung aus dem freien HC-QR; V4-Produktanlage nach vollständiger Bestätigung, sonst lokaler Entwurf. Die exakt neu zurückgelesene HL-Rolle wird vorausgewählt und steht vor der Bestandsliste. Keine Änderung der permanenten Etiketten oder Pool-IDs.

### 0.1.9 (Build 10)

- Startseite „Rolle erfassen“: je eine eigene Frage, Zustand neu/gebraucht, Herstelleretikett fotografieren/auswählen, lokale OCR, nur fehlende Angaben ergänzen. Bestand durchsuchen hat einen eigenen Haupteinstieg. Bestehende Entwürfe behalten ihre Werte; Dichteherkunft wird ausdrücklich bestätigt.
- Neue gebrauchte Rollen: Restmenge netto gemessen oder ausdrücklich geschätzt, keine automatische Nennfüllung. Verschweißte neue Rolle nur nach Bestätigung mit Etikett-Netto. Unbekannte Restmenge bleibt Entwurf. Dichte-Richtwert (z. B. PETG 1,27) ist eine ausdrückliche Schätzung, kein Herstellerwert. V5 nur nach bestätigter Serverfähigkeit, atomar, gleiche Vorgangs-ID bei unklarem Ausgang; geschätzte Provenienz sperrt automatische Verbrauchsfreigabe. Bereits bekanntes Produkt gebraucht bleibt mangels freigegebenem API im Entwurf.
- Danach exakt zurückgelesene HL-Rolle: freies vorgedrucktes HC-Etikett optional scannen, NFC optional, physisch bestätigte Ortswahl. Bestehender HC-Kontext bleibt bei Aufnahme aus bereits gescanntem Etikett erhalten.

### 0.1.10 (Build 11)
Geführter Abschluss nach Rollenaufnahme: vorhandene HC-ID beibehalten, physisches Anbringen, optional NFC schreiben oder QR prüfen, Aktivierung erst nach exaktem Readback, Zielort einzeln bestätigen. Zentraler Erfolg erst nach Server-Readback; Bambu weiterhin beobachtet/geschützt.

Rollen-Info: direkt aus Startseite NFC/QR lesen; HC/HL/RP-Status, Farbe, Hersteller, Material, Restgewicht (mit Quelle) und Standort nur anzeigen, kein Schreib-/Zuordnungsvorgang.

### 0.1.11 (Build 12)
Original-Bambu-Rollen: vorhandene geschützte HL-Füllung per QR und optional eigenem ablösbaren NFC kennzeichnen. Separater geführter Ablauf mit echtem QR-/NFC-Readback und manuellem AMS-Test; Original-RFID niemals beschreiben, keine HC-ID oder Serveränderung. QR ist füllungsspezifisch und bei Filamentwechsel zu entfernen.

Bestand prüfen: getrennte serverseitige Sicht auf bestätigte und zu prüfende vorhandene Rollen; physische Identität explizit bestätigen, unveränderte HL-/Bestands-/Eigentumsdaten, keine automatische Neuanlage. System-/Hell-/Dunkel-Design und native Vektor-Silhouetten, Menü mit Über/Server.

### 0.1.12 (Build 13)
Manuelle Bambu-Lagerzuordnung nur bei bestätigter Serverfähigkeit: freigegebene A1–A4/EXT, eigene nicht originale Rolle, physisches Einlegen/Entnehmen bestätigen, vorhandenen WonderMaker-Platz zuerst freigeben und Datenbankabgleich abwarten. Kein AMS-/RFID-/Gewichts-/Verbrauchsschreibvorgang. Unbekannte oder geschützte Plätze bleiben gesperrt.

Bestandskarte vollständig antippbar: eine Rollendetailansicht mit Hersteller, Material, Farbe, Restgewicht/Herkunft, bestätigtem bzw. gemeldetem Standort und HC/RP/Original-RFID-Status. Kontextaktionen nutzen vorhandene bestätigte Editoren; Öffnen der Karte selbst schreibt nichts.

### 0.1.13 (Build 14)
Alle AMS-Plätze sind sichtbar und können zur Statusanzeige geöffnet werden. Aktuell erkanntes Original bleibt geschützt; nach Rollenwechsel neu prüfen. A1 nur bei frischer, expliziter Serverfreigabe MANUAL_CONFIRM_REQUIRED und separater Bestätigung des tatsächlich freien Platzes sowie der eigenen Rolle. EXT unveränderte Bestätigung; fehlende oder widersprüchliche Daten bleiben gesperrt. Kein RFID-/AMS-/Gewichts-/Verbrauchsschreiben.

### 0.1.14 (Build 15)
Dynamische AMS-Plätze über versionierten v2-Vertrag; v1 A1/EXT nur bei echter GET-404-Fallback. Aktuell erkanntes Original hat Vorrang vor altem Platzverlauf. Manuelle eigene Rolle erst nach frischer Freigabe und physischer Prüfung, A2–A4 zusätzlich historische Originalrolle explizit nicht mehr dort. Beim tatsächlichen Wechsel zurück zu einem eindeutig erkannten Original separate Bestätigung der entnommenen eigenen Rolle und exakt erkannten Original-ID, danach Server-Readback; keine automatische Verdrängung, kein RFID-/AMS-/Gewichts-/Verbrauchsschreiben.

### 0.1.15 (Build 16)
Verpackungsfolie explizit zentral vormerken, dieselbe HC-Identität bleibt inaktiv und kann eigenen QR/NFC auf Folie prüfen. Nach Auspacken dauerhaft anbringen, QR separat exakt lesen, optional NFC erneut lesen, dann ausdrücklich aktivieren. Vorhandener Regal-/Lagerort kann unabhängig von Labelaktivierung gespeichert werden, ausschließlich mit freigegebenem location-CAS und geprüftem Server-Readback.

Fotoaufnahme: lokale gemeinsame Text-/Barcode-Erkennung, exakter bestätigter Produktcode verwendet vorhandenes Produkt für eine neu bestätigte physische Rolle. Hersteller und Dichte werden nicht erfunden; Katalogfarbe und -dichte sind Vorschläge. Bestätigte Etikett-Temperatur-/Geschwindigkeitsbereiche werden separat nach exakter Aufnahmerückmeldung im Produkt gespeichert, nicht als Druckerprofil. Ein lokal gespeicherter Evidenzvorgang bleibt bei Konflikten/Offline erhalten; keine erneute Rollenanlage, kein Überschreiben abweichender Etikettwerte.


### 0.2.4 (Build 24) – geführter QR-Wechsel und Native XCTest Gate

Der QR- und Folienwechsel ist nur mit verifizierter produktiver Serverfähigkeit `hc-alias-central-v2` (Protokoll 2, Server-ID, vollständige Aktionsliste, keine Fixture) möglich. Alte QR-Codes werden nach exakter physischer Bestätigung stillgelegt und sind keine neuen Rollen. Folie bleibt QR-only/inaktiv; späteres Auspacken verlangt exakten neuen QR und eigenen NFC. Aktuelle externe HC-IDs werden für v2-Zuordnung und Refill nur nach erneuter eigener Kamera- und Rollenprüfung verwendet. Original-RFID bleibt geschützt. Nicht verifizierte oder historische Serverbelege bleiben gesperrt, kein automatisches Wiederholen mit anderer ID.

**Native Pflichtprüfung vor jeder IPA-Veröffentlichung:** auf demselben exakten Git-Commit und Tree auf macOS zuerst `EXPECTED_COMMIT=<commit> EXPECTED_TREE=<tree> bash scripts/native_test_gate.sh` (die Platzhalter durch die tatsächlichen Git-SHAs ersetzen). Das Skript prüft alle statischen Validatoren und führt das echte Swift-Paket-XCTest auf macOS aus; bei fehlender Testanzahl, mindestens einer fehlgeschlagenen Prüfung, falschem Commit/Tree oder fehlendem Testprotokoll STOP. `output/native-test-proof.json` und `output/native-test.log` als Nachweis behalten; im PR Commit, Tree, XCTest-Anzahl, Exit und Log-SHA melden. Ein generischer Bestands- oder Builder-SUCCESS ist kein Testnachweis.

Erst nach PASS: `xcodebuild -project Filamentlager.xcodeproj -scheme Filamentlager -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath <isolierter-Pfad> CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build`. IPA, eigene Entitlements, SHA-Prüfsummen und Signier-ZIP aus exakt demselben Build erstellen und CRC/Bundle/arm64/unsigned prüfen. Das Xcode-App-Scheme enthält keinen Simulator-XCTest-Target; die automatischen Tests sind echte macOS Swift-Paket-XCTests, und der iPhoneOS-Release-Build prüft die App-Compile-Integration. Hardware-QR/Kamera/CoreNFC und reale LAN-Aktionen nach Signierung getrennt auf einem echten iPhone testen; keine Live-Bestandsmutation im Build.


### 0.2.5 verification scenarios

- A product barcode or repeated printed S/N identifies product facts, not a physical roll. Explicitly choose an existing physical roll or an additional physical roll. Confirmed and not-yet-reviewed rows remain separate, including rolls with existing HC labels.
- An additional roll must be explicitly confirmed as not already registered. A used roll with known product can be enrolled only with the verified V4 capability, exact product detail revision, confirmed measured/estimated remaining weight, and checked receipt/native readback. Older servers continue to support the prior sealed-only known-product contract.
- After enrollment, keep the exact saved HL, server and original operation. A local continuation record is not a new server mutation. Recover the same enrollment/QR/location; do not make a second HL on a transient refresh or missing readback. Sealed foil is QR-only; on unpacked legacy carriers NFC is optional when QR proof is sufficient. Alias operations still require the exact server's advertised physical proof.
- Verify on a macOS builder using the exact pinned commit/tree native test gate before publishing. Actual physical iPhone QA remains separate: sealed and used (measured and estimated), known and unknown product, repeated product barcode/S/N on distinct physical rolls, existing HC and unbound role, wrong/retired QR, NFC cancellation and successful read, foil, location Regal and supported printer head, network loss after APPLIED receipt, same-origin replacement server, and app relaunch before final location. Never use live inventory for automated fixtures.

### 0.2.6 verification scenarios
- After exact enrollment or an exact committed preprinted HC claim, stock-only uses the same HL and a verified shelf location. No NFC/activation is necessary. A committed HC's server, row, ID and epoch remain pinned until optional label continuation; no new claim is sent.
- A matching own NFC tag can be verified without a rewrite, even when the server refresh is temporarily busy. The final physical read and activation remain explicit and require fresh authority. Foil remains QR-only.
- Run all Python source validators, project generator check, and the mandatory same-tree macOS native test gate before publishing an IPA. Physical iPhone NFC, camera and user interaction still require device verification.
