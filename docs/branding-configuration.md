# Zentrale CrossChAPP-Logoauswahl

Logo 2 ist der Standard. Alle drei nummerierten Quellen bleiben in der App und
in AppBase unter `crosschapp/assets/branding/` erhalten. AppBase verwendet kleine
lokal erzeugte Vorschaubilder für die Verwaltung; Originaldateien bleiben unverändert.

Im Chapter Manager, Administration → CrossChAPP, steht die Auswahl oberhalb der
unveränderten zentralen Logtabelle. Lesen setzt den Verwaltungszugang voraus;
Ändern zusätzlich `app.configure`. Die Einstellung liegt im vorhandenen zentralen
Settings-Speicher als `crosschapp.branding`. Der Versionsvergleich verhindert,
dass eine veraltete Verwaltungsansicht eine neuere Auswahl überschreibt.

Der im Systemmodul schaltbare öffentliche Webservice
`GET /api/plugins/crosschapp/public/v1/branding` liefert nur `schemaVersion`,
`activeId` und `revision` im üblichen AppBase-Antwortumschlag. Er verwendet die
bestehenden zentralen Abrufgrenzen. Keine Sitzung, Kontakte oder privaten
Einstellungen werden ausgegeben. Fehlende Erstkonfiguration bedeutet Logo 2.

Die App hat alle drei Bilder lokal. Sie überträgt für einen Wechsel keine
Bilddateien, sondern liest nur die Auswahl beim Start/Fortsetzen. Erfolgreicher
Abruf höchstens stündlich, nach Fehlern mindestens 15 Minuten Abstand. Auswahl
und nächste Abrufzeit bleiben nach Neustart erhalten. Fehlerhafte Antworten,
unbekannte Kennungen und unvollständiges Speichern ersetzen keinen gültigen Stand.
Erstinstallation ohne Netz verwendet Logo 2. Die Größen des bestehenden Logos
und der übrigen Oberfläche bleiben erhalten.

Die zentrale Auswahl betrifft das Logo innerhalb der App. Android-/iOS-Appicons
werden aus dem gewählten Quellmaster beim Bauen erzeugt und mit der nächsten APK
beziehungsweise iOS-Ausgabe installiert. Dafür gibt es keinen Fernwechsel eines
bereits installierten Launchersymbols.
