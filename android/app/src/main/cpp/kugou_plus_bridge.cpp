#include <jni.h>
#include <dlfcn.h>
#include <unistd.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <new>
#include <utility>

namespace {
constexpr int kWindowFrames = 1024;
constexpr int kFadeFrames = 16384;
// Unlike the other effect factories, A18 yields a plain function table.
// Its engine handle is a 64-bit identifier on both ARM ABIs.
using Engine = std::uint64_t;
struct Status { int code; char message[256]; };
using Factory = jlong (*)(JNIEnv*, jclass, jint, jbyteArray);
using Create = Engine (*)(Status*);
using Destroy = void (*)(Engine, Status*);
using Initialize = void (*)(Engine, int, int, const char*, const char*, const char*,
        const void*, const void*, const void*, const void*, const void*, const void*, Status*);
using Set = void (*)(Engine, const void*, Status*);
using SetPair = void (*)(Engine, int, int, Status*);
using Process = void (*)(Engine, const float*, int, float**, int*, Status*);
using Drain = void (*)(Engine, float**, int*, Status*);
using ReleaseOutput = void (*)(Engine, float*);

// Default profile from the shipped Java configurator and owner's native
// struct layout. Each integer and float is one little-endian 32-bit field.
struct Presence { int enabled; float frequency, gain, q; };
struct Spatial { int mode, delay; float width, sideMix; int haasDelay; float position[11]; };
struct Ictd { int enabled; float spacing; int delay, parity; float transition; };
struct Limiter { float threshold; int stereoLink; };
// mixModules includes both the limiter bit and post-mix EQ position bit.
constexpr int kDebug[] = {0, 1, 1, 3, 3, 3, 1, 0, 1};
constexpr float kVocalWyf[] = {.1f, 2.5f, 8, -1, 1, 2200, .33f, 23};
constexpr float kMusicWyf[] = {1.5f, 2.5f, 8, -1, 1, 2200, .33f, 23};
constexpr int kIir[] = {0, 0, 17, 17, 10, 10, 0, 10, -17, -10, 0};
constexpr Limiter kLimiter{0, 0};
constexpr float kInputGain[] = {1, 1, 1, 1};
constexpr float kGainDb[] = {0, 0};
constexpr Presence kPresence{0, 1000, .5f, .2f};
constexpr Spatial kSpatial{3, 115, 1, 0, 115, {0, 0, 2.5f, .75f, 1, 75, 65, 15, 100, 50, 2}};
constexpr Ictd kIctd{0, 200, 16, 0, 0};
constexpr float kEcho[] = {.3f, .95f, 250, 5000, 3, .45f, 150};
static_assert(sizeof(Status) == 260 && sizeof(Spatial) == 64 && sizeof(Ictd) == 20);

struct State {
    void* library = nullptr;
    void** api = nullptr;
    Engine engine = 0;
    int encoding = 0;
    int used_frames = 0;
    int pending_frames = 0;
    int fade_position = 0;
    alignas(16) std::array<float, kWindowFrames * 2> window{};
};
template<class Function> Function slot(State* state, int index) {
    return reinterpret_cast<Function>(state->api[index]);
}
State* from(jlong handle) { return reinterpret_cast<State*>(static_cast<std::uintptr_t>(handle)); }
void close(State* state) {
    if (state == nullptr) return;
    if (state->engine != 0) slot<Destroy>(state, 1)(state->engine, nullptr);
    if (state->library != nullptr) dlclose(state->library);
    delete state;
}
void fail(JNIEnv* env, const char* message) {
    jclass type = env->FindClass("java/lang/IllegalStateException");
    if (type != nullptr) { env->ThrowNew(type, message); env->DeleteLocalRef(type); }
}

struct PathChars {
    JNIEnv* env;
    jstring path;
    const char* chars;
    PathChars(JNIEnv* e, jstring value) : env(e), path(value),
        chars(value == nullptr || e->ExceptionCheck() ? nullptr : e->GetStringUTFChars(value, nullptr)) {}
    ~PathChars() { if (chars != nullptr) env->ReleaseStringUTFChars(path, chars); }
};

[[maybe_unused]] bool configure(State* state, int rate, const char* model, const char* inference, const char* separator) {
    Status status{};
    state->engine = slot<Create>(state, 0)(&status);
    if (state->engine == 0 || status.code != 0) return false;
    // The owning player passes music first and vocal second in initialize.
    slot<Initialize>(state, 2)(state->engine, rate, 2, model, inference, separator,
            kDebug, kMusicWyf, kVocalWyf, kIir, &kLimiter, kInputGain, &status);
    if (status.code != 0) return false;
    for (const auto& entry : {std::pair<int, const void*>{7, kEcho}, {19, kGainDb},
            {20, kGainDb}, {21, &kPresence}, {22, &kSpatial}, {23, &kIctd}}) {
        slot<Set>(state, entry.first)(state->engine, entry.second, &status);
        if (status.code != 0) return false;
    }
    slot<SetPair>(state, 11)(state->engine, 0, 1, &status);
    return status.code == 0;
}

std::uint8_t* bytes(JNIEnv* env, jobject buffer, int offset, int count) {
    auto* address = static_cast<std::uint8_t*>(env->GetDirectBufferAddress(buffer));
    if (address == nullptr || offset < 0 || count < 0 ||
            static_cast<jlong>(offset) + count > env->GetDirectBufferCapacity(buffer)) {
        fail(env, "Invalid 3D Liyin Plus buffer");
        return nullptr;
    }
    return address + offset;
}

void readSamples(const std::uint8_t* input, float* output, int frames, int encoding) {
    if (encoding == 4) {
        std::memcpy(output, input, frames * 2 * sizeof(float));
        return;
    }
    for (int i = 0; i < frames * 2; i++) {
        std::int16_t sample;
        std::memcpy(&sample, input + i * 2, 2);
        output[i] = sample * (1.0f / 32768);
    }
}

void writeSamples(State* state, const float* input, std::uint8_t* output, int frames, bool fade) {
    for (int i = 0; i < frames; i++) {
        float gain = 1;
        if (fade && state->fade_position < kFadeFrames) {
            const float t = static_cast<float>(++state->fade_position) / kFadeFrames;
            gain = t * t * (3 - 2 * t);
        }
        for (int channel = 0; channel < 2; channel++) {
            const int index = i * 2 + channel;
            const float value = input[index] * gain;
            if (state->encoding == 4) {
                std::memcpy(output + index * 4, &value, 4);
            } else {
                const float scaled = std::isfinite(value) ? value * 32768 : 0;
                const auto sample = static_cast<std::int16_t>(std::clamp(scaled, -32768.0f, 32767.0f));
                std::memcpy(output + index * 2, &sample, 2);
            }
        }
    }
}

int takeOutput(State* state, float* result, int frames, int available, int capacity, std::uint8_t* output,
        const Status& status, bool fade) {
    const bool valid = status.code == 0 && frames >= 0 && (frames == 0 || result != nullptr);
    const int accepted = valid ? std::min(available, frames) : 0;
    if (accepted > 0 && accepted <= capacity) writeSamples(state, result, output, accepted, fade);
    if (result != nullptr) slot<ReleaseOutput>(state, 14)(state->engine, result);
    return valid && accepted <= capacity ? accepted : -1;
}
}  // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_com_ryanheise_just_1audio_KugouPlusNativeBridge_nativeCreate(
        JNIEnv* env, jclass type, jint rate, jint encoding, jstring model, jstring inference, jstring audio) {
#if !defined(__aarch64__) && !defined(__arm__)
    (void) type; (void) rate; (void) encoding; (void) model; (void) inference; (void) audio;
    fail(env, "Unverified official 3D Liyin Plus ABI"); return 0;
#else
    // The original model runtime is 4 KiB aligned. Keep it out of the process
    // on larger pages so even a strict linker cannot affect ordinary playback.
    if (sysconf(_SC_PAGESIZE) != 4096 || (rate != 44100 && rate != 48000) || (encoding != 2 && encoding != 4)) {
        fail(env, "Unsupported 3D Liyin Plus runtime"); return 0;
    }
    const PathChars model_path(env, model), inference_path(env, inference), audio_path(env, audio);
    if (model_path.chars == nullptr || inference_path.chars == nullptr || audio_path.chars == nullptr) return 0;
    auto* state = new (std::nothrow) State();
    if (state == nullptr) { fail(env, "Could not allocate 3D Liyin Plus state"); return 0; }
    state->encoding = encoding;
    state->library = dlopen("libeffect0.so", RTLD_NOW | RTLD_LOCAL);
    auto factory = state->library == nullptr ? nullptr : reinterpret_cast<Factory>(dlsym(
        state->library, "Java_com_kugou_common_player_kugouplayer_effect_EffectInstanceCreator_createEffectInstance0"));
    if (factory != nullptr) state->api = reinterpret_cast<void**>(static_cast<std::uintptr_t>(
        factory(env, type, 862746992, nullptr)));
    if (env->ExceptionCheck() || state->api == nullptr ||
            !configure(state, rate, model_path.chars, inference_path.chars, audio_path.chars)) {
        close(state);
        if (!env->ExceptionCheck()) fail(env, "Official 3D Liyin Plus initialization failed");
        return 0;
    }
    return static_cast<jlong>(reinterpret_cast<std::uintptr_t>(state));
#endif
}

