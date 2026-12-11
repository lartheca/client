# Changelog

All notable changes to the Lartheca client are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/). Until 1.0.0, minor versions may contain breaking changes.

Every pull request that changes behavior, screens, supported platforms or dependencies adds a line under **Unreleased**.

## [Unreleased]

- Respect profile language for discovery and trailers, hide media sections without an accessible library, and expose acquisition opt-in with provider root folder and quality profile choices.

- Play trailers in a native macOS sheet with the official YouTube embedded player, explicit third-party playback consent and no external browser launch.

- Configure, test and remove acquisition service connections and qBittorrent from the administrator UI.

### Fixed

- Make acquisition integration cards actionable and explain the required server-side connection configuration.

### Added

- Current integration snapshot (2026-12-10): native macOS iroh pairing and Keychain sign-in, profile chooser, streaming/account/admin navigation, profile/account/device management, server branding and Theme Studio, provider credential cards with live connection tests, TMDB discovery/search/details. Local pairing, sign-in, branding and provider UI reported working. Latest discovery CI passed, graphical discovery pending. Arr menus are placeholders; playback and other platforms remain incomplete. Earlier entries describe their original stages.

- Flutter project skeleton: `lib/core`, `lib/features`, `lib/shared`, `native/`, `tvos/`, `tool/`.
- Server setup screen: validates the address (adds `http://`, keeps a reverse-proxy sub-path, rejects other schemes, queries, credentials), checks `GET /api/v1/health`, and explains failures: unreachable, timeout, untrusted certificate, no Lartheca server, media engine down.
- Minimal API client (Dio) for the health endpoint, to be replaced by the client generated from the OpenAPI contract (`tool/generate_api.sh`).
- Material 3 theme with light and dark modes, routing with go_router, state with Riverpod.
- CI: `flutter analyze` and `flutter test` on every pull request.
- `README.md`, `CHANGELOG.md`, `CLAUDE.md`.

### Changed

- License: MPL-2.0 instead of GPL-3.0 (ADR-0011).

### Native transport (experimental)

- Add a locked Rust iroh client library, C ABI, macOS Keychain identity, Xcode embedding and Flutter ticket/bootstrap screen. Integrated macOS validation is pending.
