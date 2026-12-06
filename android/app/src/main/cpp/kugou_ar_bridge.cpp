#include <jni.h>
#include <dlfcn.h>
#include <cstdint>
#include <array>
#include <cmath>
#include <new>

namespace {
// Type 25 creates a manager, not an audio engine. The engine has no destructor
// at slot zero: it is released through manager slot 4. These contracts come
// from the 20.8.8 ViperAREffect owner and both effect0 ABI tables.
#if defined(__arm__)
#define KUGOU_PCS __attribute__((pcs("aapcs")))
#else
#define KUGOU_PCS
#endif
using Factory = jlong (*)(JNIEnv*, jclass, jint, jbyteArray);
using Destroy = void (*)(void*);
using CreateEngine = void* (*)(void*, int, int, int, int);
using ReleaseEngine = void (*)(void*, void*);
using ChannelMask = int (*)(void*, int);
using SupportsSpeaker = bool (*)(void*, int, int);
using ValidSpeaker = bool (*)(void*, int);
using Gain = void (KUGOU_PCS *)(void*, float);
using Listener = void (KUGOU_PCS *)(void*, float, float, float, int);
using AddSpeaker = int (KUGOU_PCS *)(void*, int, int, float, float, float, float);
using MoveSpeaker = void (KUGOU_PCS *)(void*, int, float, float, float);
using Process = void (*)(void*, const void*, void*);
constexpr int kFrames = 1024;

struct State {
    void* library = nullptr;
    void* manager = nullptr;
    void* engine = nullptr;
    int encoding = 0;
    bool space = false;
    float angle = 0;
    std::array<int, 7> speaker_ids{};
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
    if (state->engine != nullptr && state->manager != nullptr) {
        slot<ReleaseEngine>(state->manager, 4)(state->manager, state->engine);
    }
    if (state->manager != nullptr) slot<Destroy>(state->manager, 0)(state->manager);
    if (state->library != nullptr) dlclose(state->library);
    delete state;
}
State* from(jlong handle) {
    return reinterpret_cast<State*>(static_cast<std::uintptr_t>(handle));
}
struct Speaker { float x, y, z; int type, frequency; float gain; };

// entity.h.b(8): the official concert's eight speakers plus seat-local bass.
// The owner filters this list by the engine's actual channel mask, rather
// than converting or inventing speaker types for a stereo output.
[[maybe_unused]] constexpr Speaker kConcert[] = {
    {0, 13.8f, 0, 0, 59, 1.6080002f},
    {-5.5f, 9.5f, 0, 0, 59, .72f},
    {5.5f, 9.5f, 0, 0, 29, .72f},
    {-2.5f, 4.5f, 0, 1, 59, 1.2f},
    {2.5f, 4.5f, 0, 2, 59, 1.2f},
    {0, 9, 0, 6, 30, .57600003f},
    {-16, 3.5f, 0, 4, 59, .72f},
    {16, 3.5f, 0, 5, 59, .72f},
    {0, -2.5f, 0, 6, 30, 1.9200001f},
};
[[maybe_unused]] constexpr Speaker kSpace[] = {
    {-2.1f, 2.44f, -1, 0, 59, 1.1f},
    {0, 2.51f, 1.8f, 0, 59, 1.37f},
    {2.1f, 2.44f, -1, 0, 59, 1.1f},
    {0, 1, 1, 0, 30, 1.37f},
    {-2, -1.5f, -.8f, 4, 59, .93f},
    {2, -1.5f, -.8f, 5, 59, .93f},
    {0, 1, -.4f, 0, 30, 1.28f},
};
}  // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_com_ryanheise_just_1audio_KugouArNativeBridge_nativeCreate(
        JNIEnv* env, jclass type, jint sample_rate, jint encoding, jboolean space) {
#if !defined(__aarch64__) && !defined(__arm__)
    (void) type; (void) sample_rate; (void) encoding; (void) space;
    fail(env, "Unverified official AR ABI");
    return 0;
#else
    if (sample_rate <= 0 || (encoding != 2 && encoding != 4)) {
        fail(env, "Unsupported AR PCM format"); return 0;
    }
    auto* state = new (std::nothrow) State();
    if (state == nullptr) { fail(env, "Could not allocate AR state"); return 0; }
    state->encoding = encoding;
    state->space = space == JNI_TRUE;
    state->speaker_ids.fill(-1);
    state->library = dlopen("libeffect0.so", RTLD_NOW | RTLD_LOCAL);
    auto factory = state->library == nullptr ? nullptr : reinterpret_cast<Factory>(
        dlsym(state->library, "Java_com_kugou_common_player_kugouplayer_effect_EffectInstanceCreator_createEffectInstance0"));
    if (factory == nullptr) { close(state); fail(env, "Official AR factory unavailable"); return 0; }
    state->manager = reinterpret_cast<void*>(static_cast<std::uintptr_t>(factory(env, type, 25, nullptr)));
    if (env->ExceptionCheck() || state->manager == nullptr) {
        close(state);
        if (!env->ExceptionCheck()) fail(env, "Official AR manager unavailable");
        return 0;
    }
    // ViperAREffect defaults to renderer variant 3 and 1024-frame windows;
    // this variant is independent of the signed-16 / float process method.
    state->engine = slot<CreateEngine>(state->manager, 3)(state->manager, 3, sample_rate, 2, kFrames);
    if (state->engine == nullptr) { close(state); fail(env, "Official AR engine unavailable"); return 0; }
    slot<Gain>(state->engine, 0)(state->engine, 1.0f);
    slot<Listener>(state->engine, 1)(state->engine, 0, state->space ? 0 : -2.5f,
        0, state->space ? 180 : 1200);
    const int mask = slot<ChannelMask>(state->manager, 6)(state->manager, 2);
    int added = 0;
    const auto* scene = state->space ? kSpace : kConcert;
    const int count = state->space ? 7 : 9;
    for (int index = 0; index < count; ++index) {
        const auto& speaker = scene[index];
        if (!slot<SupportsSpeaker>(state->manager, 7)(state->manager, mask, speaker.type)) continue;
        const int id = slot<AddSpeaker>(state->engine, 2)(state->engine,
            speaker.type, speaker.frequency, speaker.x, speaker.y, speaker.z, speaker.gain);
        if (!slot<ValidSpeaker>(state->manager, 5)(state->manager, id)) {
            close(state); fail(env, "Official concert speaker creation failed"); return 0;
        }
        ++added;
        if (state->space) state->speaker_ids[index] = id;
    }
    if (added == 0) { close(state); fail(env, "Official concert has no output speakers"); return 0; }
    return static_cast<jlong>(reinterpret_cast<std::uintptr_t>(state));
#endif
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouArNativeBridge_nativeProcess(
        JNIEnv* env, jclass, jlong handle, jobject block, jfloat angle) {
    State* state = from(handle);
    auto* bytes = env->GetDirectBufferAddress(block);
    const jlong capacity = env->GetDirectBufferCapacity(block);
    if (state == nullptr || bytes == nullptr || capacity != kFrames * 2 * state->encoding) {
        fail(env, "Invalid AR PCM window"); return;
    }
    if (state->space && std::isfinite(angle) && angle != state->angle) {
        // entity.e0.c rotates the original coordinates by 360-angle degrees.
        // Apply updates only on this audio thread; sensor callbacks never
        // access or release a vendor handle concurrently with processing.
        const double radians = (360.0 - angle) * 3.141592653589793 / 180.0;
        const double cosine = std::cos(radians), sine = std::sin(radians);
        for (int index = 0; index < 7; ++index) {
            if (state->speaker_ids[index] < 0) continue;
            const auto& speaker = kSpace[index];
            slot<MoveSpeaker>(state->engine, 4)(state->engine, state->speaker_ids[index],
                static_cast<float>(speaker.x * cosine - speaker.y * sine),
                static_cast<float>(speaker.x * sine + speaker.y * cosine), speaker.z);
        }
        state->angle = angle;
    }
    // Engine slots 10/11 take separate pointers and always consume one window.
    // The original owner passes the same pointer for both, as below.
    slot<Process>(state->engine, state->encoding == 4 ? 11 : 10)(state->engine, bytes, bytes);
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouArNativeBridge_nativeDestroy(
        JNIEnv*, jclass, jlong handle) { close(from(handle)); }
