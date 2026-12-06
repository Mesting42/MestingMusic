#include <jni.h>
#include <dlfcn.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <new>

namespace {
#if defined(__arm__)
#define KUGOU_PCS __attribute__((pcs("aapcs")))
#else
#define KUGOU_PCS
#endif
using Factory = jlong (*)(JNIEnv*, jclass, jint, jbyteArray);
using ViperFactory = void* (*)(int, const void*, int);
using Destroy = void (*)(void*);
using Init = bool (*)(void*, int, int);
using SetInt = void (*)(void*, int);
using SetFloat = void (KUGOU_PCS *)(void*, float);
using SetSource = void (KUGOU_PCS *)(void*, float, float, float, float, float, float);
using Rotate = bool (*)(void*, const void*, void*);
using Process = void (*)(void*, void*, int);
using Command = int (*)(void*, unsigned, unsigned, void*, unsigned*, void*);
constexpr int kFrames = 128;
struct Packet { std::int32_t id, bytes, value; };
static_assert(sizeof(Packet) == 12, "Official V4A command layout");

// Exact resetDefault (onSetParam type 6) packets from the shipped serializer.
// They do not contain A1's Freestyle profile gain. Echo/reverb remain off.
[[maybe_unused]] constexpr Packet kReset[] = {
    {65538,4,0}, {65589,4,0}, {65544,4,0}, {65546,4,0}, {65548,4,0},
    {65551,4,0}, {65595,4,0}, {65553,4,0}, {65557,4,0}, {65559,4,0},
    {65597,4,0}, {65565,4,0}, {65603,4,0}, {65574,4,0}, {65578,4,0},
    {65581,4,0}, {65583,4,0}, {65584,4,0}, {65586,4,100}, {65607,4,100},
    {65587,4,0}, {65588,4,100}, {65608,4,100}, {65609,4,0}, {65626,4,0},
};
struct State {
    void* effect_library = nullptr;
    void* viper_library = nullptr;
    void* rotator = nullptr;
    void* surround = nullptr;
    void* viper = nullptr;
    int encoding = 0;
    std::uint64_t block_count = 0;
    int silence_bytes = 0;
    float angle = 0;
    float elevation = -20;
};
template<class Function> Function slot(void* object, int index) {
    return reinterpret_cast<Function>((*reinterpret_cast<void***>(object))[index]);
}
void fail(JNIEnv* env, const char* message) {
    jclass type = env->FindClass("java/lang/IllegalStateException");
    if (type != nullptr) { env->ThrowNew(type, message); env->DeleteLocalRef(type); }
}
void close(State* state) {
    if (state == nullptr) return;
    if (state->rotator != nullptr) slot<Destroy>(state->rotator, 0)(state->rotator);
    if (state->surround != nullptr) slot<Destroy>(state->surround, 0)(state->surround);
    if (state->viper != nullptr) slot<Destroy>(state->viper, 0)(state->viper);
    if (state->viper_library != nullptr) dlclose(state->viper_library);
    if (state->effect_library != nullptr) dlclose(state->effect_library);
    delete state;
}
State* from(jlong handle) { return reinterpret_cast<State*>(static_cast<std::uintptr_t>(handle)); }
[[maybe_unused]] bool command(State* state, Packet packet) {
    return slot<Command>(state->viper, 3)(state->viper, 2, sizeof(packet), &packet, nullptr, nullptr) == 0;
}

// AdvanceSource's default rotating branch. The renderer receives the same
// six physical source parameters; no host spatial audio approximation runs.
// See rotate-control-trace.json for 145 isolated official control evaluations.
[[maybe_unused]] void advance(State* state) {
    state->angle -= 2.5f;
    if (state->angle < -180) state->angle += 360;
    float left = state->angle - 17;
    if (left < -180) left += 360;
    const float right = state->angle + 17;
    const float rear = state->angle <= 0 ? state->angle : state->angle - 360;
    if (rear >= -180 && rear < 0) state->elevation = rear >= -90 ? -30 : -20;
    if (rear >= -360 && rear < -180) state->elevation = rear >= -270 ? -20 : -30;
    const float radians = rear * 3.140000104904175f / 180;
    const float cosine = std::cos(radians), sine = std::sin(radians);
    const float distance = std::sqrt(cosine * cosine * 62500 + sine * sine * 19600) / 100;
    slot<SetSource>(state->rotator, 4)(state->rotator,
        state->elevation, left, distance, state->elevation, right, distance);
}
}  // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_com_ryanheise_just_1audio_KugouRotateNativeBridge_nativeCreate(
        JNIEnv* env, jclass type, jint rate, jint encoding) {
#if !defined(__aarch64__) && !defined(__arm__)
    (void) type; (void) rate; (void) encoding;
    fail(env, "Unverified official rotate ABI"); return 0;
#else
    // The official owner resamples all other rates/channels to 44100 stereo.
    // This bridge accepts that native format until the same resampler is
    // available, rather than silently changing the scene's timing or pitch.
    if (rate != 44100 || (encoding != 2 && encoding != 4)) {
        fail(env, "Unsupported rotate PCM format"); return 0;
    }
    auto* state = new (std::nothrow) State();
    if (state == nullptr) { fail(env, "Could not allocate rotate state"); return 0; }
    state->encoding = encoding;
    state->silence_bytes = rate * 2 * encoding / 10;
    state->effect_library = dlopen("libeffect0.so", RTLD_NOW | RTLD_LOCAL);
    auto factory = state->effect_library == nullptr ? nullptr : reinterpret_cast<Factory>(dlsym(
        state->effect_library, "Java_com_kugou_common_player_kugouplayer_effect_EffectInstanceCreator_createEffectInstance0"));
    if (factory == nullptr) { close(state); fail(env, "Official rotate factory unavailable"); return 0; }
    state->rotator = reinterpret_cast<void*>(static_cast<std::uintptr_t>(factory(env, type, 15, nullptr)));
    state->surround = reinterpret_cast<void*>(static_cast<std::uintptr_t>(factory(env, type, 2, nullptr)));
    if (env->ExceptionCheck() || state->rotator == nullptr || state->surround == nullptr) {
        close(state);
        if (!env->ExceptionCheck()) fail(env, "Official rotate creation failed");
        return 0;
    }
    if (!slot<Init>(state->rotator, 3)(state->rotator, rate, kFrames)) {
        close(state); fail(env, "Official rotate initialization failed"); return 0;
    }
    // ViPER3DEffect::_initSurroundHandle's own defaults, without A1's EQ or
    // additional controller modes. WYF is the downstream official processor.
    slot<SetInt>(state->surround, 7)(state->surround, 1);
    slot<SetFloat>(state->surround, 8)(state->surround, 2);
    slot<SetFloat>(state->surround, 9)(state->surround, 1);
    slot<SetFloat>(state->surround, 10)(state->surround, 8);
    slot<SetInt>(state->surround, 4)(state->surround, 2);
    state->viper_library = dlopen("libviper4android.so", RTLD_NOW | RTLD_LOCAL);
    auto viper_factory = state->viper_library == nullptr ? nullptr : reinterpret_cast<ViperFactory>(dlsym(
        state->viper_library, "_ZN11KugouPlayer33InstanceCreatorImpl_viper4android8instanceEiPKvi"));
    state->viper = viper_factory == nullptr ? nullptr : viper_factory(17, nullptr, 0);
    if (state->viper == nullptr) { close(state); fail(env, "Official rotate V4A unavailable"); return 0; }
    if (!command(state, {0x9002,4,rate}) || !command(state, {0x9001,4,1}) ||
            !command(state, {0x9003,4,1}) || !command(state, {0x10001,4,1})) {
        close(state); fail(env, "Official rotate V4A initialization failed"); return 0;
    }
    for (auto packet : kReset) {
        if (!command(state, packet)) { close(state); fail(env, "Official V4A reset failed"); return 0; }
    }
    // n.F() decodes the default speed 8, echo=false, reverb=false. n.j0(8)
    // is 100 and the owner derives an interval max(2, int(34/(100/100))).
    command(state, {65574,4,0}); command(state, {65586,4,100});
    command(state, {65544,4,0}); command(state, {65586,4,100});
    advance(state);  // _LoadEffectThreadLoop primes the first source pair.
    return static_cast<jlong>(reinterpret_cast<std::uintptr_t>(state));
#endif
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouRotateNativeBridge_nativeProcess(
        JNIEnv* env, jclass, jlong handle, jobject block) {
    State* state = from(handle);
    auto* bytes = env->GetDirectBufferAddress(block);
    const jlong capacity = env->GetDirectBufferCapacity(block);
    if (state == nullptr || bytes == nullptr || capacity != kFrames * 2 * state->encoding) {
        fail(env, "Invalid rotate PCM window"); return;
    }
    if (!slot<Rotate>(state->rotator, state->encoding == 4 ? 6 : 5)(state->rotator, bytes, bytes)) {
        fail(env, "Official rotate processing failed"); return;
    }
    if (++state->block_count % 34 == 0) advance(state);
    slot<Process>(state->surround, state->encoding == 4 ? 12 : 11)(state->surround, bytes, kFrames);
    // onFlush silences its first 100ms after a new timeline; this preserves
    // the owner's startup behavior without dropping or inserting song frames.
    int muted = std::min(state->silence_bytes, static_cast<int>(capacity));
    if (muted > 0) { std::memset(bytes, 0, muted); state->silence_bytes -= muted; }
    slot<Process>(state->viper, state->encoding == 4 ? 5 : 4)(state->viper, bytes, kFrames);
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouRotateNativeBridge_nativeDestroy(
        JNIEnv*, jclass, jlong handle) { close(from(handle)); }
