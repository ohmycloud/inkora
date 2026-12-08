#define _DARWIN_C_SOURCE
#define _GNU_SOURCE
#include "inkora_mobile.h"
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define CHECK(value) do { if (!(value)) { fprintf(stderr, "FAIL: mobile ABI checkpoint %d\n", __LINE__); return 1; } } while (0)

static uint32_t read32(const uint8_t *bytes) {
    return (uint32_t)bytes[0] | (uint32_t)bytes[1] << 8 | (uint32_t)bytes[2] << 16 | (uint32_t)bytes[3] << 24;
}

static int command(uint64_t runtime, uint64_t client, uint32_t action, int value, uint8_t **bytes, size_t *size) {
    return inkora_mobile_apply(runtime, client, action, value, bytes, size);
}

static void *wrong_thread(void *ptr) {
    uint64_t runtime = *(uint64_t *)ptr;
    return (void *)(intptr_t)inkora_mobile_close(runtime);
}

int main(int argc, char **argv) {
    CHECK(argc == 2);
    char *shared = realpath(argv[1], NULL);
    CHECK(shared != NULL);
    char user[] = "/tmp/inkora-mobile-abi-XXXXXX";
    CHECK(mkdtemp(user) != NULL);
    uint64_t runtime = 99, other = 99, first = 0, second = 0;
    CHECK(inkora_mobile_open((const uint8_t *)"relative", 8, (const uint8_t *)user, strlen(user), 1, &runtime) == INKORA_MOBILE_INVALID_ARGUMENT);
    CHECK(runtime == 0);
    CHECK(inkora_mobile_open((const uint8_t *)shared, strlen(shared), (const uint8_t *)user, strlen(user), 1, &runtime) == 0);
    CHECK(runtime != 0);
    CHECK(inkora_mobile_open((const uint8_t *)shared, strlen(shared), (const uint8_t *)user, strlen(user), 0, &other) == INKORA_MOBILE_ALREADY_OPEN);
    CHECK(other == 0);
    pthread_t thread;
    CHECK(pthread_create(&thread, NULL, wrong_thread, &runtime) == 0);
    void *result = NULL;
    CHECK(pthread_join(thread, &result) == 0);
    CHECK((intptr_t)result == INKORA_MOBILE_WRONG_THREAD);
    CHECK(inkora_mobile_client_open(runtime, &first) == 0);
    CHECK(inkora_mobile_client_open(runtime, &second) == 0);
    CHECK(first != second);
    uint8_t *bytes = NULL;
    size_t size = 0;
    for (const char *key = "nihao"; *key; key++) {
        CHECK(command(runtime, first, INKORA_MOBILE_KEY, *key, &bytes, &size) == 0);
        CHECK(size >= 40 && read32(bytes) == 0x314b4e49);
        inkora_mobile_buffer_free(bytes, size);
    }
    CHECK(command(runtime, first, INKORA_MOBILE_SNAPSHOT, 0, &bytes, &size) == 0);
    uint8_t *retained = bytes;
    size_t retained_size = size;
    uint8_t *copy = malloc(size);
    CHECK(copy != NULL);
    memcpy(copy, bytes, size);
    CHECK(read32(bytes + 28) > 0);
    CHECK(command(runtime, second, INKORA_MOBILE_SNAPSHOT, 0, &bytes, &size) == 0);
    CHECK(read32(bytes + 28) == 0 && read32(bytes + 32) == 0);
    inkora_mobile_buffer_free(bytes, size);
    CHECK(command(runtime, first, INKORA_MOBILE_KEY, -1, &bytes, &size) == INKORA_MOBILE_INVALID_ARGUMENT);
    CHECK(bytes == NULL && size == 0);
    CHECK(command(runtime, first, INKORA_MOBILE_SCHEMA, 2, &bytes, &size) == INKORA_MOBILE_INVALID_ARGUMENT);
    // The desktop bootstrap intentionally has no nine-key schema. Refusal must
    // preserve an existing composition, just as malformed schema values do.
    CHECK(command(runtime, first, INKORA_MOBILE_SCHEMA, 1, &bytes, &size) == INKORA_MOBILE_ENGINE_ERROR);
    CHECK(bytes == NULL && size == 0);
    CHECK(command(runtime, first, INKORA_MOBILE_SNAPSHOT, 0, &bytes, &size) == 0);
    CHECK(size == retained_size && memcmp(retained, bytes, size) == 0);
    inkora_mobile_buffer_free(bytes, size);
    CHECK(command(runtime, first, INKORA_MOBILE_SELECT, 0, &bytes, &size) == 0);
    CHECK(read32(bytes + 32) == 0); // Preedit is empty after commit.
    CHECK(read32(bytes + 36) > 0); // Commit is actual UTF-8 output, never a fixture in core.
    inkora_mobile_buffer_free(bytes, size);
    CHECK(memcmp(retained, copy, retained_size) == 0);
    CHECK(inkora_mobile_client_close(runtime, first) == 0);
    CHECK(command(runtime, first, INKORA_MOBILE_SNAPSHOT, 0, &bytes, &size) == INKORA_MOBILE_INVALID_HANDLE);
    CHECK(inkora_mobile_close(runtime) == 0); // Also destroys the outstanding second client.
    CHECK(memcmp(retained, copy, retained_size) == 0);
    inkora_mobile_buffer_free(retained, retained_size);
    free(copy);
    CHECK(inkora_mobile_close(runtime) == INKORA_MOBILE_INVALID_HANDLE);
    CHECK(inkora_mobile_open((const uint8_t *)shared, strlen(shared), (const uint8_t *)user, strlen(user), 0, &other) == 0);
    CHECK(other != runtime);
    CHECK(inkora_mobile_client_open(runtime, &first) == INKORA_MOBILE_INVALID_HANDLE);
    CHECK(inkora_mobile_close(other) == 0);
    free(shared);
    puts("PASS: mobile C ABI ownership, sessions, retained frames, thread guard and prepared reopen");
    return 0;
}
