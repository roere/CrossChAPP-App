# LAN socket diagnostics

Failed LAN connection attempts record elapsed time plus fixed numeric socket
phase, error class, errno, address count and attempts. The original socket error
is retained across candidate addresses. A zero-address result has its own code.
No addresses, exception messages or packet data are recorded. The V4 extension
is additive; queued reports and legacy codes remain valid. Missing Wi-Fi network
and unavailable Wi-Fi Aware now have separate radio-state codes 13 and 14.
Reports remain raw events using the existing upload size and daily limits.
