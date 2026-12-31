# Data flows for F-Droid review

Connection diagnostics can include fixed failure codes, a local per-run attempt
number, initiator/acceptor role, execution and handshake states, bounded elapsed
times, byte/block counters and queue/buffer occupancy. These are captured at
connection start, successful authentication and the first failure of a stream.
They use the existing bounded beta-test uploads and central AppBase log storage.
Exception messages, stack traces and packet contents are not part of this snapshot.

From 0.1.67, fixed numeric raw fields also describe radio/listener/service state
changes, requested location intervals, fix age and accuracy, acceptance decisions,
original Android scan/advertisement error codes, first matching BLE signal strength,
and retry decisions. Power snapshots contain the operating system's battery
percentage, charging/plug state, power-save/idle state and battery-optimization
exemption. These are device-wide readings, not an app-specific energy measurement.
Coordinates, radio addresses, speed, contact fields and free-form error messages
are excluded. The app does not calculate usage statistics; analysis is central.

Raw state transitions use the existing encrypted diagnostic vault, bounded to
256 events and seven days, with explicit gap markers. Local writes batch raw
events for five seconds and do not start a network request per event. The existing
six-hour worker and ordinary upload opportunities send these records. Four of the
normal twenty daily reports are reserved for state records, with sixteen for
failure/success samples. Each report remains bounded to 80 events / 3,584 bytes.
An explicit operator quota reset grants a fresh budget and is consumed once by
compatible clients, preserving queued reports and the diagnostic pseudonym.
Prescribed server retry delays survive process restarts. Opt-out cancels delayed
jobs and clears the diagnostic vault; already transmitted requests cannot be recalled.
See [connection diagnostics](connection-diagnostics.md) for coverage limitations.

The availability choice in My Account is stored in the application's private
support directory, separately for each canonical account ID. Only a schema
version, account ID and status ID are saved. The option list is currently bundled;
the selected ID is synchronized over authenticated HTTPS to AppBase and exposed
in authorized profiles and current, consented Nearby search results. The optional
marker status uses the existing search authorization and expiry checks, with no
automatic full-profile fetch. Compatible local peers also include it in their
existing authenticated position response, expiring with that position; opening
a local profile transfers its current status over the same TLS connection.
Each extension is negotiated separately. Older peers keep the unchanged card
format; no status is inferred for them. Offline choices remain local and retry on
resume or the one-minute poll. This adds no location publication. Account-menu photos
reuse the existing owner-bound portrait cache. Map captions reuse already received
discovery and chapter data without loading additional member profiles.

CrossChAPP fetches public chapter meeting data from the configured AppBase
service at https://it.roederstein.de. New OpenStreetMap map tiles are requested
over HTTPS from OpenStreetMap servers; those services receive normal connection
metadata. The visible OSM attribution remains in the map.

Account-based features require a released AppBase account. Login credentials
are sent over HTTPS to AppBase, which issues an app session. Session/profile
storage uses Android Keystore and authenticated encryption in app-private
no-backup storage. Optional saved login is separate. Logout clears member
state and its photo cache while retaining only explicitly saved login data.

Location permission supports map centering and nearby distances. Sending a
location to the server is a separate, account-specific setting, initially off.
If enabled, a fresh position is sent to AppBase for short-lived nearby results;
the app does not intentionally record a position history. Local radio exchange
may share authorized identity/profile and fresh coordinates directly with peers
independently of the server-location setting, following the selected channels.
Short-lived device credentials are issued through the authenticated backend.

After selecting a profile, released contact fields and profile photo can be
loaded. A received photo takes precedence over its redundant image URL. Remote
photo fallback may make an HTTPS request to the photo host. Explicit contact
import hands the selected fields to the system contacts handler; dialing opens
the telephone app. Generic nearby notifications omit names and coordinates and
are optional with an account setting and a global minimum pause (currently
10 minutes).

Translation catalogs are bundled and fetched once after installation/update
from AppBase. A complete validated catalog is stored locally. Incomplete
downloads retain the previous complete catalog or bundled fallback.

The F-Droid edition contains no Google Nearby SDK and performs no Cloud APK
update checks or downloads. Software updates are handled by F-Droid. Technical
diagnostic exports are shared explicitly. Separately, the optional Betatest setting
(enabled only by a deliberate saved choice after notice acknowledgement) controls bounded
technical diagnostic uploads as described below.
There is no analytics or advertising SDK intentionally included.

The member service is currently tied to this AppBase instance. The server and
BNI Connector remain private, as explicitly requested by the project owner;
they are not part of this app source release. Proposed TetheredNet / NonFreeNet
labels describe this service dependency for F-Droid review. The original app
artwork is included under Apache-2.0; see BRANDING.md. Trademark rights remain
separate from copyright licensing.

Publisher and person responsible for data protection: René Röderstein.
Public contact: admin@roederstein.de. The retained server-side data and final
public privacy-policy location must still be confirmed before submission.
This document describes behavior for review and is not the final legal notice.

Contact actions use only the selected, currently authorized profile. A mail tap
passes the released mailbox to an installed mail composer. WhatsApp and Signal
taps pass an offline-normalized mobile number to the installed messenger; there
is no background contact upload, messenger SDK or automatic message sending.
National phone numbers require the profile country; viewer language is not used
to invent a country. The messenger decides whether the recipient can be reached.

Chapter-wide contact export uses only the currently authorized roster, independently of the visible search filter. The user chooses import through the system contacts app or saving a vCard through the system document picker. The app does not directly write the address book and requests no contacts or storage permission. Authorization is checked again after loading photos and before handing off data. Temporary import files are confined to the existing narrow FileProvider cache and expire after 30 minutes. System-imported contacts and explicitly saved files are controlled by their destination app.

