# Personenpins und Standortqualität

Kartenpins haben keinen Mindestabstand zum eigenen Standort. Personenpins und
ihre bestehenden Namen-/Chapterlabels bleiben auch bei identischen Koordinaten
über dem GPS-Marker sichtbar und auswählbar. Ohne tatsächlich empfangene gültige
Koordinaten bleibt ein authentifiziertes Mitglied in der Liste, ohne Kartenpin.

Die im Dezember ergänzte Intervallumschaltung des Android-Standortdienstes las
zwischengespeicherte Providerwerte nach reinem Zeitvergleich ein. Eine neuere,
aber zu ungenaue Messung konnte dabei den noch gültigen Standort verdrängen.
Außerdem konnte die getrennte Kartenmessung diesen Dienststand nicht verbessern.

Seit 0.1.72 (Build 73) verwenden Kartenlistener, Hintergrundlistener und deren
Start-/Intervall-Caches dieselbe Qualitätsauswahl. Ein noch gültiger Standort
wird durch eine neuere unbrauchbare Messung nicht verdrängt; ein gültiger
Standort kann einen neueren unbrauchbaren Wert ersetzen. Die Karte gibt ihre
echte Provider-Messung nur an den bereits laufenden, standortberechtigten Dienst.
Es gibt keinen neuen Standortlistener, Timer oder Netzwerkabruf.

Die Messzeit bleibt unverändert. Koordinaten werden weder erfunden noch vom
Empfänger auf eine andere Person übertragen. Die bisherigen 60 Sekunden Frische,
maximal 100 Meter Genauigkeit und sämtliche Freigabe-/Authentifizierungsregeln
bleiben erhalten. Die Korrektur muss auch auf dem sendenden Handy installiert
sein. Die Screenshots belegen fehlende Koordinaten, aber nicht zweifelsfrei den
konkreten Auslöser auf dem anderen Handy.

Regressionen werden mit echten Android-Location-Objekten im isolierten Emulator
und mit der Kartenansicht bei null Abstand und 10/99 Metern Genauigkeit geprüft.
Keine realen Personen-/Gerätedaten sind Testfixtures.
