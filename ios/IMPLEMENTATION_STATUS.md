# iOS-Portierung – Quellstand, noch keine iPhone-Auslieferung

Am 24.12.2026 erneut ausdrücklich beauftragt: iPhone-Version jetzt entwickeln,
Versionsnummern mit Android gleich halten. Der bisherige Aufschub ist damit
aufgehoben. Nutzer bestätigt anschließend: weiterhin kein Mac und kein
Apple-Zugang vorhanden; ein eingerichteter macOS-CI-Zugang ist ebenfalls nicht
verfügbar.
Aktueller gemeinsamer Quellstand: **0.1.44+45**, ausschließlich aus `pubspec.yaml`.

Neu vorbereitete native Anbindungen, hier noch nicht kompiliert oder ausgeführt:

- Keychain mit gerätegebundenen Schlüsseln, verschlüsselter Sitzungs-/Profil- und
  Fotocache, gesonderter optionaler Login, Löschen der Mitgliedsdaten bei Abmeldung.
- CoreLocation im Vordergrund mit Berechtigungs-/Einstellungsaufrufen. Standortalter
  wird auf dieselbe schlafübergreifende Darwin-Zeitbasis wie die Dart-Abläufe
  umgerechnet. Kein künstliches Auffrischen alter Positionen.
- Kontobezogene Suchvorgaben; der bestehende Dart-Client führt die Server-Suche
  aus. Lokale Fundbenachrichtigungen bündeln Personen in eine Meldung und lesen
  dieselbe Intervallkonfiguration wie Android, derzeit 600 Sekunden.
- Übersetzte Meldungen über den vorhandenen Flutter-Kanal; gebündelte Sprachen
  und AppBase-Abgleich verwenden weiterhin den gemeinsamen Dart-Code.
- Kontaktübergabe als vCard über das iOS-Teilenmenü, einschließlich Foto und Notizen;
  der Systemempfänger bestätigt den Import. Telefonaufruf über `tel:`.
- Tatsächliche Bundle-Version im Admin-Menü; dort keine Android-APK-Updateaktionen.

**Funk und Hintergrundbetrieb fehlen weiterhin auf iOS.** BLE, Bonjour/LAN,
Wi-Fi Aware, Wi-Fi Direct, Google Nearby und Mesh melden ausdrücklich
`unsupported`; sie sind im iOS-Adminbereich nicht auswählbar. Es werden keine
Geräte oder Koordinaten erfunden. Der bestehende Android-Funkcode bleibt erhalten.
Diese Einschränkung entspricht noch nicht dem beauftragten Zielzustand.

Offen vor einer iOS-Freigabe:

- Mac/Xcode-Build, die vier vorbereiteten nativen Tests, Simulatorprüfung und
  echte iPhone-/Android-Funkabnahme. Die Linux-Widgettests prüfen keinen Apple-Code.
- Native Funkadapter samt Gerätebescheinigungen, Android-kompatiblem TLS- und
  Datenvertrag sowie Fotoübertragung und Mesh; iOS-Beschränkungen berücksichtigen.
- Unterstützte iOS-Hintergrundabläufe und Geräteprüfung der Fundbenachrichtigungen.
- Bundle-ID beim Apple-Team bestätigen, Signierung und TestFlight-/Store-Ziel.
  Die bisherige Kennung `de.koenigsforst.bniApp` ist noch nicht bei Apple geprüft.
- Erledigt im Quellstand: Die iOS-Appicons verwenden das neue, vom Nutzer
  bestätigte CrossChAPP-Kommunikationslogo in den geforderten Pixelgrößen.
  Die native Darstellung ist mangels Mac/Xcode weiterhin ungeprüft.
- Nutzungserklärungen für alle angebotenen Sprachen aus AppBase erzeugen,
  tatsächliche Bonjour-Kennung beim Funkadapter abgleichen; Privacy-/Storeangaben
  nach vollständiger Implementierung überprüfen.

Build-Anleitung: [docs/ios-build.md](../docs/ios-build.md).
Nachweise und klare Trennung ausgeführter/ausstehender Prüfungen:
`verification/ios-port-2026-12-24/`. Es existiert keine geprüfte IPA.
