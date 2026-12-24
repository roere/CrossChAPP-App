# CrossChAPP auf dem Mac bauen und prüfen

Stand: 24.12.2026. Der iOS-Port ist in Arbeit, kein freigegebener Release.
Funktionslücken stehen in [IMPLEMENTATION_STATUS.md](../ios/IMPLEMENTATION_STATUS.md).
Quellcode kann unter Linux/Windows bearbeitet werden; Apples SDK und Xcode zum
nativen Bauen und Prüfen benötigen macOS, auch per Fernzugriff oder macOS-CI.

## Konto und Signierung

Ein Apple-„Team“ bezeichnet den Account beziehungsweise die Organisation für die
Signierung, keine erforderliche Gruppe von Mitarbeitern. Für Tests am eigenen
iPhone lässt sich ein Apple Account kostenlos als Personal Team in Xcode anmelden.
Die kostenlosen Provisionierungsprofile laufen nach sieben Tagen aus; danach ist
erneutes Bauen/Installieren erforderlich. Für TestFlight oder App Store ist das
Apple Developer Program nötig, aktuell 99 USD jährlich beziehungsweise der bei
der Anmeldung angezeigte Landespreis. Einzelpersonen und Organisationen können
sich registrieren. Die Registrierung ersetzt den Mac nicht.

Offizielle Quellen:
[Registrierung](https://developer.apple.com/register/),
[Personal Team und Grenzen](https://developer.apple.com/help/account/basics/about-your-developer-account/),
[Programmanmeldung](https://developer.apple.com/de/help/account/membership/program-enrollment/),
[Flutter-iOS-Bau](https://docs.flutter.dev/deployment/ios).
Keine Passwörter, privaten Signierschlüssel oder Wiederherstellungscodes in Chat,
Repository oder Prüfberichten ablegen.

## Gemeinsame Version

Einzige Versionsquelle ist `pubspec.yaml`, derzeit `0.1.42+43`.
`CFBundleShortVersionString` verwendet `FLUTTER_BUILD_NAME`, `CFBundleVersion`
verwendet `FLUTTER_BUILD_NUMBER`. Keine unabhängig gepflegte iPhone-Versionsnummer.
`tools/build_ios.py` prüft diese Bindung und danach auch die tatsächliche
`Runner.app/Info.plist`; eine falsche Versions-/Buildkombination wird abgewiesen.
Der Android-Updatekanal wird von diesem Skript nicht geändert.

## Vorprüfung und Simulator

Quellen in eine private Arbeitskopie auf dem Mac übertragen. Lokale Linux-Dateien
wie `build/`, `.dart_tool/`, `ios/Flutter/Generated.xcconfig`,
`ios/Flutter/flutter_export_environment.sh` und `ios/Flutter/ephemeral/` nicht als
Mac-Konfiguration übernehmen; Flutter erzeugt sie dort neu. Signierschlüssel und
Android-Release-Konfiguration müssen dafür nicht übertragen werden.
Eine passende Flutter-Version, vollständiges Xcode und einen iOS-Simulator
installieren. Xcode muss den ersten Einrichtungsdurchlauf abgeschlossen haben.

Im Projektverzeichnis:

```sh
flutter doctor -v
flutter pub get
python3 tools/build_ios.py --report verification/ios-preflight-macos.json
python3 tools/build_ios.py --mode simulator --report verification/ios-simulator-build.json
xcrun simctl list devices available
```

Für die nativen Tests eine tatsächlich vorhandene Simulator-UUID einsetzen:

```sh
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -destination 'id=SIMULATOR_UUID' -resultBundlePath /tmp/CrossChAPP-ios-tests.xcresult test
```

Die vier Tests verwenden eigene temporäre Dateien und eine eigene Keychain-
Servicekennung; keine echten Personen oder Produktionssitzungen. Sie prüfen
verschlüsselte Speicherung, Fotozulassung, Abmeldung, Erkennung beschädigter
Speicherdateien und Kontaktübergabe. Diese Tests wurden hier auf Linux nicht
ausgeführt. Danach die App im Simulator öffnen und echte Ansichten, Anmeldung,
Karte, Filter, Übersetzungen und Berechtigungswechsel prüfen.

## Eigenes iPhone und spätere Auslieferung

`ios/Runner.xcworkspace` in Xcode öffnen, im Runner-Target unter „Signing &
Capabilities“ das eigene Team auswählen und die Bundle-ID bestätigen. Ein
angeschlossenes iPhone auswählen und über Xcode starten. Das erfordert noch keine
kostenpflichtige Mitgliedschaft, soweit die verwendeten Capabilities vom
Personal Team unterstützt werden. Funk und Hintergrundabläufe benötigen echte
Geräte; ein Simulator bestätigt ihre Funktionsfähigkeit nicht.

Ein unsignierter Kompilierungsversuch ist separat möglich:

```sh
python3 tools/build_ios.py --mode unsigned --report verification/ios-unsigned-build.json
```

Das Ergebnis ist ausdrücklich nicht auf iPhones installierbar. Der Helfer erteilt
auch nach erfolgreichem Bau keine funktionale Releasefreigabe. Erst nach Schließen
der Funktionslücken, erfolgreichen nativen Prüfungen, bestätigter Signierung und
einem geprüften Export darf eine IPA beziehungsweise TestFlight-Version folgen.
Die vorhandene Android-APK 0.1.42+43 und ihre Signatur bleiben dabei erhalten.
