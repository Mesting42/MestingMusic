#include <jni.h>
#include <dlfcn.h>
#include <array>
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <limits>
#include <mutex>
#include <new>
#include <vector>

namespace {
using GetInterface = jlong (*)(JNIEnv*, jclass);
using Initialize = bool (*)();
using Version = std::uint32_t (*)();
using Create = void* (*)(const void*, int, const void*, int, std::uint32_t, int*);
using Destroy = void (*)(void*);
using SetInt = bool (*)(void*, int);
using Rate = int (*)(void*);
using Process = int (*)(void*, const void*, void*, int);

// The official owner caches one initialized interface for the process. Keep
// the dlopen reference with that interface, while each decoder owns/releases
// its own profile handle. Function table entries have no C++ vptr header.
struct Runtime { void* library = nullptr; void** api = nullptr; std::mutex mutex; };
Runtime runtime;
template<class Function> Function api(int index) { return reinterpret_cast<Function>(runtime.api[index]); }
struct State {
    void* effect = nullptr;
    std::vector<std::uint8_t> profile;
    int encoding = 0;
    int frame_bytes = 0;
    int sample_rate = 0;
    std::int64_t pending_frames = 0;
};
void fail(JNIEnv* env, const char* message) {
    jclass type = env->FindClass("java/lang/IllegalStateException");
    if (type != nullptr) { env->ThrowNew(type, message); env->DeleteLocalRef(type); }
}
State* from(jlong handle) { return reinterpret_cast<State*>(static_cast<std::uintptr_t>(handle)); }
void close(State* state) {
    if (state == nullptr) return;
    if (state->effect != nullptr) {
        std::lock_guard<std::mutex> guard(runtime.mutex);
        api<Destroy>(4)(state->effect);
    }
    delete state;
}
[[maybe_unused]] bool initialize(JNIEnv* env, jclass type) {
    if (runtime.api != nullptr) return true;
    void* library = dlopen("libvipercreativecore.so", RTLD_NOW | RTLD_LOCAL);
    auto get = library == nullptr ? nullptr : reinterpret_cast<GetInterface>(dlsym(library,
        "Java_com_kugou_common_player_kugouplayer_ViPERCreativeCore_nativeGetInterface"));
    void** table = get == nullptr ? nullptr : reinterpret_cast<void**>(static_cast<std::uintptr_t>(get(env, type)));
    if (table == nullptr || !reinterpret_cast<Initialize>(table[0])()) {
        if (library != nullptr) dlclose(library);
        return false;
    }
    runtime.library = library;
    runtime.api = table;
    return true;
}
std::uint8_t* buffer(JNIEnv* env, jobject value, int offset, int bytes) {
    auto* result = static_cast<std::uint8_t*>(env->GetDirectBufferAddress(value));
    if (result == nullptr || offset < 0 || bytes < 0 ||
            static_cast<jlong>(offset) + bytes > env->GetDirectBufferCapacity(value)) {
        fail(env, "Invalid CreativeCore PCM range"); return nullptr;
    }
    return result + offset;
}
[[maybe_unused]] std::uint32_t word(const std::vector<std::uint8_t>& data, std::size_t offset) {
    return static_cast<std::uint32_t>(data[offset]) |
        (static_cast<std::uint32_t>(data[offset + 1]) << 8) |
        (static_cast<std::uint32_t>(data[offset + 2]) << 16) |
        (static_cast<std::uint32_t>(data[offset + 3]) << 24);
}
}  // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_com_ryanheise_just_1audio_KugouCreativeNativeBridge_nativeCreate(
        JNIEnv* env, jclass type, jint rate, jint encoding, jbyteArray profile) {
#if !defined(__aarch64__) && !defined(__arm__)
    (void) type; (void) rate; (void) encoding; (void) profile;
    fail(env, "Unverified official CreativeCore ABI"); return 0;
#else
    if (rate <= 0 || (encoding != 2 && encoding != 4) || profile == nullptr) {
        fail(env, "Unsupported CreativeCore format"); return 0;
    }
    const jsize bytes = env->GetArrayLength(profile);
    if (bytes < 24 || bytes > 1024 * 1024) { fail(env, "Invalid CreativeCore profile size"); return 0; }
    auto* state = new (std::nothrow) State();
    if (state == nullptr) { fail(env, "Could not allocate CreativeCore state"); return 0; }
    try { state->profile.resize(bytes); }
    catch (const std::bad_alloc&) { close(state); fail(env, "Could not allocate CreativeCore profile"); return 0; }
    env->GetByteArrayRegion(profile, 0, bytes, reinterpret_cast<jbyte*>(state->profile.data()));
    if (env->ExceptionCheck()) { close(state); return 0; }
    const auto& data = state->profile;
    const auto code_bytes = word(data, 12);
    if (code_bytes == 0 || code_bytes > data.size() - 20) {
        close(state); fail(env, "Invalid CreativeCore code range"); return 0;
    }
    const auto main_offset = 20 + code_bytes;
    const auto main_bytes = word(data, main_offset - 4);
    if (main_bytes == 0 || main_bytes != data.size() - main_offset) {
        close(state); fail(env, "Invalid CreativeCore main range"); return 0;
    }
    bool ready = false;
    {
        std::lock_guard<std::mutex> guard(runtime.mutex);
        ready = initialize(env, type);
        if (ready) {
            const std::uint32_t version = (word(data, 0) << 24) | (word(data, 4) << 16) | word(data, 8);
            ready = version <= api<Version>(2)();
            if (ready) {
                int status = 0;
                // The owning createHandle passes MAIN before CODE. Reversing
                // them can crash the vendor VM even when both lengths fit.
                state->effect = api<Create>(3)(data.data() + main_offset, main_bytes,
                    data.data() + 16, code_bytes, 0xdeadbeef, &status);
            }
        }
    }
    if (!ready || state->effect == nullptr) { close(state); fail(env, "Official CreativeCore profile unavailable"); return 0; }
    // Owner clamps with api14 as maximum and api13 as minimum. Reject a rate
    // needing its separate resampler until that conversion is implemented.
    const int minimum = api<Rate>(13)(state->effect), maximum = api<Rate>(14)(state->effect);
    if (rate < minimum || rate > maximum || !api<SetInt>(5)(state->effect, rate) ||
            !api<SetInt>(6)(state->effect, 2)) {
        close(state); fail(env, "CreativeCore format requires conversion"); return 0;
    }
    state->sample_rate = rate;
    state->encoding = encoding;
    state->frame_bytes = 2 * encoding;
    return static_cast<jlong>(reinterpret_cast<std::uintptr_t>(state));
#endif
}

