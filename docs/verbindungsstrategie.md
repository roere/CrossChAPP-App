# CrossChAPP: Kontakt vor Energieverbrauch

Stand: 0.1.63 (Build 64). In der App: Admin-Menü → Verbindungsstrategie → Info-Symbol.

Kontakt herstellen hat Vorrang. Alle aktivierten, gleichzeitig möglichen Kanäle suchen nach neuen Personen. Bluetooth sucht und sendet mit hoher Intensität; bereits gespeicherte Begegnungen anderer Personen pausieren diese Suche nicht.

Nach einem Gerätefund versuchen die verfügbaren Kanäle ohne feste Warte-Reihenfolge eine Verbindung. Eindeutig gescheiterte Versuche werden für noch ungesicherte Begegnungen nach 2, 5 und danach höchstens 10 Sekunden wiederholt. Laufende Handshakes werden nicht ständig neu gestartet. Android kann Suche und Verbindungen begrenzen. Wi-Fi Aware und das bisherige Wi-Fi Direct bleiben alternative Verfahren.

Erfolg bedeutet: sicher authentifizierte Identität und bestätigte verschlüsselte Speicherung der aktuellen Begegnung auf diesem Handy. GPS, ein geöffnetes Profil oder eine Benachrichtigung sind dafür nicht erforderlich. Die technische Bestätigung gilt für alle Konten; die Begegnungsansicht bleibt separat freigeschaltet.

Erst danach bevorzugt die Automatik für diese Person lokales WLAN, Wi-Fi Aware, Bluetooth, Google Nearby, Wi-Fi Direct und zuletzt Mesh, sofern aktiviert. Laufende Profilabrufe werden geschützt. Alle parallel behält zusätzliche Verbindungen zu Diagnosezwecken. Neue Personen werden weiterhin mit Vorrang gesucht.

Ein früherer Listeneintrag ersetzt keine aktuelle Bestätigung. Nach zehn Minuten Abwesenheit zählt ein erneuter Kontakt als neue Begegnung. Dieser Wert steht in der mitgelieferten Begegnungskonfiguration. Die Suchintensität kann den Akkuverbrauch erhöhen. Eine Verbindung innerhalb einer Minute kann aufgrund von Funkbedingungen, Berechtigungen und Android-Beschränkungen nicht garantiert werden.

Technik: ContactFirstPolicy, LocalRadioExchange, MemberSearchRadios, MemberSearchService und EncounterJournal. Die Bestätigung erfolgt erst nach Rückkehr des tatsächlichen verschlüsselten Schreibvorgangs, kontogebunden und unabhängig von der sichtbaren Superadmin-Historie. Technische Bestätigungen enthalten nur Mitgliedskennung und Begegnungs-/Sichtungszeit, höchstens 1000 Einträge und höchstens 24 Stunden; Abmeldung löscht sie. Getrennte Konten und Sitzungen teilen keine Bestätigung.

Unbekannte Funkkennungen verfallen nach zwei Minuten ohne neue Sichtung. Die bisherigen Handshake-Fristen bleiben bestehen. Die kurze Wartung im Sekundentakt läuft nur bei noch ungesicherten Treffern; vorhandene Datenverbindungen behalten den 15-Sekunden-Abfragetakt. Android-Scanstartbudget, sichere gegenseitige Authentifizierung und alle gespeicherten Kanalfreigaben bleiben verbindlich. Profile und Fotos werden weiterhin erst nach Auswahl geladen.

Die Diagnose erfasst bei eingeschaltetem Betatest technische Ereignisse und Zeiten bis zur Authentifizierung beziehungsweise erfolgreichen Speicherung, keine Namen, Kontaktdaten oder Koordinaten. Bestehende Uploadgrenzen und bestätigte Ereignisdeduplizierung bleiben erhalten.

Der erste Bluetooth-GATT-Verbindungsversuch lässt den Scanner weiterlaufen. Nach einem gescheiterten Controlleraufbau kann eine Wiederholung vorübergehend pausieren; diese Kompatibilitätspause endet bereits beim GATT-Verbindungsereignis, spätestens beim bisherigen 20-Sekunden-Aufbauabbruch. Überlappende Pausen werden gemeinsam verwaltet und das Android-Scanstartbudget wird eingehalten.

Seit Build65 ist Betatest vorläufig standardmäßig aktiv, sofern für das Konto noch kein Wert gespeichert ist. Eine gespeicherte Abwahl bleibt erhalten. Abschalten ist im Admin-Menü unter Entwicklung möglich.
