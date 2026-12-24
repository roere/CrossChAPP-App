# Android and F-Droid reference builds

Version comes from pubspec.yaml: currently 0.1.44+45, package
de.koenigsforst.bni_app. The regular Cloud release and Google-free F-Droid
reference are separate build variants with the same developer certificate.
The signed reference and exact recipe are attached to the GitHub release;
official F-Droid catalog inclusion is still pending. Unsigned local output
must be signed with your own private key before installation.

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

Google-free edition (no Google Nearby or Cloud updater, unsigned output):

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

For byte-for-byte reproduction of the published reference, use the complete
`de.koenigsforst.bni_app.yml` and `fdroid-build.patch` attached to release
0.1.44. The patch also disables JNI build-ID generation before compilation.
The recipe builds at `/tmp/crosschapp-fdroid-build` with its Pub cache inside
that fixed directory. It removes unused package example projects and scans
the remaining dependency sources. It does not patch compiled native binaries.
Sign a reference using Android Build Tools **34.0.0** `apksigner`; newer
versions have a documented incompatibility with F-Droid signature copying.
Never include the private signing key in a source or metadata submission.
See [F-Droid's reproducible-build guidance](https://f-droid.org/docs/Reproducible_Builds/)
for the signing-tool and embedded-path requirements.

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

Two fresh local release builds are byte-identical, including a rebuild using
the exact recipe commands with the system OpenJDK 21 and build caching disabled.
F-Droid's signature-copy verification passes against that independent rebuild.
The reference was signed using the existing privately held Android debug
certificate. Do not use the Google-enabled Cloud APK as a reference binary.
`Binaries` and `AllowedAPKSigningKeys` in the proposed metadata retain this
certificate and prohibit a fallback to an incompatible signing key.
GitLab CI results and maintainer review are tracked in
[merge request 64027](https://gitlab.com/fdroid/fdroiddata/-/merge_requests/64027).
Official build-server reproduction and catalog inclusion remain pending. See the
release's `validation.json` for the precise local results.
