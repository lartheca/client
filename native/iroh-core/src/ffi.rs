//! Blocking C ABI. Invoke on a dedicated worker, never the UI thread.
use std::ffi::{CStr, CString, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr;

use crate::Client;

pub struct Handle {
    runtime: tokio::runtime::Runtime,
    client: Client,
    playback: Option<crate::playback::Playback>,
}

unsafe fn string<'a>(p: *const c_char) -> anyhow::Result<&'a str> {
    if p.is_null() {
        anyhow::bail!("null argument");
    }
    Ok(unsafe { CStr::from_ptr(p) }.to_str()?)
}

fn output(value: serde_json::Value) -> *mut c_char {
    CString::new(value.to_string()).map_or(ptr::null_mut(), CString::into_raw)
}

fn response(f: impl FnOnce() -> anyhow::Result<crate::ApiResponse>) -> *mut c_char {
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(value)) => output(serde_json::json!({"status": value.status, "body": value.body})),
        _ => output(serde_json::json!({"error": "Native request failed"})),
    }
}

/// # Safety
/// Ticket is a NUL-terminated UTF-8 string and key points to 32 readable bytes.
/// All calls for a handle must be serialized by the caller.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lartheca_connect(ticket: *const c_char, key: *const u8) -> *mut Handle {
    catch_unwind(AssertUnwindSafe(|| -> anyhow::Result<*mut Handle> {
        if key.is_null() {
            anyhow::bail!("missing key");
        }
        let mut bytes = [0u8; 32];
        bytes.copy_from_slice(unsafe { std::slice::from_raw_parts(key, 32) });
        let ticket = unsafe { string(ticket) }?;
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .build()?;
        let client = runtime.block_on(Client::connect(ticket, bytes))?;
        Ok(Box::into_raw(Box::new(Handle { runtime, client, playback: None })))
    }))
    .ok()
    .and_then(Result::ok)
    .unwrap_or(ptr::null_mut())
}

/// # Safety
/// Handle is live; all strings are NUL-terminated UTF-8, including empty strings.
/// Returned string is owned and must be released with lartheca_free.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lartheca_request(
    handle: *mut Handle,
    method: *const c_char,
    path: *const c_char,
    body: *const c_char,
    session: *const c_char,
    unlock: *const c_char,
) -> *mut c_char {
    response(|| {
        let h = unsafe { handle.as_ref() }.ok_or_else(|| anyhow::anyhow!("missing handle"))?;
        h.runtime.block_on(h.client.request(
            unsafe { string(method) }?,
            unsafe { string(path) }?,
            unsafe { string(body) }?,
            unsafe { string(session) }?,
            unsafe { string(unlock) }?,
        ))
    })
}

/// # Safety
/// Handle is live and serialized. Body points to len readable bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lartheca_upload_chunk(
    handle: *mut Handle,
    path: *const c_char,
    body: *const u8,
    len: usize,
    session: *const c_char,
    unlock: *const c_char,
) -> *mut c_char {
    response(|| {
        let h = unsafe { handle.as_ref() }.ok_or_else(|| anyhow::anyhow!("missing handle"))?;
        if body.is_null() || len == 0 || len > 512 * 1024 {
            anyhow::bail!("invalid upload chunk");
        }
        let bytes = unsafe { std::slice::from_raw_parts(body, len) };
        h.runtime.block_on(h.client.upload_chunk(
            unsafe { string(path) }?, bytes,
            unsafe { string(session) }?, unsafe { string(unlock) }?,
        ))
    })
}

/// # Safety
/// Same ownership and serialization requirements as lartheca_request.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lartheca_redeem(
    handle: *mut Handle,
    path: *const c_char,
    body: *const c_char,
) -> *mut c_char {
    response(|| {
        let h = unsafe { handle.as_mut() }.ok_or_else(|| anyhow::anyhow!("missing handle"))?;
        h.runtime.block_on(
            h.client
                .redeem(unsafe { string(path) }?, unsafe { string(body) }?),
        )
    })
}

/// Start an authorized playback session and return only the private local URL.
/// # Safety
/// All arguments are valid C strings; handle is live and exclusively borrowed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lartheca_playback_start(
    handle: *mut Handle, item: *const c_char, options: *const c_char,
    session: *const c_char, unlock: *const c_char, nonce: *const c_char,
) -> *mut c_char {
    response(|| {
        let h = unsafe { handle.as_mut() }.ok_or_else(|| anyhow::anyhow!("missing handle"))?;
        if let Some(old) = h.playback.take() {
            h.runtime.block_on(old.stop(&h.client));
        }
        let (result, playback) = h.runtime.block_on(crate::playback::start(
            &h.client, unsafe { string(item) }?, unsafe { string(options) }?,
            unsafe { string(session) }?, unsafe { string(unlock) }?, unsafe { string(nonce) }?,
        ))?;
        h.playback = playback;
        Ok(result)
    })
}

/// # Safety
/// Handle is live and exclusively borrowed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lartheca_playback_stop(handle: *mut Handle) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if let Some(h) = unsafe { handle.as_mut() } {
            if let Some(playback) = h.playback.take() {
                h.runtime.block_on(playback.stop(&h.client));
            }
        }
    }));
}

/// # Safety
/// Handle must be live and exclusively owned, or null. Never reuse it.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lartheca_disconnect(handle: *mut Handle) {
    if !handle.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| {
            let Handle { runtime, client, playback } = *unsafe { Box::from_raw(handle) };
            if let Some(playback) = playback { runtime.block_on(playback.stop(&client)); }
            runtime.block_on(client.close());
        }));
    }
}

/// # Safety
/// Pointer must be an unfreed string returned by this ABI, or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lartheca_free(value: *mut c_char) {
    if !value.is_null() {
        drop(unsafe { CString::from_raw(value) });
    }
}

/// # Safety
 /// Handle must be live and calls serialized. Free the returned string once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lartheca_server_locator(handle: *mut Handle) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(h) = (unsafe { handle.as_ref() }) else {
            return ptr::null_mut();
        };
        CString::new(h.client.server_locator()).map_or(ptr::null_mut(), CString::into_raw)
    }))
    .unwrap_or(ptr::null_mut())
}
