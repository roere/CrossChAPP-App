# Verbindungsdiagnose

Ab Version 0.1.65 protokolliert der Betatest feste Abbruchgründe statt ausschließlich
der Exceptionklasse. Die Kontaktstrategie, Zertifikatsprüfung, Verschlüsselung,
Puffergrenzen und Zeitlimits bleiben dabei erhalten.

`handshake_timeout` bezeichnet das bisherige 30-Sekunden-Limit,
`input_idle_timeout` das bisherige 45-Sekunden-Limit ohne eingelesene Transportdaten.
Weitere getrennte Gründe sind geschlossene Wrap-/Unwrap-Engines, volle Netzwerk-,
Klartext- oder Warteschlangenpuffer, ungültige Rahmen, fehlende Authentifizierung
und Fehler bei Transportübergabe, Peerprüfung oder Verarbeitung empfangener Daten.
GATT-Schreib-/Bestätigungsablehnungen, fehlende GATT-Empfangsmerkmale, belegte
GATT-Operationen und deren Zeitüberschreitungen behalten eigene Fehlercodes.
Die Exception wird auf eine feste Klassenkategorie reduziert; ihr Text und
Stacktrace werden nicht übertragen.

Beim Start, bei erfolgreicher gegenseitiger Anmeldung und beim ersten Fehler eines
Streams gibt es einen kleinen Zustandsabzug. Er enthält eine lokale Versuchsnummer,
Initiator-/Annahmerolle, Ausführungsphase, Handshakezustand, Zeit seit Empfang und
Fortschritt, bestätigte ausgegebene/empfangene Byte- und Blockzahlen sowie
Warteschlangen- und Pufferbelegung. Ausgabeblöcke zählen erst nach erfolgreicher
Übergabe des gesamten TLS-Ausgabeblocks; beim GATT-Empfang werden die einzelnen
eingehenden Fragmente gezählt. Daher müssen die Blockzahlen beider Seiten nicht
übereinstimmen. Zähler sind begrenzt, Zeitwerte auf 120 Sekunden begrenzt.

Die Versuchsnummer ist nur zusammen mit Gerät und lokalem Lauf eindeutig. Sie ist
bereits vor erfolgreicher Authentifizierung vorhanden und wird der Gegenseite
nicht übermittelt. Nach erfolgreicher Anmeldung bleibt zusätzlich die bisherige
gemeinsame Diagnosekennung verfügbar. Ein fehlgeschlagener Erstversuch lässt sich
damit lokal eindeutig von der erfolgreichen Wiederholung unterscheiden; eine
geräteübergreifende Zuordnung vor Authentifizierung wird nicht behauptet.

Das kompakte Uploadformat V3 ergänzt ein optionales Zahlenfeld pro Ereignis. V1 und
V2 bleiben serverseitig unterstützt. Bereits wartende Berichte werden weder
umgeschrieben noch neu versioniert; begonnene Uploads bleiben bis zur Bestätigung
bytegleich. Die bisherigen Grenzen von 3.584 Byte pro Bericht, höchstens 80
Ereignissen und 20 Berichten pro Tag bleiben bestehen, ebenso die lokale
Überschneidungsbereinigung und Aufbewahrung. Die Angaben erscheinen im Detail der
vorhandenen zentralen AppBase-Logtabelle. Es gibt keine zusätzliche Logdatenbank.

Automatisierte synthetische Tests prüfen Zeitüberschreitung ohne Antwort,
Warteschlangenüberlauf, geschlossene Engines, Pufferüberlauf, Transportfehler,
normale Abbrüche sowie ausfallende Diagnosesenken. Backendtests prüfen Grenzen,
Abwärtskompatibilität, Speicherung im zentralen Kontext und idempotente Annahme.
Der anschließende Test mit echten Handys bleibt für die konkrete Funkursache nötig.

## Rohdaten ab 0.1.67

Das Handy liefert weiterhin Rohereignisse. Laufzeiten, Quotenvergleiche,
Durchschnittswerte und alle anderen Auswertungen entstehen zentral in AppBase.
Das optionale zwölfte Feld des Formats V4 enthält ausschließlich fest definierte,
begrenzte Ganzzahlen. Die gemeinsame Quelle für Felder, Grenzen und technische
Codebedeutungen ist `assets/config/beta-diagnostics-schema.json`.

Zusätzlich werden Such-/Sendemoduswechsel, beobachtete Kanalzustände, gewählte
Suchstrategie, Start/Ende des Suchdienstes sowie die Registrierung und Abmeldung
von Standortlistenern erfasst. Der Kartenlistener und der Hintergrundlistener sind
unterscheidbar. Bestehende Standortereignisse erhalten Quelle, Alter, Genauigkeit
und die tatsächliche Entscheidung, ob die Messung übernommen wurde. Es werden
keine Koordinaten, Geschwindigkeiten oder Bewegungsprofile in die Diagnose aufgenommen.
Ein erfolgreicher Aufruf zum Starten einer Suche beweist allein keine durchgehend
aktive Funkhardware; gefundene Pakete und Systemfehler bleiben eigene Ereignisse.

