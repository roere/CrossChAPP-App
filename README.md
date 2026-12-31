# CrossChAPP

Maintainer and contact: René Röderstein, admin@roederstein.de.

Android downloads: [release folder](https://cloud.roederstein.de/index.php/s/HCCHpyrrJRDHKYN).
The existing [own F-Droid repository](https://bni.crosschapp.de/fdroid/repo/) is
separate from the official F-Droid catalog. Inclusion has been requested in
[merge request 64027](https://gitlab.com/fdroid/fdroiddata/-/merge_requests/64027).
The maintainer closed the request on 25 December 2026 because the app does not yet have more than six months of maintenance history. Cloud downloads and the own F-Droid repository remain available. The latest build recipe and signed reference are maintained in our fork.

Connection failures use fixed reason codes and bounded state snapshots, including attempt IDs available before authentication. [Connection diagnostics](docs/connection-diagnostics.md) describes the metadata and limits.

Beta diagnostics also provide bounded raw radio, location-listener and power-state
readings for central analysis. The app batches raw events without calculating usage
statistics, respects server retry delays and supports an explicit operator quota
reset without deleting pending reports. No extra Android permissions are required.

CrossChAPP displays BNI chapter meetings on an OpenStreetMap map and lets
authorized members find and exchange released contact profiles with nearby
members. Meeting filters combine weekday, early/late time and online format.
German, English and Spanish translations and round flag artwork are bundled for offline startup and synchronized together with AppBase. The closed language selector shows only the current flag. Its menu lists aligned language names, with a round flag only beside the active language, which is marked in bold. The icon has a subtle raised appearance.
The account menu uses the owner's cached portrait when available. My Account
offers an account-scoped availability choice stored locally; its option source
can later be supplied by AppBase. All read-only Chapter and nearby profiles use one shared view for photos,
released fields and actions. The selected status and icon appear beside the name,
including profiles opened directly from a map pin. Single nearby pins show the status icon using
optional metadata from the existing authorized search or authenticated local
connection. No full profiles are fetched for the map. Offline changes are queued
locally.
Individual nearby pins show the first displayed name and chapter with town,
subject to the same zoom and overlap rules as chapter captions. Person captions may overlap the own-location marker.

Nearby discovery supports BLE, Wi-Fi Aware, local WLAN/mDNS and Wi-Fi Direct
subject to device support and permissions. Optional mesh forwarding carries
encrypted end-to-end traffic. Chapter headings offer a whole-roster vCard export or system contacts import, independently of the search filter. Member tiles offer the same contact actions below the name. Contact import opens the system contact handler;
calling opens the telephone app. Released email addresses offer a mail action;
recognized mobile numbers offer WhatsApp and Signal actions. These open the
installed app for the selected recipient. Real radio behavior depends on actual devices.

The F-Droid build omits Google Nearby and the external Cloud update mechanism.
It uses the same package ID, shared version source and developer certificate as
the regular build. A signed Google-free reference APK and the submission recipe
are available in [release 0.1.58](https://github.com/roere/CrossChAPP-App/releases/tag/v0.1.58).
Starting with 0.1.45+46, releases use a new production signing certificate.
Users of earlier versions must uninstall once and install the new APK, then
sign in again. This deletes local app data; server accounts remain. Future
versions retain the new certificate. See the release validation report for
completed build checks. Current independent CI results are linked from the
[F-Droid submission](https://gitlab.com/fdroid/fdroiddata/-/merge_requests/64027);
the official catalog request is closed under the maintenance-history rule.

My Account loads the owner-authorized profile fields into a private, grouped view.
A separate public preview uses the same released field selection as Chapter member
profiles, including contact email and category. Private-only values never enter
contact exports or the local-radio profile extension.

With the personal CrossChAPP superadmin grant, two additional header actions
open Encounters and the currently empty Substitutions view. The encrypted local
encounter timeline keeps the latest meeting with each identified person for ten
days, uses shared Chapter member cards and date separators, and marks new or
repeated encounters with an unread count. Its retention and absence threshold
are configured in assets/config/encounters.json. My Chapter automatically syncs
at most once per hour; explicit refresh and session validation remain available.

## Build and privacy

[Build instructions](docs/BUILDING.md), [data flows](docs/PRIVACY.md),
[third-party notices](THIRD_PARTY_NOTICES.md).
Public chapter viewing needs Internet access for new map tiles and data.
Member features need an authorized AppBase account; there is no public demo
account. Accounts, connector memberships and personal contact data are not
part of this source distribution. No new test accounts are created by the build.

The Android application is maintained. The iPhone port is work in progress,
has not been compiled or tested with Xcode, and has no distributable IPA.
If the source checkout contains ios/, read ios/IMPLEMENTATION_STATUS.md and
docs/ios-build.md before attempting a native build. Local-radio support on
iOS is not implemented. Both platforms use pubspec.yaml for their version.

## Licensing status

The original application code uses [Apache-2.0](LICENSE); see
[LICENSING.md](LICENSING.md) and [NOTICE](NOTICE). Third-party
components keep their existing licenses. The original CrossChAPP communication
mark replaces all previous tree/crown/chapter logo images. See
[branding provenance and usage](docs/BRANDING.md). References to BNI identify
the intended network; no trademark ownership or official endorsement is claimed.

The map, My Account, My Chapter and Admin menu offer the signed-in owner’s contact QR action. The full-screen QR contains the released contact fields as an offline vCard, with a portrait URL. Cards exceeding QR capacity can be shared through the system share sheet or saved completely as VCF, without silent truncation. Private-only profile fields and app credentials are excluded.

Empty fields are omitted from foreign profiles and member tiles. An open nearby profile is reloaded when its initial presence deadline expires while fresh authenticated local fixes keep the person available. Actual loss of presence or account access still removes the profile.

Connection establishment takes priority over energy saving until the authenticated
encounter is confirmed in encrypted local storage. Discovery for new people
continues independently of existing contacts. See the [complete connection
strategy](docs/verbindungsstrategie.md), also available via the information icon
beside Connection strategy in the app's Admin menu.

The login requires an unchecked privacy-notice acknowledgement before sign-in.
The complete German, English and Spanish notices are in the central AppBase
translator and bundled for offline reading. Acknowledgement does not enable beta
diagnostics: a later deliberate saved beta checkbox makes that optional choice,
without another beta consent dialog. Older automatic beta defaults are inactive.
See [privacy notice](docs/PRIVACY-NOTICE-en.md).