extern "C" JNIEXPORT jint JNICALL
Java_com_ryanheise_just_1audio_KugouPlusNativeBridge_nativeProcess(
        JNIEnv* env, jclass, jlong handle, jobject input, jint offset, jint input_bytes,
        jobject output, jint out_offset, jint capacity) {
    State* state = from(handle);
    if (state == nullptr) { fail(env, "3D Liyin Plus processor is closed"); return 0; }
    const int frame_bytes = 2 * state->encoding;
    if (input_bytes % frame_bytes != 0 || capacity % frame_bytes != 0) {
        fail(env, "Incomplete 3D Liyin Plus PCM frame"); return 0;
    }
    const auto* source = bytes(env, input, offset, input_bytes);
    if (source == nullptr) return 0;
    auto* target = bytes(env, output, out_offset, capacity);
    if (target == nullptr) return 0;
    int remaining = input_bytes / frame_bytes;
    int written = 0;
    while (remaining > 0) {
        const int count = std::min(remaining, kWindowFrames - state->used_frames);
        readSamples(source, state->window.data() + state->used_frames * 2, count, state->encoding);
        state->pending_frames += count;
        state->used_frames += count;
        remaining -= count;
        source += count * frame_bytes;
        if (state->used_frames != kWindowFrames) continue;
        float* result = nullptr;
        int frames = 0;
        Status status{};
        slot<Process>(state, 12)(state->engine, state->window.data(), kWindowFrames, &result, &frames, &status);
        const int copied = takeOutput(state, result, frames, state->pending_frames,
                capacity / frame_bytes - written, target + written * frame_bytes, status, true);
        if (copied < 0 || state->pending_frames > kWindowFrames * 64) {
            fail(env, "Official 3D Liyin Plus processing failed"); return 0;
        }
        state->used_frames = 0;
        state->pending_frames -= copied;
        written += copied;
    }
    return written * frame_bytes;
}

