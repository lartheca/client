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
The embedded Flutter player uses media_kit and bundled libmpv, rather than
AVPlayer. Automatic mode prefers the original video (including Matroska/MKV)
and advertises common software-decodable codecs, up to 2160p/4320-line input
as allowed by the server policy. HDR capability is not advertised automatically
until display and rendering behavior are verified. Explicit Direct Play
remains available. Hardware decoding is requested with auto-safe.

For automatic playback, the server selects Direct Play, Direct Stream, or HLS.
Startup incompatibility can retry a permitted conversion mode; authentication
failures and mid-play interruptions are not bypassed. A saved position first
attempts a local seek in the original file, with a server start offset used for
transcoding when needed. Manual H.264 and HEVC HLS quality is available from
360p to 1080p, with an optional bitrate limit. Adaptive H.264 (MPEG-TS) and HEVC (fMP4) HLS use aligned
360p and higher-resolution variants.

Embedded audio and subtitle tracks can be selected in the player without
server conversion. Server-side track selection remains available before
playback and can trigger conversion; extracted WebVTT is delivered through
the same grant and follows the server-rebased timeline. PGS and VobSub may
be burned into non-adaptive SDR HLS starting at zero; original embedded
tracks remain preferable in Direct Play. Dynamic HDR and experimental GPU
pipelines are controlled by the server, not advertised as validated client
capabilities. The player records
absolute source progress per unlocked profile every 20 seconds when changed,
and on close or natural completion, only after playback has actually advanced.
The server must still accept the current profile unlock.

The native core binds a short-lived HTTP bridge to 127.0.0.1 only, on an
ephemeral port with a random per-playback path. It forwards only the selected
session's video ranges or HLS assets over the existing authenticated iroh
endpoint. Streaming credentials stay native and are removed from playlists.
The player closes the bridge and attempts to revoke the grant on exit.
No public HTTP endpoint, full-file download, or external player is used.
The macOS sandbox remains enabled.

After changing dependencies, run flutter pub get and rebuild the macOS app.
Validate dependency resolution and native library signing, original MKV
(H.264/HEVC), audio and subtitle selection, Direct Play without FFmpeg,
automatic fallback, HLS and fMP4, adaptive switching, seeking, fullscreen,
profile progress and denial, and closing/reopening playback. Native playback
and packaging still require end-to-end testing on macOS; integration is not a
release-readiness claim. Review the licenses of the bundled libmpv and FFmpeg
dependencies before distributing builds.

## API client

The API is defined by `contracts/openapi/lartheca.v1.yaml` in lartheca/server. `tool/generate_api.sh` generates the Dart client into `lib/generated/`. Until it is wired in, `lib/core/api/` contains a small hand-written client that must match the contract exactly.

## License

[MPL-2.0](LICENSE).
