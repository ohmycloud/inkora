#ifndef INKORA_MOBILE_H
#define INKORA_MOBILE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum InkoraMobileStatus {
    INKORA_MOBILE_OK = 0,
    INKORA_MOBILE_INVALID_ARGUMENT = 1,
    INKORA_MOBILE_INVALID_HANDLE = 2,
    INKORA_MOBILE_WRONG_THREAD = 3,
    INKORA_MOBILE_ALREADY_OPEN = 4,
    INKORA_MOBILE_WORKSPACE_BUSY = 5,
    INKORA_MOBILE_ENGINE_ERROR = 6,
    INKORA_MOBILE_OUT_OF_MEMORY = 7
};

enum InkoraMobileAction {
    INKORA_MOBILE_KEY = 1,
    INKORA_MOBILE_SELECT = 2,
    INKORA_MOBILE_PAGE = 3,
    INKORA_MOBILE_DISCARD = 4,
    INKORA_MOBILE_ASCII = 5,
    INKORA_MOBILE_SNAPSHOT = 6,
    INKORA_MOBILE_SCHEMA = 7,
    INKORA_MOBILE_SYLLABLE = 8
};

/*
 * Version 1, thread-confined ABI. One runtime per process; one session per client.
 * Paths are borrowed UTF-8 byte spans and copied before open returns. They must
 * be absolute, nonempty, NUL-free and distinct. The caller owns both directories.
 * prepare=1 deploys before opening any client; prepare=0 never deploys.
 * Runtime/workspace ownership is retained through librime finalization.
 * Handles are generation IDs, never native addresses. Closed handles are invalid.
 */
/* Read-only static syllables. Borrowed bytes live for the library lifetime;
 * never pass them to buffer_free. SYLLABLE selects a matching leading syllable
 * by this stable index, preserving unresolved suffix digits; no commit occurs. */
uint32_t inkora_mobile_syllable_count(void);
int inkora_mobile_syllable(uint32_t index, const uint8_t **text, size_t *length);
int inkora_mobile_open(const uint8_t *shared, size_t shared_size,
                       const uint8_t *user, size_t user_size, int prepare,
                       uint64_t *runtime);
int inkora_mobile_close(uint64_t runtime);
int inkora_mobile_client_open(uint64_t runtime, uint64_t *client);
int inkora_mobile_client_close(uint64_t runtime, uint64_t client);

/*
 * KEY accepts printable ASCII and the fixed Rime navigation/editing KeySyms.
 * SELECT is page-relative; PAGE is -1/+1; ASCII is 0/1 and discards preedit.
 * DISCARD is the full core discard, including an active schema switcher.
 * SCHEMA selects 0=full pinyin or 1=nine-key pinyin and enters Chinese mode.
 * A valid destination is checked before discarding composition; invalid values
 * or unavailable schemas preserve it. Deployment never occurs in this action.
 * The returned wire frame is owned by this library, independent of later calls.
 * Copy it, then release exactly once with inkora_mobile_buffer_free, including
 * after JNI allocation/transport failure. Never use a Rime free function on it.
 * No input, preedit, candidates or commits are logged by this ABI.
 */
int inkora_mobile_apply(uint64_t runtime, uint64_t client, uint32_t action,
                        int32_t value, uint8_t **bytes, size_t *size);
void inkora_mobile_buffer_free(uint8_t *bytes, size_t size);

/*
 * Wire frame: little-endian u32 magic=0x314b4e49, version=1, handled, ascii,
 * page, last_page, highlighted, candidate_count; then length-prefixed UTF-8
 * preedit, commit, and candidate_count (text, comment) pairs. Every length is
 * a little-endian u32 byte count. Maximum frame size is 1 MiB, at most 100
 * candidates. No native addresses or platform-specific structures are encoded.
 */

#ifdef __cplusplus
}
#endif
#endif
