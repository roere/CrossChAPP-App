# CrossChAPP: Kontakt vor Energieverbrauch

Stand: 0.1.66 (Build 67). In der App: Admin-Menü → Verbindungsstrategie → Info-Symbol.

Kontakt herstellen hat Vorrang. Alle aktivierten, gleichzeitig möglichen Kanäle suchen nach neuen Personen. Bluetooth sucht weiterhin mit hoher Intensität. Im Vordergrund und bei noch ungesicherten Funden wird auch schnell gesendet; im ruhigen Hintergrund wird mit unveränderter Sendeleistung seltener gesendet. Bereits gespeicherte Begegnungen anderer Personen pausieren die Suche nicht.

Nach einem Gerätefund versuchen die verfügbaren Kanäle ohne feste Warte-Reihenfolge eine Verbindung. Eindeutig gescheiterte Versuche werden für noch ungesicherte Begegnungen nach 2, 5 und danach höchstens 10 Sekunden wiederholt. Laufende Handshakes werden nicht ständig neu gestartet. Android kann Suche und Verbindungen begrenzen. Wi-Fi Aware und das bisherige Wi-Fi Direct bleiben alternative Verfahren.

Erfolg bedeutet: sicher authentifizierte Identität und bestätigte verschlüsselte Speicherung der aktuellen Begegnung auf diesem Handy. GPS, ein geöffnetes Profil oder eine Benachrichtigung sind dafür nicht erforderlich. Die technische Bestätigung gilt für alle Konten; die Begegnungsansicht bleibt separat freigeschaltet.

Erst danach bevorzugt die Automatik für diese Person lokales WLAN, Wi-Fi Aware, Bluetooth, Google Nearby, Wi-Fi Direct und zuletzt Mesh, sofern aktiviert. Laufende Profilabrufe werden geschützt. Alle parallel behält zusätzliche Verbindungen zu Diagnosezwecken. Neue Personen werden weiterhin mit Vorrang gesucht.

Ein früherer Listeneintrag ersetzt keine aktuelle Bestätigung. Nach zehn Minuten Abwesenheit zählt ein erneuter Kontakt als neue Begegnung. Dieser Wert steht in der mitgelieferten Begegnungskonfiguration. Die Suchintensität kann den Akkuverbrauch erhöhen. Eine Verbindung innerhalb einer Minute kann aufgrund von Funkbedingungen, Berechtigungen und Android-Beschränkungen nicht garantiert werden.

Nach bestätigter Speicherung pausieren wiederholt fehlschlagende Kanäle für diese Funkkennung 30, 60 und höchstens 120 Sekunden. Andere Personen und Kanäle bleiben unabhängig. Eine neue, noch unbestätigte Begegnung übernimmt diese längeren Pausen nicht.

Die schnelle Bluetooth-Aussendung läuft im Hintergrund bei neuen Funden und noch 60 Sekunden danach. Der Wechsel der Aussendung trennt keine Verbindungen und pausiert die Suche nicht. Bluetooth-Pakete werden mit fairer Warteschlange gesendet; dabei wird die von Android verlangte Paketbestätigung abgewartet.

Inaktive Datenverbindungen warten auf Ereignisse oder ihre bestehenden Fristen. GPS wird im Hintergrund nach einer Minute belastbarer Stillstandserkennung alle 30 statt 10 Sekunden angefordert. Bei Bewegung, unsicheren Messungen, geöffneter App oder ungesicherten Funden gilt wieder der kurze Abstand. Die Frischegrenze von 60 Sekunden bleibt erhalten.

Technik: ContactFirstPolicy, LocalRadioExchange, MemberSearchRadios, MemberSearchService und EncounterJournal. Die Bestätigung erfolgt erst nach Rückkehr des tatsächlichen verschlüsselten Schreibvorgangs, kontogebunden und unabhängig von der sichtbaren Superadmin-Historie. Technische Bestätigungen enthalten nur Mitgliedskennung und Begegnungs-/Sichtungszeit, höchstens 1000 Einträge und höchstens 24 Stunden; Abmeldung löscht sie. Getrennte Konten und Sitzungen teilen keine Bestätigung.

Unbekannte Funkkennungen verfallen nach zwei Minuten ohne neue Sichtung. Die bisherigen Handshake-Fristen bleiben bestehen. Die kurze Wartung im Sekundentakt läuft nur bei noch ungesicherten Treffern; vorhandene Datenverbindungen behalten den 15-Sekunden-Abfragetakt. Bereits bestätigte Kontakte nutzen auf wiederholt defekten Kanälen 30/60/120 Sekunden Pause; neue Begegnungen übernehmen diese Pause nicht. Android-Scanstartbudget, sichere gegenseitige Authentifizierung und alle gespeicherten Kanalfreigaben bleiben verbindlich. Profile und Fotos werden weiterhin erst nach Auswahl geladen.

Die Diagnose erfasst bei eingeschaltetem Betatest technische Ereignisse und Zeiten bis zur Authentifizierung beziehungsweise erfolgreichen Speicherung, keine Namen, Kontaktdaten oder Koordinaten. Bestehende Uploadgrenzen und bestätigte Ereignisdeduplizierung bleiben erhalten.

Der erste Bluetooth-GATT-Verbindungsversuch lässt den Scanner weiterlaufen. Nach einem gescheiterten Controlleraufbau kann eine Wiederholung vorübergehend pausieren; diese Kompatibilitätspause endet bereits beim GATT-Verbindungsereignis, spätestens beim bisherigen 20-Sekunden-Aufbauabbruch. Überlappende Pausen werden gemeinsam verwaltet und das Android-Scanstartbudget wird eingehalten.

Seit Build72 startet Betatest erst nach Bestätigung der gemeinsamen Datenschutzerklärung und bewusstem Aktivieren/Speichern der Checkbox unter Entwicklung. Frühere automatische Aktiv-Werte gelten nicht als Einwilligung. Eine bewusste Auswahl zur aktuellen Fassung bleibt erhalten; Ausschalten stoppt die Erfassung und löscht wartende Uploads.


Akkuoptimierung Build67: Die ereignisgesteuerte Verbindungsschleife behält bestehende 30/45-Sekunden-Fristen und sämtliche Identitätsprüfungen. Bluetooth-Scan bleibt LOW_LATENCY, Sendeleistung MEDIUM; nur die Aussendehäufigkeit wechselt im ruhigen Hintergrund zu BALANCED. Eine faire gemeinsame GATT-Warteschlange wartet wie von Android verlangt die Paketbestätigung ab, bevor das nächste Paket gesendet wird. GPS kann nach mindestens60s präziser Geschwindigkeitsmessung (≤0,4m/s, Geschwindigkeitsgenauigkeit≤0,5m/s, Ortsgenauigkeit≤25m) im Hintergrund auf30s wechseln; unbekannte/stale Messungen, Bewegung, Vordergrund oder ungesicherte Funde bleiben bei10s. Der Kartenlistener bleibt bei2s, der Mindestbewegungsabstand bei0m. Die Handys wurden nicht physisch vermessen; weder eine konkrete Akkueinsparung noch die Behebung von Samsung-GATT-Status133 wird daraus behauptet.
