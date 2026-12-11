//! Session-scoped loopback bridge for a native HTTP media player.
//! Only the authenticated iroh endpoint talks to the remote server.
use std::{convert::Infallible, sync::Arc, time::Duration};
use anyhow::{Context, bail};
use http_body_util::{BodyExt, Empty, Full, Limited, combinators::UnsyncBoxBody};
use hyper::{Request, Response, StatusCode, Method, body::{Bytes, Incoming}, header, service::service_fn};
use hyper_util::rt::{TokioIo, TokioTimer};
use iroh::endpoint::Connection;
use tokio::{net::TcpListener, task::{JoinHandle, JoinSet}};
use crate::{Client, ApiResponse};

type Error = Box<dyn std::error::Error + Send + Sync>;
type Body = UnsyncBoxBody<Bytes, Error>;

fn full(data: impl Into<Bytes>) -> Body {
    Full::new(data.into()).map_err(|never| match never {}).boxed_unsync()
}
fn empty(status: StatusCode) -> Response<Body> {
    Response::builder().status(status).header(header::CACHE_CONTROL, "no-store")
        .body(full(Bytes::new())).unwrap()
}
fn hex_id(s: &str) -> bool {
    s.len() == 32 && s.bytes().all(|b| b.is_ascii_hexdigit())
}
fn token_valid(s: &str) -> bool {
    !s.is_empty() && s.len() <= 512 && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}
fn segment(s: &str) -> bool {
    s.starts_with("seg-") && ((s.len() == 13 && s.ends_with(".ts")) ||
        (s.len() == 14 && s.ends_with(".m4s"))) &&
        s.as_bytes()[4..10].iter().all(u8::is_ascii_digit)
}
fn variant_playlist(asset: &str) -> bool {
    matches!(asset, "low.m3u8" | "high.m3u8")
}
fn variant_segment(asset: &str, variant: &str, hevc: bool) -> bool {
    asset.strip_prefix(variant).and_then(|s| s.strip_prefix('-'))
        .is_some_and(|s| s.ends_with(if hevc { ".m4s" } else { ".ts" }) && segment(s))
}
fn asset_allowed(asset: &str, direct: bool, adaptive: bool, hevc: bool) -> bool {
    if direct { asset == "file" }
    else if adaptive {
        asset == "index.m3u8" || variant_playlist(asset)
            || (hevc && matches!(asset, "low-init.mp4" | "high-init.mp4"))
            || variant_segment(asset, "low", hevc) || variant_segment(asset, "high", hevc)
    } else { asset == "index.m3u8" || asset == "init.mp4" || segment(asset) }
}

// Never pass the server's streaming token to the local player, or permit a playlist
// to point at another URL. The current engine generates only these assets.
fn playlist(raw: &[u8], token: &str, asset: &str, adaptive: bool, hevc: bool) -> anyhow::Result<String> {
    let source = std::str::from_utf8(raw)?;
    if !source.starts_with("#EXTM3U") { bail!("invalid playlist"); }
    let suffix = format!("?token={token}");
    let master = adaptive && asset == "index.m3u8";
    let mut out = String::new();
    let mut next_variant = false;
    for line in source.lines() {
        if master {
            if let Some(bandwidth) = line.strip_prefix("#EXT-X-STREAM-INF:BANDWIDTH=") {
                if next_variant || bandwidth.parse::<u64>().ok().filter(|n| *n > 0).is_none() {
                    bail!("unexpected variant declaration");
                }
                next_variant = true;
                out.push_str(line);
            } else if line.starts_with('#') {
                if next_variant || !(line == "#EXTM3U" || line == "#EXT-X-INDEPENDENT-SEGMENTS" ||
                    line.strip_prefix("#EXT-X-VERSION:").is_some_and(|v| v.parse::<u32>().is_ok())) {
                    bail!("unexpected master tag");
                }
                out.push_str(line);
            } else if !line.is_empty() {
                let name = line.strip_suffix(&suffix).unwrap_or(line);
                if !next_variant || !variant_playlist(name) { bail!("unexpected master resource"); }
                out.push_str(name);
                next_variant = false;
            }
        } else if line.starts_with("#EXT-X-MAP:") {
            let init = match (adaptive, hevc, asset) {
                (true, true, "low.m3u8") => "low-init.mp4",
                (true, true, "high.m3u8") => "high-init.mp4",
                (false, _, "index.m3u8") => "init.mp4",
                _ => bail!("unexpected initialization asset"),
            };
            let clean = format!("#EXT-X-MAP:URI=\"{init}\"");
            if line != clean && line != format!("#EXT-X-MAP:URI=\"{init}{suffix}\"") {
                bail!("unexpected map");
            }
            out.push_str(&clean);
        } else if line.starts_with('#') {
            if line.to_ascii_uppercase().contains("URI=") || line.contains("://") ||
                line.contains(token) || line.starts_with("#EXT-X-STREAM-INF") {
                bail!("unexpected playlist tag");
            }
            out.push_str(line);
        } else if !line.is_empty() {
            let name = line.strip_suffix(&suffix).unwrap_or(line);
            let valid = if adaptive {
                asset.strip_suffix(".m3u8").is_some_and(|variant| variant_segment(name, variant, hevc))
            } else { segment(name) };
            if !valid { bail!("unexpected segment"); }
            out.push_str(name);
        }
        out.push('\n');
    }
    if next_variant { bail!("incomplete master playlist"); }
    Ok(out)
}

