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
