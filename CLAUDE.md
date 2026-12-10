# CLAUDE.md

Instructions for AI assistants (Claude and others) working in this repository. Humans: see `README.md`.

## What this repository is

The Lartheca client apps:

- `lib/` — one Flutter (Dart) codebase for Android, iOS, macOS, Windows and Linux.
- `native/` — platform-specific modules (biometrics, keychain, AirPlay, Picture-in-Picture, background downloads), exposed to Dart through platform channels.
- `tvos/` — a separate SwiftUI app for Apple TV, using AVPlayer (ADR-0008).

The server is [lartheca/server](https://github.com/lartheca/server). Design and decisions: [lartheca/docs](https://github.com/lartheca/docs) — read ADR-0005, ADR-0007, ADR-0008 and ADR-0011 before structural changes.

## Before you finish any change

```sh
flutter pub get
flutter analyze
flutter test
```

All three must pass. Then add a line under `## [Unreleased]` in `CHANGELOG.md` if the change affects behavior, screens, platforms or dependencies.

## Where to be careful

| Area | Rule |
|---|---|
| API calls | The server contract (`contracts/openapi/lartheca.v1.yaml` in lartheca/server) is the source of truth. Never call an endpoint or read a field that is not in it. If the client needs something new, the contract changes first, in the server repository. |
| `lib/generated/` | Generated code: never edit by hand, regenerate with `tool/generate_api.sh`. |
| Credentials | Tokens and passwords go in the platform keychain (via `native/`), never in plain preferences, logs or crash messages. |
| Streaming tokens | A playback URL contains a token. Don't log full stream URLs. |
| Privacy | No analytics, telemetry or third-party SDKs that phone home (ADR-0010). Network calls go only to the user's own server and the providers they configured. |
| Restricted libraries | Never show, cache or prefetch content from restricted (adult) libraries unless the server returned it for this user, and respect the PIN or biometric lock. |
| `native/` | Every platform channel has its interface documented in `native/README.md` (method names, arguments, errors). Keep native code thin; logic stays in Dart. |
| `LICENSE` | MPL-2.0. A new dependency must be compatible with it and with app store distribution (no GPL). |

## Ask the maintainer first

Stop and ask before you:

- add a dependency (say why, and give its license);
- change a decision recorded in an ADR, add a platform, or replace a core package (Riverpod, go_router, Dio, Drift, media_kit);
- delete files, rewrite git history or force-push;
- weaken CI checks;
- change anything about authentication or credential storage beyond what was asked.

## Conventions

- **Structure**: one folder per feature in `lib/features/`, shared code in `lib/core/` (infrastructure) or `lib/shared/` (UI). Features don't import each other.
- **State**: Riverpod providers; widgets stay free of business logic. Inject dependencies through providers so tests can override them.
- **Style**: `flutter analyze` clean, single quotes, `final` locals. User-facing strings are full sentences that say what to do next.
- **Tests**: unit tests for logic, widget tests for screens, with fakes injected through provider overrides (see `test/fakes.dart`). No real network in tests.
- **Commits and PRs**: one logical change per commit, imperative English subject. Never commit to `main` directly. Pull requests are squash-merged.
- **Language**: code, comments, commits and docs in English.

## Current state

V0 scaffolding: server setup screen and health check only. The platform folders are not committed yet (see README, "First-time setup"). Next: authentication, then libraries and playback.