struct Bridge {
    connection: Connection,
    id: String,
    token: String,
    nonce: String,
    host: String,
    direct: bool,
    subtitles: bool,
    adaptive: bool,
    hevc: bool,
    #[cfg(debug_assertions)]
    diagnostic_count: std::sync::atomic::AtomicUsize,
}
pub struct Playback {
    pub id: String,
    session: String,
    connection: Connection,
    task: JoinHandle<()>,
}
impl Drop for Playback {
    fn drop(&mut self) {
        self.task.abort();
        self.connection.close(0u32.into(), b"");
    }
}
impl Playback {
    pub async fn stop(mut self, client: &Client) {
        self.task.abort();
        self.connection.close(0u32.into(), b"");
        let _ = (&mut self.task).await;
        let _ = tokio::time::timeout(Duration::from_secs(8),
            client.request("DELETE", &format!("/api/v1/playback/{}", self.id), "", &self.session, "")).await;
    }
}

pub async fn start(client: &Client, item: &str, options: &str, session: &str,
    unlock: &str, nonce: &str) -> anyhow::Result<(ApiResponse, Option<Playback>)> {
    if !hex_id(nonce) || !token_valid(session) || !token_valid(unlock) ||
        item.len() != 36 || !item.bytes().all(|b| b.is_ascii_hexdigit() || b == b'-') {
        bail!("invalid playback arguments");
    }
    // Reserve a private port first; no public bind or external route.
    let listener = TcpListener::bind(("127.0.0.1", 0)).await?;
    let host = listener.local_addr()?.to_string();
    // A dedicated QUIC connection amortizes the handshake and congestion
    // ramp-up across all range requests and HLS segments in this grant.
    let connection = tokio::time::timeout(Duration::from_secs(30),
        client.endpoint.connect(client.address.clone(), b"lartheca/1"))
        .await.context("media connection timeout")??;
    let result = client.request("POST", &format!("/api/v1/media/{item}/playback"),
        options, session, unlock).await?;
    if result.status != 201 {
        return Ok((ApiResponse { status: result.status, body: serde_json::Value::Null }, None));
    }
    let id = result.body["session_id"].as_str().unwrap_or("").to_owned();
    let token = result.body["streaming_token"].as_str().unwrap_or("").to_owned();
    let mode = result.body["mode"].as_str().unwrap_or("").to_owned();
    let direct = mode == "direct_play";
    let requested: serde_json::Value = serde_json::from_str(options)?;
    let adaptive = mode == "hls" && requested["adaptive"].as_bool() == Some(true);
    let hevc = mode == "hls" && requested["video_codec"].as_str() == Some("hevc");
    let asset = if direct { "file" } else { "index.m3u8" };
    let subtitle_path = format!("/stream/{id}/subtitles.vtt");
    let subtitles = !direct && result.body["subtitle_path"].as_str() == Some(subtitle_path.as_str());
    if !hex_id(&id) || !token_valid(&token) ||
        !matches!(mode.as_str(), "direct_play" | "direct_stream" | "hls") ||
        result.body["playback_path"].as_str() != Some(format!("/stream/{id}/{asset}").as_str()) {
        if hex_id(&id) {
            let _ = client.request("DELETE", &format!("/api/v1/playback/{id}"), "", session, "").await;
        }
        bail!("invalid playback grant");
    }
    let bridge = Arc::new(Bridge {
        connection: connection.clone(), id: id.clone(),
        token, nonce: nonce.to_owned(), host: host.clone(), direct, subtitles, adaptive, hevc,
        #[cfg(debug_assertions)]
        diagnostic_count: std::sync::atomic::AtomicUsize::new(0),
    });
    let task = tokio::spawn(async move {
        let mut connections = JoinSet::new();
        loop {
            tokio::select! {
                accepted = listener.accept(), if connections.len() < 12 => {
                    let Ok((socket, _)) = accepted else { break; };
                    let bridge = bridge.clone();
                    connections.spawn(async move {
                        let service = service_fn(move |req| {
                            let bridge = bridge.clone();
                            async move {
                                #[cfg(debug_assertions)]
                                let diagnostic = bridge.diagnostic_count.fetch_add(1, std::sync::atomic::Ordering::Relaxed) < 16;
                                #[cfg(debug_assertions)]
                                let kind = if req.method() == Method::HEAD { "HEAD" }
                                    else if req.headers().contains_key(header::RANGE) { "range" } else { "GET" };
                                let result = forward(req, bridge).await
                                    .unwrap_or_else(|_| empty(StatusCode::BAD_GATEWAY));
                                #[cfg(debug_assertions)]
                                if diagnostic {
                                    eprintln!("Lartheca bridge: {} HTTP {}", kind, result.status().as_u16());
                                }
                                Ok::<_, Infallible>(result)
                            }
                        });
                        let _ = hyper::server::conn::http1::Builder::new()
                            .keep_alive(false).timer(TokioTimer::new())
                            .header_read_timeout(Duration::from_secs(10))
                            .serve_connection(TokioIo::new(socket), service).await;
                    });
                }
                Some(_) = connections.join_next(), if !connections.is_empty() => {}
            }
        }
    });
    let url = format!("http://{host}/{nonce}/{asset}");
    let subtitle_url = if subtitles { Some(format!("http://{host}/{nonce}/subtitles.vtt")) } else { None };
    Ok((ApiResponse { status: 201, body: serde_json::json!({"url":url,"mode":mode,"subtitle_url":subtitle_url}) },
        Some(Playback { id, session: session.to_owned(), connection, task })))
}

