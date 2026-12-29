# Third-party components

Original CrossChAPP code: Apache-2.0. No third-party component is
relicensed by this document. Keep the original copyright/license notices.

Locally maintained adaptations:

| Component | License | Source files / notice |
| --- | --- | --- |
| nearby 0.2.2 BLE scan coordinator, Navideck | BSD-3-Clause | NearbyScanCoordinator.kt; android/app/src/main/assets/third_party_licenses/nearby.txt |
| Bonsoir 7.1.4 Android NSD lifecycle, Hugo DELAUNAY | MIT | LocalNsdDiscovery.kt; android/app/src/main/assets/third_party_licenses/bonsoir.txt |
| Bitchat Android capability and ingress helpers | MIT | AwareRadioTransport.kt, IngressLinkPolicy.kt; android/app/src/main/assets/third_party_licenses/bitchat.txt |
| flutter_mesh_network comparison/reference material | MIT | No package dependency; retained notice in android/app/src/main/assets/third_party_licenses/flutter_mesh_network.txt |

Flutter and Dart package licenses are copied byte-for-byte from the resolved
package versions to LICENSES/dependencies/. The accompanying inventory records
version and license-file SHA-256. It includes platform-specific transitive
packages, not all of which ship in the Android APK. Flutter localizations uses
the Flutter SDK root BSD-3-Clause license. sky_engine contains an aggregate of
many notices; it must not be described as a single MIT-licensed dependency.

Key dependencies: Flutter/material_ui/flutter_map and platform plugins
(BSD-3-Clause), http (BSD-3-Clause), latlong2 and material_color_utilities
(Apache-2.0). Native Android dependencies include AndroidX WorkManager
(Apache-2.0) and Bouncy Castle (MIT-style Bouncy Castle license). Full native
resolved dependency/POM inventory is part of the local submission review.
It is exported as LICENSES/native-license-inventory.json. License/notice files
present in the resolved JAR/AAR artifacts are retained under LICENSES/native/.
Guava inherits its Apache-2.0 declaration from the recorded parent POM; Flutter's
generated Maven POMs rely on the separately retained SDK/engine notices.

phone_numbers_parser 9.2.6 (MIT, Cedric Vanden Bosch) provides offline phone
number classification. Its exact package license is retained with the other
dependency notices. No WhatsApp or Signal SDK is linked; contact actions hand over
to the user's installed messenger after an explicit tap.

Google Play Services Nearby is proprietary and excluded from the F-Droid build.
Its source adapter is removed before the F-Droid scan/build; the library is not
downloaded or packaged in that build. The regular Cloud build remains separate.

Map data: OpenStreetMap contributors, ODbL 1.0; displayed map tiles retain their
visible attribution. This does not relicense the map tiles or logos as code.
The previous BNI / Königsforst tree/crown/chapter artwork is not included.
The original CrossChAPP communication mark is generated artwork. The current
variant 2 adds the unmodified official BNI wordmark from the BNI Brand Standards
Manual, page 4: https://www.bnibranding.eu/resources/BNI-Brand-Standards-Manual.pdf .
That third-party wordmark is not relicensed by the app's Apache-2.0 code license.
See docs/BRANDING.md for the retained variants and their provenance.
Third-party BNI trademark rights are not granted by Apache-2.0.

qr 4.0.1 (BSD-3-Clause, the Dart QR project authors) encodes the offline contact QR code. Its exact package license is included in LICENSES/dependencies/qr.txt.
