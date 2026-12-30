# LAN socket diagnostics

Failed LAN connection attempts record elapsed time plus fixed numeric socket
phase, error class, errno, address count and attempts. The original socket error
is retained across candidate addresses. A zero-address result has its own code.
No addresses, exception messages or packet data are recorded. The V4 extension
is additive; queued reports and legacy codes remain valid. Missing Wi-Fi network
and unavailable Wi-Fi Aware now have separate radio-state codes 13 and 14.
Reports remain raw events using the existing upload size and daily limits.


## Endpoint refresh and V5 raw diagnostics

A refused, unreachable or timed-out TCP endpoint is marked stale. Before the
next attempt, only that service is resolved again through the bounded NSD
queue; the existing 2/5/10-second first-contact retry policy stays in force.
No global discovery restart or Bluetooth pause is added. Late callbacks and
lost service announcements cannot revive a discarded resolution. The raw
`endpoint_refreshed` event records whether port/addresses changed, never their
values. Resolution failure stays pending for the normal per-peer retry.

V5 adds `upload_rejected` (HTTP status, fixed reason, rejected schema/event/byte
counts) and `app_usage_sample`. Older frozen V1-V4 reports are unchanged and
remain accepted. Rejected bodies and messages are never retained. The server
returns only a fixed diagnostic reason for schema/raw/context validation.

The existing opted-in upload worker reads only its own Android UID counters,
at most once per 30 minutes and without extra requests, timers or permissions.
Fields: monotonic device elapsed time, process CPU milliseconds, system-reported
UID CPU/battery interval/Wi-Fi running and scan milliseconds, and available
Bluetooth/Wi-Fi/mobile energy estimates in mA*ms. Missing/out-of-range readings
are -1, not zero. Raw 64-bit counters up to 2^53-1 are preserved exactly. No
local subtraction, statistics or computed app battery percentage. Counter
reset/battery-stat windows must be handled centrally; these are neither a
measured total app energy figure nor the battery percentage in Android Settings.
The deprecated, vendor-unreliable CPU power estimate is deliberately omitted.

References:
https://developer.android.com/reference/android/os/health/SystemHealthManager#takeMyUidSnapshot()
https://developer.android.com/reference/android/os/health/UidHealthStats
