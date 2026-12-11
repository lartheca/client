#ifndef LARTHECA_CLIENT_H
#define LARTHECA_CLIENT_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct LarthecaHandle LarthecaHandle;

/* All calls are blocking. Serialize calls per handle on a worker thread.
 * Strings are NUL-terminated UTF-8. key points to exactly 32 readable bytes.
 * A failed connect returns NULL. Keep keys in platform secure storage. */
LarthecaHandle *lartheca_connect(const char *ticket, const uint8_t *key);

/* Returns an owned JSON string: {"status":200,"body":...} or {"error":...}.
 * Empty session/unlock/body must be passed as empty strings, not NULL.
 * Release each returned string with lartheca_free exactly once. */
char *lartheca_request(LarthecaHandle *handle, const char *method,
                       const char *path, const char *body,
                       const char *session, const char *unlock);
/* Binary upload chunks only; body is 1..512 KiB, not a C string. */
char *lartheca_upload_chunk(LarthecaHandle *handle, const char *path,
                            const uint8_t *body, uintptr_t len,
                            const char *session, const char *unlock);
char *lartheca_redeem(LarthecaHandle *handle, const char *path,
                      const char *body);
/* Returns an owned server ticket without a redemption secret. */
char *lartheca_server_locator(LarthecaHandle *handle);
/* Starts a playback session and returns a loopback URL, never the server token. */
char *lartheca_playback_start(LarthecaHandle *handle, const char *item,
    const char *options, const char *session, const char *unlock, const char *nonce);
void lartheca_playback_stop(LarthecaHandle *handle);
void lartheca_disconnect(LarthecaHandle *handle);
void lartheca_free(char *value);

#ifdef __cplusplus
}
#endif
#endif
