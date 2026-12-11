//! Native client transport. No credentials are logged or persisted by this crate.
use std::sync::Arc;

mod ffi;
mod playback;
use std::time::Duration;

use anyhow::{Context, bail};
use iroh::{Endpoint, EndpointAddr, SecretKey, endpoint::presets};
use iroh_tickets::{ParseError, Ticket};
use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Deserialize, Serialize)]
enum Purpose {
    Server,
    Bootstrap,
    Device,
    Invite,
}

#[derive(Deserialize, Serialize)]
enum Wire {
    V1 {
        addr: EndpointAddr,
        token: Option<String>,
        purpose: Purpose,
    },
}

struct PairingTicket(Wire);

impl Ticket for PairingTicket {
    const KIND: &'static str = "lartheca";

    fn encode_bytes(&self) -> Vec<u8> {
        postcard::to_stdvec(&self.0).expect("serialize ticket")
    }

    fn decode_bytes(bytes: &[u8]) -> Result<Self, ParseError> {
        postcard::from_bytes(bytes)
            .map(Self)
            .map_err(|_| ParseError::verification_failed("invalid Lartheca ticket"))
    }
}

/// A live authenticated transport. The caller supplies the device key from
/// secure platform storage. The ticket secret is held in memory for redemption only.
pub struct Client {
    endpoint: Endpoint,
    address: EndpointAddr,
    setup_token: Option<String>,
    purpose: Purpose,
}

impl Client {
    pub async fn connect(ticket: &str, key: [u8; 32]) -> anyhow::Result<Self> {
        if ticket.len() > 8192 {
            bail!("ticket too large");
        }
        let PairingTicket(Wire::V1 {
            addr,
            token,
            purpose,
        }) = PairingTicket::decode_string(ticket.trim())
            .map_err(|_| anyhow::anyhow!("invalid ticket"))?;
        match (purpose, token.as_deref()) {
            (Purpose::Server, None) => {}
            (Purpose::Server, Some(_)) | (_, None) => bail!("invalid ticket purpose"),
            (_, Some(t))
                if (16..=128).contains(&t.len())
                    && t.bytes()
                        .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_') => {}
            _ => bail!("invalid ticket token"),
        }
        let endpoint = Endpoint::builder(presets::N0)
            .secret_key(SecretKey::from_bytes(&key))
            .crypto_provider(Arc::new(rustls::crypto::aws_lc_rs::default_provider()))
            .bind()
            .await?;
        let client = Self {
            endpoint,
            address: addr,
            setup_token: token,
            purpose,
        };
        if let Err(err) = client.health().await {
            client.close().await;
            return Err(err);
        }
        Ok(client)
    }

    /// Persist only the authenticated server locator, never a redemption secret.
    pub fn server_locator(&self) -> String {
        PairingTicket(Wire::V1 {
            addr: self.address.clone(),
            token: None,
            purpose: Purpose::Server,
        })
        .encode_string()
    }

    pub async fn health(&self) -> anyhow::Result<()> {
        let response = self.request("GET", "/api/v1/health", "", "", "").await?;
        if response.status != 200 {
            bail!("server health check failed");
        }
        Ok(())
    }

    /// JSON control-plane requests only. Streaming uses a separate interface.
    pub async fn request(
        &self,
        method: &str,
        path: &str,
        body: &str,
        session: &str,
        unlock: &str,
    ) -> anyhow::Result<ApiResponse> {
        self.request_bytes(method, path, body.as_bytes(), session, unlock, false).await
    }

    /// Binary uploads are limited to the media chunk endpoint. All other
    /// requests continue through the existing JSON control plane.
    pub async fn upload_chunk(
        &self,
        path: &str,
        body: &[u8],
        session: &str,
        unlock: &str,
    ) -> anyhow::Result<ApiResponse> {
        self.request_bytes("PUT", path, body, session, unlock, true).await
    }

