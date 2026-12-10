//! Native client transport. No credentials are logged or stored by this crate.
use std::sync::Arc;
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
/// secure platform storage. The ticket secret is not retained here.
pub struct Client {
    endpoint: Endpoint,
    address: EndpointAddr,
}

impl Client {
    pub async fn connect(ticket: &str, key: [u8; 32]) -> anyhow::Result<Self> {
        if ticket.len() > 8192 {
            bail!("ticket too large");
        }
        let PairingTicket(Wire::V1 { addr, token, purpose }) =
            PairingTicket::decode_string(ticket.trim())
                .map_err(|_| anyhow::anyhow!("invalid ticket"))?;
        match (purpose, token.as_deref()) {
            (Purpose::Server, None) => {}
            (Purpose::Server, Some(_)) | (_, None) => bail!("invalid ticket purpose"),
            (_, Some(t)) if (16..=128).contains(&t.len())
                && t.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_') => {}
            _ => bail!("invalid ticket token"),
        }
        let endpoint = Endpoint::builder(presets::N0)
            .secret_key(SecretKey::from_bytes(&key))
            .crypto_provider(Arc::new(rustls::crypto::aws_lc_rs::default_provider()))
            .bind()
            .await?;
        let client = Self { endpoint, address: addr };
        if let Err(err) = client.health().await {
            client.close().await;
            return Err(err);
        }
        Ok(client)
    }

    pub async fn health(&self) -> anyhow::Result<()> {
        tokio::time::timeout(Duration::from_secs(30), async {
            let conn = self.endpoint.connect(self.address.clone(), b"lartheca/1").await?;
            let (mut send, mut recv) = conn.open_bi().await?;
            send.write_all(
                b"GET /api/v1/health HTTP/1.1\r\nHost: lartheca\r\nConnection: close\r\n\r\n",
            )
            .await?;
            send.finish()?;
            let response = recv.read_to_end(64 * 1024).await?;
            let text = std::str::from_utf8(&response)?;
            if !text.lines().next().unwrap_or("").starts_with("HTTP/1.1 200 ") {
                bail!("server health check failed");
            }
            Ok(())
        })
        .await
        .context("health timeout")?
    }

    pub async fn close(self) {
        self.endpoint.close().await;
    }
}
