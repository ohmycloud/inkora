#include <jni.h>
#include <stdlib.h>
#include "inkora_mobile.h"

static void throw_status(JNIEnv *env, int status) {
    if ((*env)->ExceptionCheck(env)) return;
    const char *name = status == INKORA_MOBILE_OUT_OF_MEMORY ? "java/lang/OutOfMemoryError" : "java/lang/IllegalStateException";
    const char *message = "Inkora native operation failed";
    switch (status) {
        case INKORA_MOBILE_INVALID_ARGUMENT: message = "Invalid Inkora native argument"; break;
        case INKORA_MOBILE_INVALID_HANDLE: message = "Inkora native handle is closed"; break;
        case INKORA_MOBILE_WRONG_THREAD: message = "Inkora native thread mismatch"; break;
        case INKORA_MOBILE_ALREADY_OPEN: message = "Inkora runtime is already open"; break;
        case INKORA_MOBILE_WORKSPACE_BUSY: message = "Inkora workspace is in use"; break;
        case INKORA_MOBILE_OUT_OF_MEMORY: message = "Inkora native allocation failed"; break;
        default: break;
    }
    jclass type = (*env)->FindClass(env, name);
    if (type) {
        (*env)->ThrowNew(env, type, message);
        (*env)->DeleteLocalRef(env, type);
    }
}

// Java supplies standard UTF-8 bytes. JNI modified UTF-8 is never used for data.
static uint8_t *path_bytes(JNIEnv *env, jbyteArray input, size_t *size) {
    if (!input) { throw_status(env, INKORA_MOBILE_INVALID_ARGUMENT); return NULL; }
    jsize count = (*env)->GetArrayLength(env, input);
    if (count <= 0 || count > 4096) { throw_status(env, INKORA_MOBILE_INVALID_ARGUMENT); return NULL; }
    uint8_t *bytes = malloc((size_t)count);
    if (!bytes) { throw_status(env, INKORA_MOBILE_OUT_OF_MEMORY); return NULL; }
    (*env)->GetByteArrayRegion(env, input, 0, count, (jbyte *)bytes);
    if ((*env)->ExceptionCheck(env)) { free(bytes); return NULL; }
    *size = (size_t)count;
    return bytes;
}

JNIEXPORT jlong JNICALL Java_dev_inkora_android_NativeEngine_open(JNIEnv *env, jclass type, jbyteArray shared, jbyteArray user, jboolean prepare) {
    (void)type;
    size_t shared_size = 0, user_size = 0;
    uint8_t *shared_bytes = path_bytes(env, shared, &shared_size);
    if (!shared_bytes) return 0;
    uint8_t *user_bytes = path_bytes(env, user, &user_size);
    if (!user_bytes) { free(shared_bytes); return 0; }
    uint64_t runtime = 0;
    int status = inkora_mobile_open(shared_bytes, shared_size, user_bytes, user_size, prepare ? 1 : 0, &runtime);
    free(user_bytes);
    free(shared_bytes);
    if (status) throw_status(env, status);
    return (jlong)runtime;
}

JNIEXPORT void JNICALL Java_dev_inkora_android_NativeEngine_close(JNIEnv *env, jclass type, jlong runtime) {
    (void)type;
    int status = inkora_mobile_close((uint64_t)runtime);
    if (status) throw_status(env, status);
}

JNIEXPORT jlong JNICALL Java_dev_inkora_android_NativeEngine_clientOpen(JNIEnv *env, jclass type, jlong runtime) {
    (void)type;
    uint64_t client = 0;
    int status = inkora_mobile_client_open((uint64_t)runtime, &client);
    if (status) throw_status(env, status);
    return (jlong)client;
}

JNIEXPORT void JNICALL Java_dev_inkora_android_NativeEngine_clientClose(JNIEnv *env, jclass type, jlong runtime, jlong client) {
    (void)type;
    int status = inkora_mobile_client_close((uint64_t)runtime, (uint64_t)client);
    if (status) throw_status(env, status);
}

JNIEXPORT jbyteArray JNICALL Java_dev_inkora_android_NativeEngine_apply(JNIEnv *env, jclass type, jlong runtime, jlong client, jint action, jint value) {
    (void)type;
    uint8_t *bytes = NULL;
    size_t size = 0;
    int status = inkora_mobile_apply((uint64_t)runtime, (uint64_t)client, (uint32_t)action, value, &bytes, &size);
    if (status) { throw_status(env, status); return NULL; }
    jbyteArray result = (*env)->NewByteArray(env, (jsize)size);
    if (result) (*env)->SetByteArrayRegion(env, result, 0, (jsize)size, (const jbyte *)bytes);
    inkora_mobile_buffer_free(bytes, size);
    return result;
}

JNIEXPORT jobjectArray JNICALL Java_dev_inkora_android_NativeEngine_syllables(JNIEnv *env, jclass cls) {
    (void)cls;
    jclass string = (*env)->FindClass(env, "java/lang/String");
    if (!string) return NULL;
    uint32_t count = inkora_mobile_syllable_count();
    jobjectArray result = (*env)->NewObjectArray(env, (jsize)count, string, NULL);
    (*env)->DeleteLocalRef(env, string);
    if (!result) return NULL;
    for (uint32_t i = 0; i < count; i++) {
        const uint8_t *text = NULL; size_t size = 0;
        int status = inkora_mobile_syllable(i, &text, &size);
        if (status || size > 6) { throw_status(env, status ? status : INKORA_MOBILE_INVALID_ARGUMENT); return NULL; }
        // This API returns only public lowercase ASCII syllables, never user text.
        char value[7]; for (size_t k = 0; k < size; k++) value[k] = (char)text[k]; value[size] = 0;
        jstring word = (*env)->NewStringUTF(env, value);
        if (!word) return NULL;
        (*env)->SetObjectArrayElement(env, result, (jsize)i, word);
        (*env)->DeleteLocalRef(env, word);
        if ((*env)->ExceptionCheck(env)) return NULL;
    }
    return result;
}
