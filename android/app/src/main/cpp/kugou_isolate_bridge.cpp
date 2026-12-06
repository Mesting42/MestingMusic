#include <jni.h>
#include <dlfcn.h>
#include <cstdint>
#include <limits>
#include <new>

namespace {

// 20.8.8 effect0 type 24: ARM64 vptr 0x233420, ARMv7 vptr 0x1d78a8.
// The owning IsolateEffect::_initHandle and onProcess define these signatures;
// isolate-arm{64,32}-vtable.json and both owner disassemblies record the ABI.
#if defined(__arm__)
#define KUGOU_PCS __attribute__((pcs("aapcs")))
#else
#define KUGOU_PCS
#endif
using Factory = jlong (*)(JNIEnv*, jclass, jint, jbyteArray);
using Destroy = void (*)(void*);
using Init = void (*)(void*, int);
using Bass = void (*)(void*, int, int);
using Environment = void (KUGOU_PCS *)(void*, float, float);
using Process = int (KUGOU_PCS *)(void*, const void*, void*, int, float, float, float);
using Cached = int (*)(void*, int);
using Drain = int (*)(void*, void*, int);

struct State {
    void* library = nullptr;
    void* effect = nullptr;
    int frame_bytes = 0;
    bool floating = false;
};

template<class Function> Function slot(void* object, int index) {
    return reinterpret_cast<Function>((*reinterpret_cast<void***>(object))[index]);
}
void fail(JNIEnv* env, const char* message) {
    jclass type = env->FindClass("java/lang/IllegalStateException");
    if (type != nullptr) {
        env->ThrowNew(type, message);
        env->DeleteLocalRef(type);
    }
}
void close(State* state) {
    if (state == nullptr) return;
    if (state->effect != nullptr) slot<Destroy>(state->effect, 0)(state->effect);
    if (state->library != nullptr) dlclose(state->library);
    delete state;
}
State* from(jlong handle) {
    return reinterpret_cast<State*>(static_cast<std::uintptr_t>(handle));
}
std::uint8_t* buffer(JNIEnv* env, jobject value, jint offset, jint count) {
    auto* bytes = static_cast<std::uint8_t*>(env->GetDirectBufferAddress(value));
    const jlong capacity = env->GetDirectBufferCapacity(value);
    if (bytes == nullptr || offset < 0 || count < 0 ||
            static_cast<jlong>(offset) + count > capacity) {
        fail(env, "Invalid isolate direct buffer");
        return nullptr;
    }
    return bytes + offset;
}
// The two caches are independent and measured in frames. Check arithmetic
// before asking Java to allocate or passing any output pointer to the vendor.
int pending(State* state) {
    const auto cached = slot<Cached>(state->effect, 9);
    const int first = cached(state->effect, 1);
    const int second = cached(state->effect, 2);
    const std::int64_t bytes = (static_cast<std::int64_t>(first) + second) * state->frame_bytes;
    return first < 0 || second < 0 || bytes > std::numeric_limits<jint>::max()
            ? -1 : static_cast<int>(bytes);
}
}  // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_com_ryanheise_just_1audio_KugouIsolateNativeBridge_nativeCreate(
        JNIEnv* env, jclass type, jint sample_rate, jint encoding) {
#if !defined(__aarch64__) && !defined(__arm__)
    (void) type; (void) sample_rate; (void) encoding;
    fail(env, "Unverified official isolate ABI");
    return 0;
#else
    if (sample_rate <= 0 || (encoding != 2 && encoding != 4)) {
        fail(env, "Unsupported isolate PCM format");
        return 0;
    }
    auto* state = new (std::nothrow) State();
    if (state == nullptr) { fail(env, "Could not allocate isolate state"); return 0; }
    state->frame_bytes = 2 * encoding;
    state->floating = encoding == 4;
    state->library = dlopen("libeffect0.so", RTLD_NOW | RTLD_LOCAL);
    auto factory = state->library == nullptr ? nullptr : reinterpret_cast<Factory>(
        dlsym(state->library, "Java_com_kugou_common_player_kugouplayer_effect_EffectInstanceCreator_createEffectInstance0"));
    if (factory == nullptr) { close(state); fail(env, "Official isolate factory unavailable"); return 0; }
    // The type-24 factory defaults to environment=1 for a null parameter blob,
    // matching IsolateEffect's default constructor used by AncientrySoundEffect.
    state->effect = reinterpret_cast<void*>(static_cast<std::uintptr_t>(factory(env, type, 24, nullptr)));
    if (env->ExceptionCheck() || state->effect == nullptr) {
        close(state);
        if (!env->ExceptionCheck()) fail(env, "Official isolate creation failed");
        return 0;
    }
    slot<Init>(state->effect, 3)(state->effect, sample_rate);
    slot<Bass>(state->effect, 4)(state->effect, 260, 0);
    // DefaultPrefs.p3=-50 => side=.25, center=.75, total=3 (per-process).
    // AncientrySoundEffect also configures the real virtual environment here.
    slot<Environment>(state->effect, 5)(state->effect, .8f, 3.0f);
    return static_cast<jlong>(reinterpret_cast<std::uintptr_t>(state));
#endif
}

