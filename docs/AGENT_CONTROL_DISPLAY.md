# Agent Control read-only display

The native standalone monitor follows the shared navy/cyan/violet live/ambient
references using the existing Codex monitor bridge. The large count is scoped to
visible bridge chats. Attention stays prominent while other chats run. Stale and
unavailable observations are labelled; empty results do not imply all desktop agents
are idle. A quiet clock appears for fresh visible chats with no running/attention or
unknown states; otherwise the clock is accompanied by an explicit activity warning.
Tap a chat row to see its full reported detail, source, and status from the selected
snapshot. The details dialog is local to the tablet.

Codex 5-hour and weekly cards emphasize remaining quota, including matching progress
bars and accessible remaining-value labels. Reset countdowns/exact local times stay
available. Missing readings have no progress fill.

The display keeps local time and a short date in a compact toolbar with Monitor source
and Exit. When both Agent Deck sources report fresh, complete activity with no running
chats or alerts, the display alternates between Codex quotas and OpenRouter credits
every 15 seconds. Either page can be selected directly and rotation can be paused.
Running chats, attention alerts, and incomplete activity reports interrupt rotation.
The display and pixel-shift timers pause in the background and stop when leaving the
display. Landscape control mode retains HID controls and its monitor layout.

Existing HID connections, mappings, approvals, host microphone gestures, bridge
credentials, native provisioning and transport behavior are unchanged. Ambient denotes
an idle UI, with BLE transport work deferred. A generated local horizon raster is
bundled with the app, not downloaded at runtime. No new dashboard network/auth path is
introduced. Formatting/analyzer/widget tests and debug build evidence are recorded in
the workspace candidate report; physical tablet acceptance remains separate.


Standalone display permits the platform's portrait and landscape orientations after
loading its saved mode, including on cold start. Returning to the controller restores
its landscape policy. This distinction is checked at the app navigation/platform
boundary, rather than inferred from portrait-only widget layout tests. Device evidence
and APK identity are recorded separately from this behavior description.

## Monitor sources and LAN discovery

The monitor reads one of two separate read-only contracts. They are never mixed, and
each has its own endpoint and validating parser:

- **FNK0104B bridge** — `GET /v1/status` with the shared `X-Monitor-Key`. Enter the
  address manually: the bridge advertises no DNS-SD record. This source also carries
  the explicit follow-up prompt path (`POST /v1/commands/text`), which stays on the
  bridge only.
- **Agent Deck (LAN)** — `GET /api/snapshot` over the HTTPS origin the service publishes
  in its DNS-SD TXT record. It is read-only and carries no key, so prompt delivery and
  approvals are unavailable while it is active. Codex quota, Codex and T3 Code entries
  and source health are normalized into the same monitor model. The standalone display
  also reads `GET /api/credits` from the same verified HTTPS origin at most once per
  minute in the foreground. This independent USD balance stays separate from Codex
  quota, with unavailable and stale balances labelled. The OpenRouter key stays on
  the Agent Deck server. The legacy FNK0104B bridge displays Codex quotas only.

`Monitor source` offers a bounded DNS-SD browse (`_http._tcp`, one shot, foreground
only, never in the background). Results are untrusted endpoint candidates: the instance
name, host and port identify nothing, a service without a public HTTPS origin is shown
as unsupported, and nothing is saved until the user picks a candidate and that origin
answers the Agent Deck contract over verified TLS. No credential is ever sent to a
discovered name, and the bridge key is never stored for a read-only source. Manual
entry remains the fallback when nothing is advertised, which is also the only way to
reach the bridge contract.

A browser tab cannot browse DNS-SD; this discovery is native and applies to the
installed app only. Choosing either source changes display data only; HID transport,
mappings, approvals and host microphone gestures keep their existing behavior.
