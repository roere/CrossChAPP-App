# Android build, local official F-Droid candidate

Version comes from pubspec.yaml: currently 0.1.44+45, package
de.koenigsforst.bni_app. This unsigned candidate is not the published Cloud APK.
Do not distribute an unsigned candidate as an installable update. The regular
signed release and the official F-Droid candidate are separate build variants.

Pinned environment for this preparation:

- Flutter 3.50.3, revision 493b58a7f990b9f69491a0116208c713946ece77
- Dart 3.14.3; pubspec.lock is mandatory
- OpenJDK 21, Gradle 9.5.0, Android Gradle Plugin 9.3.1, Kotlin 2.4.20
- Android platform 36, Build Tools 36.0.0, NDK 28.2.13676358; minimum API 24

No Android Studio installation is required. Set JAVA_HOME and ANDROID_SDK_ROOT
to your own JDK/SDK installation; put the pinned Flutter bin directory on PATH.
The preparation does not include local.properties, keys or developer caches.

Regular Android build (optional Google Nearby and Cloud updater):

```sh
flutter pub get --enforce-lockfile
flutter build apk --release
```

The current regular Gradle signing configuration uses the local debug keystore.
The maintainer's existing key is private and is not included in this repository;
a build on another computer cannot replace an installed maintainer-signed APK.
Choose your own signing/distribution configuration for independent forks.

Official F-Droid candidate (no Google Nearby or Cloud updater, unsigned):

```sh
flutter pub get --enforce-lockfile
export ORG_GRADLE_PROJECT_crosschappFdroid=true
export ORG_GRADLE_PROJECT_crosschappGoogleNearby=false
flutter build apk --release --dart-define=CROSSCHAPP_FDROID=true
```

The native F-Droid flag forces Google Nearby off and prevents release signing.
It also disables Cloud update requests and old persisted update workers. The
Dart flag removes the Google option and Cloud update controls from this edition.
Keep both flags together. No package ID or key migration is performed here.
Flutter writes the candidate under build/app/outputs/flutter-apk/.
Do not add --no-pub: Flutter 3.50.3 must regenerate release plugin registration
to exclude development-only integration_test. The enforced lockfile is checked
beforehand; verify it is unchanged after the build.

The fdroiddata recipe additionally removes android/app/src/google and the
play-services-nearby dependency line before scanning. This is the documented
source change for the F-Droid distribution, not a bypass of the scanner.
All BLE, LAN, Aware, Direct and mesh sources remain in the recipe.

Tests:

```sh
flutter test
flutter test --dart-define=CROSSCHAPP_FDROID=true test/fdroid_distribution_test.dart
```

The default test run checks the regular distribution. The second explicitly
checks the F-Droid UI and prevents Cloud updater calls. Android native tests
can be run with gradlew :app:testDebugUnitTest in android/ after configuring
Flutter/SDK paths; the submission report records the actual command/results.
These software tests do not replace real device radio tests.

Preserving the current developer signature in official F-Droid requires a
reproducible, Google-free signed reference APK and matching unsigned rebuild.
This has not yet been established. Do not insert the current Google-enabled
Cloud APK as the reproducible reference. The existing certificate is a privately
held Android debug certificate. Its private key must never be published.
Catalog inclusion itself does not require reproducible builds, but changing the
signing certificate would prevent updates of existing installations. The
requested submission therefore asks to retain the developer signature and
discloses the outstanding reproduction checks.
