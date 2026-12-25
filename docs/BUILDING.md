# Android and F-Droid reference builds

Version comes from pubspec.yaml: currently 0.1.46+47, package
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

Both variants produce unsigned release APKs. Sign externally using your private
release keystore; Gradle never falls back to a debug key. For example, with
CROSSCHAPP_STOREPASS set privately in the environment (do not commit it):

```sh
apksigner sign --ks /private/path/release.p12 --ks-key-alias crosschapp-release \
  --ks-pass env:CROSSCHAPP_STOREPASS --key-pass env:CROSSCHAPP_STOREPASS \
  --out CrossChAPP-signed.apk build/app/outputs/flutter-apk/app-release.apk
apksigner verify --verbose --print-certs CrossChAPP-signed.apk
```

Starting with 0.1.45+46, the official maintainer release certificate SHA-256 is
725070398f1ec9688dafb2cd777dd2a6fce70084fbab0940711627d067cdf8b4.
Earlier releases used a privately held debug certificate. Existing installations
must be uninstalled once before installing build 46: local data is deleted,
server accounts remain and require signing in again. All future maintainer
releases use the new release identity. Private keys are never in this repository.
Independent forks must use their own signing identity.

Google-free edition (no Google Nearby or Cloud updater, unsigned output):

```sh
flutter pub get --enforce-lockfile
export ORG_GRADLE_PROJECT_crosschappFdroid=true
export ORG_GRADLE_PROJECT_crosschappGoogleNearby=false
flutter build apk --release --dart-define=CROSSCHAPP_FDROID=true
```

The native F-Droid flag forces Google Nearby off. Release signing is always external.
It also disables Cloud update requests and old persisted update workers. The
Dart flag removes the Google option and Cloud update controls from this edition.
Keep both flags together. Both editions use the same release certificate and package ID.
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
0.1.46. The patch also disables JNI build-ID generation before compilation.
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

The Android manifest explicitly sets EnableHcpp=false, preserving the previously
used rendering mode independently of Flutter's checkout channel. An SDK cloned
by CI can otherwise have a different default from the same commit tagged stable.
This affected the previous reference's manifest and is fixed in the source.
Do not override this setting on the command line when reproducing the release.

All nine jobs in [F-Droid CI pipeline 3245307364](https://gitlab.com/roere/fdroiddata/-/pipelines/3245307364)
passed for metadata commit 0772791736ec81dca71780f4bfe1584d0a7a5e0f.
The independent clean build successfully verified against the signed reference
and its allowed production certificate; the actual APK policy check also passed.
The release's validation.json records the completed checks and test limits.
[Merge request 64027](https://gitlab.com/fdroid/fdroiddata/-/merge_requests/64027)
still awaits maintainer review and official catalog inclusion. Do not use the
Google-enabled Cloud APK as a reference binary. Binaries and
AllowedAPKSigningKeys retain the production certificate for future builds.