Automatic discovery permission requests are remembered per installation without account data, excluded from backup. An update does not repeat a denied request; the user can retry in the discovery settings or open Android settings. Brief inactive-but-visible system overlays retain the existing selection; actual backgrounding still clears nearby profile selection.

The owner profile endpoint returns the complete available personal profile and current Chapter custom fields separately from its public member projection. The owner-only section is stored in the encrypted account vault and displayed in grouped private sections. It is not used for contact export, member tiles or radio payloads. The public projection follows the Chapter member release field selection, including contact email and category; email is never substituted from a login identifier. Compatible local peers negotiate an optional bounded public-fields extension when a profile is selected. Legacy contact-card and credential formats remain unchanged.

The owner contact QR contains only released contact fields and a portrait URL. If the full card exceeds QR capacity, the owner can explicitly share the complete VCF using the system share sheet or save it. CrossChAPP does not select a recipient or send the file automatically. The share uses a temporary read-only FileProvider grant on Android and does not request address-book permissions.


With the personal CrossChAPP superadmin grant, an on-device encounter timeline
retains authenticated people for ten days (assets/config/encounters.json).
It stores only the latest encounter per canonical person, the name and Chapter,
last-seen time and a read marker. Continuous observations do not create repeated
alerts; a new encounter is recognized after ten minutes without detection.
Both intervals and the maximum retained person count are configurable.
Unassigned radio devices never enter this history. Coordinates, session tokens
and radio addresses are not written to the encounter journal. On Android the
existing discovery service can record authenticated local or server observations
while it is running in the background, independently of notification consent.
The journal uses the existing device-bound encrypted member vault and is excluded
from backup. Logout/account change or confirmed grant withdrawal clears it.
Opening an encounter may fetch its current profile through the separately granted
Chapter reader. Only that selected public projection is cached; private owner
fields are excluded. Photo URLs can be fetched on display. The app does not fetch
all nearby full profiles for recording encounters. This feature does not upload
an encounter history to AppBase.
Automatic My Chapter roster sync runs only when the last successful retrieval is
at least one hour old. Session and access checks are independent, and manual
refresh remains immediate.


Android also keeps a minimal encrypted technical contact receipt for every signed-in
account: the authenticated member identifier and encounter/last-observed times.
These receipts confirm successful local storage before connection energy savings
are allowed. They contain no name, Chapter, profile, photo, coordinates or radio
address, are limited to 1000 entries and expire after 24 hours when the journal is
next accessed. Logout clears them. They do not grant access to the separately
restricted encounter timeline and are not uploaded to AppBase.

## Optional beta diagnostics (Android)

Admin → Development → Betatest starts disabled. From Build 72, only deliberate
activation with the current notice acknowledgement enables collection. Legacy
automatic true values are not migrated as consent. Saved current-version choices
survive updates.
The setting is stored per account on this installation and can be disabled at any
time. When enabled it permits technical event
categories, relative timings, app/build/Android version, manufacturer/model and
permission/channel booleans to be sent over authenticated HTTPS to AppBase.
There is no third-party telemetry SDK or automatic transfer to an AI service.
Names, contacts, photos, coordinates, radio/network addresses and raw exception
messages are excluded. Authentication can associate a report with its account;
these reports are pseudonymous, not anonymous. Rotating random device IDs and
per-connection operation IDs allow comparison only where both phones have beta diagnostics enabled.
The report and configuration use the same AppBase app-session authentication;
no common upload secret is included in the APK.

The normal budget is 20 compact reports per account/device and UTC day; an
explicit operator reset grants a fresh budget as described above. Repeated
failure categories are suppressed for ten minutes. Successful selected-profile
flows are sampled, rather than uploading all observations. Each report is at
most 3584 bytes and 80 enumerated events. Up to 64 reports are kept for at most
seven days in the Android Keystore-protected, no-backup vault. Network failure
retries the same report ID with backoff; the server acknowledges idempotently.
Opt-out, logout or account/session replacement stops future sends and clears
pending local reports. A request already transmitted cannot be recalled.

The server retains reports for at most 14 days, with hourly physical cleanup.
Only administrators granted crosschapp.diagnostics.read can view/copy the
central paged log table and entry details in Chapter Manager → CrossChAPP. Server operators
can remove a device's reports explicitly; per-day quota counters are retained
until expiry to prevent deletion from bypassing the upload limit. There is no
public report endpoint. System → Webservices can disable intake centrally.
The publisher and contact above handle requests about retained reports.


## Privacy notice and choices (from Build 72)

The full user notice is maintained in the central AppBase translator for German,
English and Spanish and bundled in every release. See PRIVACY-NOTICE-de.md,
PRIVACY-NOTICE-en.md and PRIVACY-NOTICE-es.md. The login checkbox is initially
unchecked and independent of saved credentials. Enter-key submission has the
same guard. Reading the notice never accepts it. Acknowledgement is recorded
against the authenticated account, approved document hash, language and server
time before the new session becomes visible to member/discovery listeners.

The notice acknowledgement itself never enables beta diagnostics. A later
deliberate saved beta checkbox records that choice under the same notice. There
is no second beta consent window. Existing sessions without acknowledgement can
confirm the same general notice from My Account or when first selecting beta.
Native background entry points require the current-version acknowledgement and
explicit beta marker. Server intake separately requires both account records.
Opt-out stops local diagnostics immediately, including when offline; a failed
server update is reported and can be retried by saving the disabled choice again.
No new diagnostic events, upload quotas, radio permissions or network polling
were added for consent records. Evidence contains no IP, device ID or token.
The approved public texts are archived by hash, and account deletion cascades
to its latest per-purpose acknowledgement/choice records.