async fn forward(req: Request<Incoming>, bridge: Arc<Bridge>) -> anyhow::Result<Response<Body>> {
    if !matches!(*req.method(), Method::GET | Method::HEAD) ||
        req.headers().get(header::HOST).and_then(|v| v.to_str().ok()) != Some(bridge.host.as_str()) ||
        req.headers().contains_key(header::ORIGIN) || req.uri().query().is_some() ||
        req.uri().authority().is_some() || req.uri().scheme().is_some() {
        return Ok(empty(StatusCode::NOT_FOUND));
    }
    let prefix = format!("/{}/", bridge.nonce);
    let Some(asset) = req.uri().path().strip_prefix(&prefix) else {
        return Ok(empty(StatusCode::NOT_FOUND));
    };
    let is_subtitle = asset == "subtitles.vtt" && bridge.subtitles;
    if !asset_allowed(asset, bridge.direct, bridge.adaptive, bridge.hevc) && !is_subtitle { return Ok(empty(StatusCode::NOT_FOUND)); }
    let head = req.method() == Method::HEAD;
    let is_playlist = asset == "index.m3u8" || (bridge.adaptive && variant_playlist(asset));
    let path = format!("/stream/{}/{asset}", bridge.id);
    let mut upstream = Request::builder()
        .method(if is_playlist { Method::GET } else { req.method().clone() })
        .uri(path).header(header::HOST, "lartheca")
        .header(header::CONNECTION, "close")
        .header(header::AUTHORIZATION, format!("Bearer {}", bridge.token));
    if !is_playlist {
        if let Some(range) = req.headers().get(header::RANGE) {
            let text = range.to_str()?;
            if text.len() > 80 || !text.starts_with("bytes=") ||
                !text[6..].bytes().all(|b| b.is_ascii_digit() || b == b'-') {
                return Ok(empty(StatusCode::RANGE_NOT_SATISFIABLE));
            }
            upstream = upstream.header(header::RANGE, range);
        }
    }
    let upstream = upstream.body(Empty::<Bytes>::new())?;
    let remote = tokio::time::timeout(Duration::from_secs(30), async {
        let conn = bridge.connection.clone();
        let (send, recv) = conn.open_bi().await?;
        let io = TokioIo::new(tokio::io::join(recv, send));
        let (mut sender, connection) = hyper::client::conn::http1::handshake(io).await?;
        tokio::spawn(async move { let _keep_alive = conn; let _ = connection.await; });
        Ok::<_, anyhow::Error>(sender.send_request(upstream).await?)
    }).await.context("media request timeout")??;
    let (parts, body) = remote.into_parts();
    if !matches!(parts.status.as_u16(), 200 | 206 | 416 | 503 | 404 | 410) {
        return Ok(empty(StatusCode::BAD_GATEWAY));
    }
    let mut builder = Response::builder().status(parts.status).header(header::CACHE_CONTROL, "private, no-store");
    if is_playlist && parts.status == StatusCode::OK {
        let bytes = tokio::time::timeout(Duration::from_secs(30),
            Limited::new(body, 1024 * 1024).collect()).await?
            .map_err(|_| anyhow::anyhow!("playlist exceeds limit or is incomplete"))?.to_bytes();
        let text = playlist(&bytes, &bridge.token, asset, bridge.adaptive, bridge.hevc)?;
        return Ok(builder.header(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")
            .header(header::CONTENT_LENGTH, text.len())
            .body(if head { full(Bytes::new()) } else { full(text) })?);
    }
    if is_subtitle && parts.status == StatusCode::OK && !head {
        let bytes = tokio::time::timeout(Duration::from_secs(30),
            Limited::new(body, 16 * 1024 * 1024).collect()).await?
            .map_err(|_| anyhow::anyhow!("subtitle resource exceeds limit or is incomplete"))?.to_bytes();
        return Ok(builder.header(header::CONTENT_TYPE, "text/vtt; charset=utf-8")
            .header(header::CONTENT_LENGTH, bytes.len()).body(full(bytes))?);
    }
    for key in [header::CONTENT_TYPE, header::CONTENT_LENGTH, header::CONTENT_RANGE,
        header::ACCEPT_RANGES, header::RETRY_AFTER] {
        if let Some(value) = parts.headers.get(&key) { builder = builder.header(key, value); }
    }
    // Incoming body is polled only as the local player consumes data.
    // No whole-file allocation, no disk cache, and no redirect forwarding.
    Ok(builder.body(body.map_err(|e| -> Error { Box::new(e) }).boxed_unsync())?)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn playlist_strips_grant_and_rejects_external_resources() {
        let src = b"#EXTM3U\n#EXT-X-MAP:URI=\"init.mp4?token=secret\"\n#EXTINF:4,\nseg-000001.m4s?token=secret\n";
        let result = playlist(src, "secret", "index.m3u8", false, false).unwrap();
        assert!(!result.contains("secret"));
        assert!(result.contains("seg-000001.m4s"));
        assert!(playlist(b"#EXTM3U\nhttps://example.org/a.ts\n", "secret", "index.m3u8", false, false).is_err());
        assert!(playlist(b"#EXTM3U\n#EXT-X-KEY:URI=\"https://example.org/key\"\n", "secret", "index.m3u8", false, false).is_err());
        assert!(!asset_allowed("../file", false, false, false));
        assert!(!asset_allowed("file", false, false, false));
    }

    #[test]
    fn adaptive_playlists_allow_only_session_variants() {
        let master = b"#EXTM3U\n#EXT-X-VERSION:6\n#EXT-X-STREAM-INF:BANDWIDTH=1000000\nlow.m3u8?token=secret\n#EXT-X-STREAM-INF:BANDWIDTH=3000000\nhigh.m3u8?token=secret\n";
        let result = playlist(master, "secret", "index.m3u8", true, false).unwrap();
        assert!(result.contains("low.m3u8\n") && result.contains("high.m3u8\n"));
        assert!(!result.contains("secret"));
        assert!(playlist(master, "secret", "index.m3u8", false, false).is_err());
        let low = b"#EXTM3U\n#EXTINF:4,\nlow-seg-000001.ts?token=secret\n";
        assert!(playlist(low, "secret", "low.m3u8", true, false).is_ok());
        assert!(playlist(low, "secret", "high.m3u8", true, false).is_err());
        assert!(playlist(b"#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nhttps://evil.example/playlist.m3u8\n", "secret", "index.m3u8", true, false).is_err());
        assert!(asset_allowed("low-seg-000001.ts", false, true, false));
        assert!(!asset_allowed("low-seg-000001.ts", false, false, false));
        assert!(!asset_allowed("low-seg-000001.m4s", false, true, false));
        assert!(!asset_allowed("../low.m3u8", false, true, false));
    }
    #[test]
    fn adaptive_hevc_initialization_is_rendition_scoped() {
        let low = b"#EXTM3U\n#EXT-X-MAP:URI=\"low-init.mp4?token=secret\"\n#EXTINF:4,\nlow-seg-000001.m4s?token=secret\n";
        let result = playlist(low, "secret", "low.m3u8", true, true).unwrap();
        assert!(result.contains("#EXT-X-MAP:URI=\"low-init.mp4\""));
        assert!(!result.contains("secret"));
        assert!(playlist(low, "secret", "high.m3u8", true, true).is_err());
        assert!(playlist(low, "secret", "low.m3u8", true, false).is_err());
        assert!(asset_allowed("low-init.mp4", false, true, true));
        assert!(asset_allowed("high-seg-000001.m4s", false, true, true));
        assert!(!asset_allowed("low-init.mp4", false, true, false));
        assert!(!asset_allowed("low-seg-000001.ts", false, true, true));
        assert!(!asset_allowed("../high-init.mp4", false, true, true));
    }

}