extern "C" JNIEXPORT jint JNICALL
Java_com_ryanheise_just_1audio_KugouCreativeNativeBridge_nativeProcess(
        JNIEnv* env, jclass, jlong handle, jobject input, jint offset, jint bytes,
        jobject output, jint out_offset, jint capacity) {
    State* state = from(handle);
    if (state == nullptr || bytes < 0 || bytes % state->frame_bytes != 0 || capacity < bytes) {
        fail(env, "Invalid CreativeCore input"); return 0;
    }
    auto* in = buffer(env, input, offset, bytes);
    if (in == nullptr) return 0;
    auto* out = buffer(env, output, out_offset, capacity);
    if (out == nullptr) return 0;
    const int frames = bytes / state->frame_bytes;
    const int written = api<Process>(state->encoding == 4 ? 12 : 11)(state->effect, in, out, frames);
    if (written < 0 || written > frames) { fail(env, "Official CreativeCore process failed"); return 0; }
    state->pending_frames += frames - written;
    if (state->pending_frames > static_cast<std::int64_t>(state->sample_rate) * 10) {
        fail(env, "Official CreativeCore output stalled"); return 0;
    }
    return written * state->frame_bytes;
}

extern "C" JNIEXPORT jint JNICALL
Java_com_ryanheise_just_1audio_KugouCreativeNativeBridge_nativePendingBytes(JNIEnv* env, jclass, jlong handle) {
    State* state = from(handle);
    const auto bytes = state == nullptr ? -1 : state->pending_frames * state->frame_bytes;
    if (bytes < 0 || bytes > std::numeric_limits<jint>::max()) {
        fail(env, "Invalid CreativeCore cache"); return 0;
    }
    return static_cast<jint>(bytes);
}

extern "C" JNIEXPORT jint JNICALL
Java_com_ryanheise_just_1audio_KugouCreativeNativeBridge_nativeDrain(
        JNIEnv* env, jclass, jlong handle, jobject output, jint offset, jint capacity) {
    State* state = from(handle);
    if (state == nullptr || state->pending_frames * state->frame_bytes > capacity) {
        fail(env, "Invalid CreativeCore tail capacity"); return 0;
    }
    auto* out = buffer(env, output, offset, capacity);
    if (out == nullptr) return 0;
    // The owner feeds 1024 silent frames until its exact delayed frame count
    // is released. Padding is never emitted beyond the actual song duration.
    alignas(16) std::array<std::uint8_t, 1024 * 8> silence{}, processed{};
    const auto process = api<Process>(state->encoding == 4 ? 12 : 11);
    const auto attempts = state->pending_frames / 1024 + 64;
    int bytes = 0;
    for (std::int64_t attempt = 0; state->pending_frames > 0 && attempt < attempts; ++attempt) {
        const int written = process(state->effect, silence.data(), processed.data(), 1024);
        if (written < 0 || written > 1024) { fail(env, "Official CreativeCore tail failed"); return 0; }
        const int frames = static_cast<int>(std::min<std::int64_t>(state->pending_frames, written));
        const int count = frames * state->frame_bytes;
        std::memcpy(out + bytes, processed.data(), count);
        bytes += count;
        state->pending_frames -= frames;
    }
    if (state->pending_frames != 0) { fail(env, "Official CreativeCore tail stalled"); return 0; }
    return bytes;
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouCreativeNativeBridge_nativeDestroy(JNIEnv*, jclass, jlong handle) { close(from(handle)); }