extern "C" JNIEXPORT jint JNICALL
Java_com_ryanheise_just_1audio_KugouIsolateNativeBridge_nativeProcess(
        JNIEnv* env, jclass, jlong handle, jobject input, jint input_offset,
        jint input_bytes, jobject output, jint output_offset, jint capacity) {
    State* state = from(handle);
    if (state == nullptr || input_bytes < 0 || input_bytes % state->frame_bytes != 0 ||
            capacity < input_bytes) { fail(env, "Invalid isolate PCM range"); return 0; }
    auto* in = buffer(env, input, input_offset, input_bytes);
    if (in == nullptr) return 0;
    auto* out = buffer(env, output, output_offset, capacity);
    if (out == nullptr) return 0;
    const int frames = input_bytes / state->frame_bytes;
    // This engine returns at most the requested input frames, including a
    // possible zero while its internal analysis window is filling.
    const int written = slot<Process>(state->effect, state->floating ? 8 : 7)(
            state->effect, in, out, frames, .25f, .75f, 3.0f);
    if (written < 0 || written > frames) { fail(env, "Official isolate processing failed"); return 0; }
    return written * state->frame_bytes;
}

extern "C" JNIEXPORT jint JNICALL
Java_com_ryanheise_just_1audio_KugouIsolateNativeBridge_nativePendingBytes(
        JNIEnv* env, jclass, jlong handle) {
    State* state = from(handle);
    const int bytes = state == nullptr ? -1 : pending(state);
    if (bytes < 0) { fail(env, "Invalid isolate cache size"); return 0; }
    return bytes;
}

extern "C" JNIEXPORT jint JNICALL
Java_com_ryanheise_just_1audio_KugouIsolateNativeBridge_nativeDrain(
        JNIEnv* env, jclass, jlong handle, jobject output, jint offset, jint capacity) {
    State* state = from(handle);
    const int bytes = state == nullptr ? -1 : pending(state);
    if (bytes < 0 || capacity < bytes) { fail(env, "Invalid isolate drain capacity"); return 0; }
    auto* out = buffer(env, output, offset, capacity);
    if (out == nullptr) return 0;
    const auto drain = slot<Drain>(state->effect, state->floating ? 11 : 10);
    int written_bytes = 0;
    for (int part = 1; part <= 2; ++part) {
        const int expected = slot<Cached>(state->effect, 9)(state->effect, part);
        if (expected < 0 || static_cast<std::int64_t>(expected) * state->frame_bytes > capacity - written_bytes) {
            fail(env, "Invalid isolate cache part"); return 0;
        }
        const int frames = drain(state->effect, out + written_bytes, part);
        if (frames < 0 || frames > expected) { fail(env, "Official isolate drain failed"); return 0; }
        written_bytes += frames * state->frame_bytes;
    }
    return written_bytes;
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouIsolateNativeBridge_nativeDestroy(
        JNIEnv*, jclass, jlong handle) { close(from(handle)); }
