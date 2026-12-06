#include <jni.h>
#include <dlfcn.h>
#include <cstdint>
#include <new>
#include <array>

namespace {
// Pinned effect0 type 18. Both ABI slot maps are retained in
// repair144/effects-contract/panorama-vtables.json. The native owning player
// uses a 2048-frame stereo window, with separate signed16 conversions around
// the same floating stereo processor. Slots 10/11 are converters, not DSP.
#if defined(__arm__)
#define PANORAMA_PCS __attribute__((pcs("aapcs")))
#else
#define PANORAMA_PCS
#endif
using Factory = jlong (*)(JNIEnv*, jclass, jint, jbyteArray);
using Destroy = void (*)(void*);
using SetFloat = void (PANORAMA_PCS *)(void*, float);
using Channel = int (PANORAMA_PCS *)(void*, int, int, int, float);
using Process = void (*)(void*, const void*, void*);
struct State {
    void* library = nullptr;
    void* effect = nullptr;
    int encoding = 0;
    std::array<float, 4096> floating{};
};
template<class F> F slot(void* object, int index) {
    return reinterpret_cast<F>((*reinterpret_cast<void***>(object))[index]);
}
void fail(JNIEnv* env, const char* message) {
    jclass type = env->FindClass("java/lang/IllegalStateException");
    if (type != nullptr) { env->ThrowNew(type, message); env->DeleteLocalRef(type); }
}
void close(State* state) {
    if (state == nullptr) return;
    if (state->effect != nullptr) slot<Destroy>(state->effect, 0)(state->effect);
    if (state->library != nullptr) dlclose(state->library);
    delete state;
}
State* from(jlong handle) { return reinterpret_cast<State*>(static_cast<std::uintptr_t>(handle)); }
}  // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_com_ryanheise_just_1audio_KugouPanoramaNativeBridge_nativeCreate(
        JNIEnv* env, jclass type, jint rate, jint encoding, jint route, jboolean extra) {
#if !defined(__aarch64__) && !defined(__arm__)
    (void) type; (void) rate; (void) encoding; (void) route; (void) extra;
    fail(env, "Unverified official panorama ABI"); return 0;
#else
    if (rate <= 0 || (encoding != 2 && encoding != 4) || (route != 1 && route != 2)) {
        fail(env, "Unsupported panorama format or route"); return 0;
    }
    auto* state = new (std::nothrow) State();
    if (state == nullptr) { fail(env, "Could not allocate panorama"); return 0; }
    state->encoding = encoding;
    state->library = dlopen("libeffect0.so", RTLD_NOW | RTLD_LOCAL);
    auto factory = state->library == nullptr ? nullptr : reinterpret_cast<Factory>(dlsym(
        state->library, "Java_com_kugou_common_player_kugouplayer_effect_EffectInstanceCreator_createEffectInstance0"));
    if (factory == nullptr) { close(state); fail(env, "Official panorama factory unavailable"); return 0; }
    jbyte parameters[8];
    const std::uint32_t values[2] = {static_cast<std::uint32_t>(rate), 2048};
    for (int i = 0; i < 8; ++i) parameters[i] = static_cast<jbyte>(values[i / 4] >> (8 * (i % 4)));
    jbyteArray blob = env->NewByteArray(8);
    if (blob == nullptr) { close(state); return 0; }
    env->SetByteArrayRegion(blob, 0, 8, parameters);
    if (!env->ExceptionCheck()) state->effect = reinterpret_cast<void*>(static_cast<std::uintptr_t>(factory(env, type, 18, blob)));
    env->DeleteLocalRef(blob);
    if (env->ExceptionCheck() || state->effect == nullptr) {
        close(state);
        if (!env->ExceptionCheck()) fail(env, "Official panorama creation failed");
        return 0;
    }
    // PanoramaSoundEffect.openPanorama, n.E(DefaultPrefs.l2): all six channels
    // enabled at level 50. Extra changes the headphone/front-right gain and
    // the upstream WYF prefix; speaker rear-left is explicitly muted.
    slot<SetFloat>(state->effect, 6)(state->effect, 6.0f);
    slot<SetFloat>(state->effect, 7)(state->effect, 1.2f);
    slot<SetFloat>(state->effect, 8)(state->effect, 2.0f);
    slot<SetFloat>(state->effect, 4)(state->effect, 160.0f);
    const int azimuth[6] = {45, -45, 0, 0, 140, -140};
    for (int channel = 0; channel < 6; ++channel) {
        const float gain = channel == 4 && route == 1 ? 0.0f :
                channel == 1 && route == 2 && extra == JNI_TRUE ? 2.0f : 1.0f;
        slot<Channel>(state->effect, 9)(state->effect, channel, -20, azimuth[channel], gain);
    }
    return static_cast<jlong>(reinterpret_cast<std::uintptr_t>(state));
#endif
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouPanoramaNativeBridge_nativeProcess(
        JNIEnv* env, jclass, jlong handle, jobject block) {
    State* state = from(handle);
    void* pcm = env->GetDirectBufferAddress(block);
    if (state == nullptr || pcm == nullptr || env->GetDirectBufferCapacity(block) != 4096 * state->encoding) {
        fail(env, "Panorama requires exactly one 2048-frame stereo window"); return;
    }
    if (state->encoding == 2) {
        slot<Process>(state->effect, 10)(state->effect, pcm, state->floating.data());
        slot<Process>(state->effect, 12)(state->effect, state->floating.data(), state->floating.data());
        slot<Process>(state->effect, 11)(state->effect, state->floating.data(), pcm);
    } else {
        slot<Process>(state->effect, 12)(state->effect, pcm, pcm);
    }
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouPanoramaNativeBridge_nativeDestroy(
        JNIEnv*, jclass, jlong handle) { close(from(handle)); }
