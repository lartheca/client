# Lartheca Client

Native apps for [Lartheca](https://github.com/lartheca), the self-hosted media server.

One Flutter (Dart) codebase for Android, iOS, macOS, Windows and Linux, with native modules where the platform requires it, and a dedicated Swift app for Apple TV. Design and decisions: [lartheca/docs](https://github.com/lartheca/docs) (ADR-0007, ADR-0008, ADR-0011).

**Status (2026-12-10):** development alpha, draft [PR #3](https://github.com/lartheca/client/pull/3). Native macOS pairing, bootstrap, persistent sign-in, PIN unlock, branding and provider credential administration locally demonstrated. TMDB discovery is implemented but awaits graphical validation. Native playback and other platforms are not release-ready. V1 target: 2026-12-30, conditional on release gates. See [development status](https://github.com/lartheca/docs/blob/docs/contributor-progress/development-status.md).

## Layout

```
lib/
  main.dart, app.dart     Entry point, router, theme
  core/                   API client, configuration, providers (Riverpod)
  features/               One folder per screen or flow
  shared/                 Widgets and helpers used by several features
  generated/              API client generated from the OpenAPI contract (git-ignored)
native/                   Platform channel modules (Swift, Kotlin, C++), documented
tvos/                     Swift app for Apple TV (ADR-0008)
test/                     Unit and widget tests
integration_test/         On-device tests
tool/                     Developer scripts
```

## First-time setup

macOS and iOS platform projects and the Dart lockfile are committed. The other platform builds require separate setup and verification. On macOS, install the pinned Rust toolchain, CMake, Flutter and Xcode; the build embeds the Rust C ABI library through tool/build_macos_core.sh. Configure local Apple Development signing and Keychain capabilities for the sandboxed app. Never commit personal signing team settings. A clean-machine signing workflow still needs validation.

## Develop

```sh
flutter pub get
flutter analyze
flutter test
flutter run            # pick a device
```

To test the native macOS app, run the matching server development branch and enter its iroh setup or pairing ticket. The app persists a sanitized server locator, device identity and opaque session in Keychain, not passwords or PINs. The legacy direct-HTTP scaffold exists only for explicit tests; plain HTTP is not the native production transport. Use `flutter run -d macos` and see [testing instructions](https://github.com/lartheca/docs/blob/docs/contributor-progress/testing.md).

## Native video playback (development)

On macOS, open an available film or episode from Libraries and choose Watch.
Automatic mode advertises conservative SDR H.264/AAC capabilities; the matching
server chooses direct play, direct stream, or HLS. Manual H.264 and HEVC HLS
quality is available from 360p to 1080p, with an optional bitrate limit.
Adaptive H.264 HLS uses the server's aligned 360p and higher-resolution variants
(480p, 720p or 1080p). The source must be at least 480p.

The probe endpoint supplies absolute stream indices for selecting audio and
supported text subtitles before playback. The bridge accepts only the granted
WebVTT resource and generated video assets. Extracted WebVTT is displayed as
plain text and uses the server-rebased timeline when resuming. Image subtitles,
original ASS/SSA styling, Dolby Vision and HDR10+ are not advertised.

Saved progress is read with the current profile unlock. Direct Play seeks in
AVPlayer; automatic and HLS modes can start encoding from the requested source
offset. Direct Stream does not accept a nonzero server offset. The player
periodically sends absolute source position (every 20 seconds when changed)
and saves on close or natural completion. The server still requires a valid
profile unlock for progress writes; expired or denied unlocks cause a visible
save error, not a local success claim.

The native core binds a short-lived HTTP bridge to 127.0.0.1 only, on an
ephemeral port with a random per-playback path. It forwards only the selected
session's video ranges or HLS assets over the existing authenticated iroh
endpoint. Streaming credentials stay native and are removed from playlists.
Closing the player aborts the listener and attempts to stop the server session.
No public HTTP endpoint, full-file download, or external player is used.

Validation before release: test direct play on compatible MP4, direct stream on
H.264 MKV, H.264 and HEVC HLS, adaptive switching, selected audio, plain text
subtitles including nonzero HLS starts, absolute profile progress, profile
denial, session closure, pause/seek/volume/fullscreen, and network interruption.
Requires the server contract including progress, adaptive HLS and rebased
WebVTT (server commit 7015110 or later), a configured engine, and FFmpeg for
remux/transcode. Native macOS playback and the above paths still need end-to-end
validation; implementation is not a release readiness claim.

## API client

The API is defined by `contracts/openapi/lartheca.v1.yaml` in lartheca/server. `tool/generate_api.sh` generates the Dart client into `lib/generated/`. Until it is wired in, `lib/core/api/` contains a small hand-written client that must match the contract exactly.

## License

[MPL-2.0](LICENSE).
