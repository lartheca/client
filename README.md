# Lartheca Client

Native apps for [Lartheca](https://github.com/lartheca), the self-hosted media server.

One Flutter (Dart) codebase for Android, iOS, macOS, Windows and Linux, with native modules where the platform requires it, and a dedicated Swift app for Apple TV. Design and decisions: [lartheca/docs](https://github.com/lartheca/docs) (ADR-0007, ADR-0008, ADR-0011).

**Status:** V0 scaffolding. The app connects to a server: it validates the address, calls `GET /api/v1/health` and reports clearly when the address is wrong, unreachable, not a Lartheca server, or when the media engine is down.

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

The platform folders (`android/`, `ios/`, `macos/`, `windows/`, `linux/`) are not committed yet. Generate them once with:

```sh
flutter create --org org.lartheca --project-name lartheca \
  --platforms android,ios,macos,windows,linux .
```

Then commit them, together with the generated `pubspec.lock`.

## Develop

```sh
flutter pub get
flutter analyze
flutter test
flutter run            # pick a device
```

To test against a local server, run [lartheca/server](https://github.com/lartheca/server) and enter its address (`localhost:7700` on desktop, your computer's LAN IP on a phone).

## API client

The API is defined by `contracts/openapi/lartheca.v1.yaml` in lartheca/server. `tool/generate_api.sh` generates the Dart client into `lib/generated/`. Until it is wired in, `lib/core/api/` contains a small hand-written client that must match the contract exactly.

## License

[MPL-2.0](LICENSE).