Akkuwerte sind vom Betriebssystem gelieferter Prozentwert, Ladezustand und
Stromanschluss; dazu kommen Energiesparmodus, Android-Ruhezustand und die Ausnahme
von Akkuoptimierungen. Messungen erfolgen bei vorhandenen Berichtsanlässen und
relevanten Systemzustandswechseln. Sie beschreiben das ganze Handy und erlauben
keine verlässliche mAh-Zuordnung zu CrossChAPP. Android-Such-/Sendefehler behalten
ihren ursprünglichen numerischen Code. Ein RSSI-Wert wird beim ersten Fund eines
passenden CrossChAPP-Signals erfasst, ohne Funkadresse oder Personenkennung.
Dieser Fund ist vor der Authentifizierung keiner anderen Geräteaufzeichnung
zugeordnet; zeitliche Nähe allein beweist keine gemeinsame Verbindung.
Wiederholungsentscheidungen enthalten die verbleibende Wartezeit und die Information,
ob eine Begegnung bereits gesichert ist. Die eigentliche Kontaktstrategie bleibt gleich.

Seltene Rohzustandswechsel werden in der vorhandenen verschlüsselten Diagnoseablage
gepuffert: bis zu 256 Ereignisse und sieben Tage. Lokale Schreibvorgänge bündeln
unveränderte Einzelereignisse für fünf Sekunden; die eigentliche Verschlüsselung
läuft außerhalb der Funkcallbacks. Ein Prozessende kann diese kurze ungespeicherte
Spanne verlieren. Überlauf, Ablauf, unterbrochene Prozessläufe, lokale Speicherfehler,
zentrale Abschaltung und dauerhaft abgelehnte Uploads bekommen begrenzte Lückenmarker.
Aus unvollständigen Abschnitten dürfen keine durchgehenden Laufzeiten berechnet werden.

Die bestehenden Berichtsanlässe und der vorhandene Sechs-Stunden-Auftrag übernehmen
den Versand; ein einzelner Zustandswechsel oder eine GPS-Messung löst keinen neuen
Netzwerkrequest aus. Innerhalb des normalen Budgets von 20 Berichten sind vier
Pakete für Rohzustandswechsel reserviert; 16 stehen für Fehler-/Erfolgsstichproben
zur Verfügung. Pro UTC-Sechs-Stunden-Fenster entsteht höchstens ein Zustandspaket,
damit frühe Fehleruploads nicht sämtliche Zustandspakete des Tages verbrauchen.
Ein ausdrücklich übernommener Quotenreset eröffnet auch dieses Zeitfenster neu.
Je Paket bleiben 80 Ereignisse und 3.584 Byte die Obergrenze.
Ausstehende Rohzustandswechsel können über mehrere Zeitfenster nachgeliefert werden;
Aufbewahrungs-/Puffergrenzen und Verlustmarker gelten weiterhin. Es gibt keine
Garantie einer lückenlosen Tagesaufzeichnung.

HTTP-`Retry-After` wird als Sekundenwert oder HTTP-Datum beachtet. Ein gespeicherter
Sendezeitpunkt verhindert erneute Netzwerkversuche vor Ablauf; verzögerte Aufträge
verschwinden beim Opt-out. Auch ein fehlgeschlagener Konfigurationsabruf behält
seine vorgeschriebene Wartezeit. Wiederholte Serverfehler behalten zusätzlich einen
wachsenden Mindestabstand; ein Nullwert startet keine schnelle Wiederholungsschleife.
Gleichzeitige periodische und unmittelbare Uploadaufträge werden pro Prozess
serialisiert, damit sie denselben wartenden Bericht nicht doppelt senden.
Temporäre Fehler behalten ihre wartenden Berichte.
Dauerhaft ungültige Pakete werden aus der Warteschlange entfernt, ohne ihre
Ereignisse fälschlich als serverseitig bestätigt zu markieren. Ihr Verlust wird
als Rohereignis sichtbar. Bereits begonnene V1–V3-Pakete behalten ihren Inhalt.

Ein ausdrücklich vom Betreiber ausgelöster zentraler Tagesreset eröffnet ein neues
Budget. Die vorhandene Konfigurationsantwort liefert seine Kennung; die App übernimmt
ihn einmal für denselben UTC-Tag. Gerätekennung, wartende Pakete und bestätigte
Sequenzbereiche bleiben erhalten. Die erste Konfigurationsprüfung nach dem Upgrade
erfolgt erneut, danach gilt der vorhandene Sechs-Stunden-Abgleich. Ohne Netz kann
ein Gerät einen zentralen Reset erst später erfahren. Ein bloßer App-Neustart
setzt keine Quote zurück. Frühere APKs unterstützen diesen Fernreset nicht.
