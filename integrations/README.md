# External integrations

Lartheca clients consume the server's integrations through its
[OpenAPI contract](https://github.com/lartheca/server/blob/main/contracts/openapi/lartheca.v1.yaml)
over the existing iroh transport. They do not connect directly to external
providers or store their credentials (ADR-0005, ADR-0010 and ADR-0014).

## V1 — qBittorrent (optional, planned)

qBittorrent complements Radarr, Sonarr and Prowlarr as a download client.
The server owns authentication, polling, credentials, permissions and
correlation with media requests.

Planned Flutter client behavior:

- Integrations settings (administrator only): show qBittorrent configuration
  and connection state, and support configuration and connection testing
  once the server exposes the corresponding authorized API. Credentials
  are write-only inputs and never persisted on the device.
- Downloads: display progress, download state, transfer speed and estimated
  time remaining for media requests visible to the active user/profile.
  Global transfer/queue information is restricted to administrators.
- Handle disabled, unavailable and stale integration states gracefully;
  library browsing and playback remain independent.
- Do not provide direct qBittorrent login, tracker browsing, arbitrary torrent
  management or torrent deletion in V1.

Use generated Dart API models and the same server-side authorization rules
on all supported platforms. Do not create a separate provider API client.

Status: specification only. The Flutter application and server endpoints
are not yet available; implementation depends on the server contract.

See [server integrations](https://github.com/lartheca/server/tree/main/integrations)
and [Lartheca architecture](https://github.com/lartheca/docs/blob/main/architecture.md).
