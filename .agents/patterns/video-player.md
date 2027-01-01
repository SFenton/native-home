# Video player

> **What:** generic `stream@1` pooling and the non-interactive `video` picture surface. **Read when:** touching streams, artwork, player actions or PiP.

- `StreamPool` keys live sessions by server, entity and ordered transports only when transports exist; poster-only sources are independent. `StreamLiveModel` owns first-frame timeouts, 2–32 second retry, an 8 second stall watchdog and last-frame hold.
- `UKStreamVideoView` is a pure picture surface. `OnScreenMonitor` owns visibility; hidden streams pause after four seconds. The parent stack owns taps, actions and accessibility. Sound ownership belongs to the surface that unmuted; closing it mutes without affecting another surface.
- `stream@1` supports go2rtc and WHEP WebRTC, HLS, MJPEG and gateway RTSP. Authenticated `path` requests remain same-origin and refuse redirects; external `url` requests never receive credentials or cookies. HLS may upgrade to the preferred transport without blanking.
- `player` supports mute, unmute, save-frame, start-pip, stop-pip and retry. Snapshot saving requests add-only Photos permission on tap; posters use the authenticated image pipeline. PiP holds a pool lease and is unavailable on MJPEG, simulator and unsupported devices.
- Generic `overlay`, `stack` and `bound-control` compose the tile and viewer chrome in Studio. The native app owns no camera modal presentation policy or per-entity uniqueness rule.
- Tests: `StreamStateTests`, `StreamPoolTests`, `CameraUpgradeTests`, `UKHostedStreamTests`, and Studio's byte-identical contract corpus.
