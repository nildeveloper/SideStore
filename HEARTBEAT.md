# SideStore Heartbeat (experimental)

Upstream SideStore is intact. Apply the reviewed Lockdown heartbeat patch to
the pinned Minimuxer submodule only during builds. No kxbuild, replacement
binary, separate Minimuxer fork or paid Apple developer account is required.

## Source and attribution

- SideStore base: `4f3d18d98c5fbee72c80f787ceb2e8e09ded60a6`
- Minimuxer base: `12be70dc2627307a16bfd2dc7a009080d5bec909`
- Original: [iosxqpa/SideStore patch 0001](https://github.com/iosxqpa/SideStore/blob/heartbeat/patches/minimuxer/0001-idevice-keep-a-lockdown-heartbeat-session-on-iOS-16-.patch), iosxqpa, 2026-11-27, blob aa683b544bffa0bc930a7ca75c6bc8e86faf72db.
- Related: [#1406](https://github.com/SideStore/SideStore/pull/1406), [#1626](https://github.com/SideStore/SideStore/issues/1626), [#1714](https://github.com/SideStore/SideStore/issues/1714).
- Retain upstream licenses and notices; modified source is available in this patch.

## Behavior

The Lockdown IDevice gateway shares one on-demand heartbeat transport across
active service leases and explicit heartbeat calls. Require a first successful
Marco/Polo before dependent services start. All active leases prevent expiry;
the 60-second idle grace begins after the final lease returns. An FFI receive
already in progress can delay idle shutdown. Invalidation marks the old
worker unavailable; a replacement must wait until transport cleanup finishes.
Capture endpoint and pairing bytes for the worker, not a mutable FFI pointer.
An unexpected disconnect fails waiting calls; a later operation may open a
fresh heartbeat. Do not automatically replay side-effecting operations.

RSD/RPPairing and the libimobiledevice backend are unchanged. The explicit
Lockdown heartbeat path waits for a fresh beat on the shared worker to
preserve cadence and avoid competing sessions. Personalized DDI mounting
also takes a Lockdown lease. No artificial DDI mount or new permissions.
The gateway reports readiness failures explicitly, but SideStore may still
wrap them as InvalidVPN. Background suspension, compatibility and battery
impact remain device-validation items.

## External profile expiry sync

My Apps pull-to-refresh also reads installed profiles through the existing Misagent API when the device is reachable and idle. It only advances stored dates for matching cached signing identities, including extensions; missing or ambiguous evidence leaves dates unchanged. This does not renew profiles, install apps or prove that iOS accepts a particular signature. The self-app may need a new pull after relaunch because upstream reconciles it from its embedded profile.

Synced upstream SideStore `613382511840fe3a8bcbb604eeb16edee492ce8e` and Minimuxer `f7799c48a95a09ec4c94a8df58b0a55e0d8bb2bb`; original heartbeat patch attribution above is unchanged.

## Build

Enable Actions in the fork if necessary. Push to `heartbeat` to build on
`xcode-27` with Xcode 27.2 and the official Makefile (including widget and
SideBackup). The read-only build job and separate release job use the
repository token; no cross-repo secrets. Releases are experimental
prereleases containing IPA, SHA-256 and build provenance. Re-sign before
installation via iLoader. Workflow dispatch requires the workflow on the
default branch; while `develop` is untouched use a push to `heartbeat`
or rerun an existing workflow.

Keep `develop` aligned with official `develop`, merge changes into
`heartbeat` manually for now. Never use `git submodule update --remote`.
If the patch fails its apply check, stop and review upstream instead of
publishing an unpatched IPA. Remove it when upstream fixes and device
validation confirms the issue. Automatic sync/default-branch changes are
out of scope for this initial commit.

## Validation

CI executes Foundation-only state tests (readiness, shared worker, active
and idle lifetime, invalidation, transport failure, timeout), checks forward
and reverse application, compiles the complete app and verifies IPA contents.
Device acceptance still requires iOS 17.3.1 without computer/iLoader:
refresh SideStore and another app, install an app, repeat after idle,
backgrounding and relaunch; check logs and battery. Test JIT and RSD if
available. No device test is claimed.