    async fn request_bytes(
        &self,
        method: &str,
        path: &str,
        body: &[u8],
        session: &str,
        unlock: &str,
        binary: bool,
    ) -> anyhow::Result<ApiResponse> {
        if binary {
            let tail = path.strip_prefix("/api/v1/admin/uploads/").context("invalid upload path")?;
            let (id, offset) = tail.split_once("/chunks?offset=").context("invalid upload path")?;
            if id.len() != 36 || !id.bytes().all(|b| b.is_ascii_hexdigit() || b == b'-')
                || offset.is_empty() || !offset.bytes().all(|b| b.is_ascii_digit())
                || offset.parse::<u64>().is_err() || body.is_empty()
                || session.is_empty() || unlock.is_empty() {
                bail!("invalid upload chunk");
            }
        }
        let body_limit = if binary {
            512 * 1024
        } else if method == "POST" && path == "/api/v1/appearance/assets" {
            700_000
        } else {
            8192
        };
        if !matches!(method, "GET" | "POST" | "PUT" | "PATCH" | "DELETE")
            || !path.starts_with("/api/v1/")
            || path.len() > 2048
            || !path.bytes().all(|b| b.is_ascii_graphic() && b != b'#')
            || body.len() > body_limit
            || ![session, unlock].iter().all(|t| {
                t.len() <= 512
                    && t.bytes()
                        .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
            })
        {
            bail!("invalid API request");
        }
        let content_type = if binary { "application/octet-stream" } else { "application/json" };
        // Completion re-hashes the full file on the server; allow a longer
        // bounded request while leaving normal control-plane timeouts unchanged.
        let timeout = if method == "POST" && path.starts_with("/api/v1/admin/uploads/")
            && path.ends_with("/complete") {
            600
        } else if method == "POST" && path.starts_with("/api/v1/media/") && path.ends_with("/playback") {
            55
        } else if method == "POST" && path.starts_with("/api/v1/admin/libraries/")
            && path.ends_with("/scan") {
            150
        } else {
            30
        };
        tokio::time::timeout(Duration::from_secs(timeout), async {
            let conn = self.endpoint.connect(self.address.clone(), b"lartheca/1").await?;
            let (mut send, mut recv) = conn.open_bi().await?;
            let mut head = format!("{method} {path} HTTP/1.1\r\nHost: lartheca\r\nConnection: close\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\n", body.len());
            if !session.is_empty() {
                head += &format!("Authorization: Bearer {session}\r\n");
            }
            if !unlock.is_empty() {
                head += &format!("X-Lartheca-Profile-Unlock: {unlock}\r\n");
            }
            head += "\r\n";
            send.write_all(head.as_bytes()).await?;
            send.write_all(body).await?;
            send.finish()?;
            let response = recv.read_to_end(1024 * 1024).await?;
            parse_response(&response)
        }).await.context("API timeout")?
    }

    /// Inject the bootstrap or invitation token in memory, never into logs.
    pub async fn redeem(&mut self, path: &str, body: &str) -> anyhow::Result<ApiResponse> {
        if !matches!((self.purpose, path),
            (Purpose::Bootstrap, "/api/v1/setup")
            | (Purpose::Device, "/api/v1/tickets/redeem")
            | (Purpose::Invite, "/api/v1/invitations/redeem")
        ) {
            bail!("invalid redemption path");
        }
        let mut value: serde_json::Value = serde_json::from_str(body)?;
        let object = value.as_object_mut().context("expected JSON object")?;
        object.insert(
            "token".into(),
            self.setup_token
                .as_ref()
                .context("missing setup token")?
                .clone()
                .into(),
        );
        let response = self.request("POST", path, &value.to_string(), "", "").await?;
        if matches!((self.purpose, response.status), (Purpose::Bootstrap | Purpose::Invite, 201) | (Purpose::Device, 200)) {
            self.setup_token = None;
            self.purpose = Purpose::Server;
        }
        Ok(response)
    }

    pub async fn close(self) {
        self.endpoint.close().await;
    }
}

#[derive(Serialize)]
pub struct ApiResponse {
    pub status: u16,
    pub body: serde_json::Value,
}

fn parse_response(bytes: &[u8]) -> anyhow::Result<ApiResponse> {
    let split = bytes
        .windows(4)
        .position(|w| w == b"\r\n\r\n")
        .context("invalid HTTP response")?;
    let head = std::str::from_utf8(&bytes[..split])?;
    let mut lines = head.split("\r\n");
    let status = lines
        .next()
        .context("missing status")?
        .split_whitespace()
        .nth(1)
        .context("missing status")?
        .parse::<u16>()?;
    let mut body = &bytes[split + 4..];
    let mut decoded = Vec::new();
    if lines.any(|line| {
        line.split_once(':').is_some_and(|(k, v)| {
            k.eq_ignore_ascii_case("transfer-encoding") && v.trim().eq_ignore_ascii_case("chunked")
        })
    }) {
        loop {
            let end = body
                .windows(2)
                .position(|w| w == b"\r\n")
                .context("invalid chunk")?;
            let size = usize::from_str_radix(
                std::str::from_utf8(&body[..end])?
                    .split(';')
                    .next()
                    .unwrap_or(""),
                16,
            )?;
            body = &body[end + 2..];
            if size == 0 {
                break;
            }
            if size > body.len().saturating_sub(2) || &body[size..size + 2] != b"\r\n" {
                bail!("invalid chunk");
            }
            decoded.extend_from_slice(&body[..size]);
            body = &body[size + 2..];
        }
        body = &decoded;
    }
    let body = if body.is_empty() {
        serde_json::Value::Null
    } else {
        serde_json::from_slice(body).unwrap_or(serde_json::Value::Null)
    };
    Ok(ApiResponse { status, body })
}