extern "C" JNIEXPORT jint JNICALL
Java_com_ryanheise_just_1audio_KugouPlusNativeBridge_nativePendingBytes(JNIEnv*, jclass, jlong handle) {
    const State* state = from(handle);
    return state == nullptr ? 0 : state->pending_frames * 2 * state->encoding;
}

extern "C" JNIEXPORT jint JNICALL
Java_com_ryanheise_just_1audio_KugouPlusNativeBridge_nativeDrain(
        JNIEnv* env, jclass, jlong handle, jobject output, jint offset, jint capacity) {
    State* state = from(handle);
    if (state == nullptr || capacity < state->pending_frames * 2 * state->encoding) {
        fail(env, "Invalid 3D Liyin Plus tail capacity"); return 0;
    }
    auto* target = bytes(env, output, offset, capacity);
    if (target == nullptr) return 0;
    float* result = nullptr;
    int frames = 0;
    Status status{};
    const int delayed = state->pending_frames - state->used_frames;
    if (delayed > 0) slot<Drain>(state, 13)(state->engine, &result, &frames, &status);
    const int frame_bytes = 2 * state->encoding;
    const int copied = takeOutput(state, result, frames, delayed, capacity / frame_bytes, target, status, false);
    if (copied < 0) { fail(env, "Official 3D Liyin Plus drain failed"); return 0; }
    // The owner passes through the final incomplete inference window after
    // draining earlier processed blocks. It never emits the engine's padding.
    writeSamples(state, state->window.data(), target + copied * frame_bytes, state->used_frames, false);
    const int written = (copied + state->used_frames) * frame_bytes;
    state->pending_frames = 0;
    state->used_frames = 0;
    return written;
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouPlusNativeBridge_nativeDestroy(JNIEnv*, jclass, jlong handle) { close(from(handle)); }
