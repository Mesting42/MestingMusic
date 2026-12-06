#include <jni.h>
#include <dlfcn.h>
#include <cstdint>
#include <new>

namespace {
#if defined(__arm__)
#define KUGOU_PCS __attribute__((pcs("aapcs")))
#else
#define KUGOU_PCS
#endif
using Factory = jlong (*)(JNIEnv*, jclass, jint, jbyteArray);
using Destroy = void (*)(void*);
using Configure = bool (*)(void*, int, int, int);
using SetInt = void (*)(void*, int);
using SetFloat = void (KUGOU_PCS *)(void*, float);
using Process = int (*)(void*, void*, int);
using Surround = void (*)(void*, void*, int);
constexpr int kFrames = 4096;

template<class Function> Function slot(void* object, int index) {
    return reinterpret_cast<Function>((*reinterpret_cast<void***>(object))[index]);
}
struct State {
    void* library = nullptr;
    void* virtualizer = nullptr;
    void* surround = nullptr;
    int encoding = 0;
};
void close(State* state) {
    if (state == nullptr) return;
    if (state->virtualizer != nullptr) slot<Destroy>(state->virtualizer, 0)(state->virtualizer);
    if (state->surround != nullptr) slot<Destroy>(state->surround, 0)(state->surround);
    if (state->library != nullptr) dlclose(state->library);
    delete state;
}
void fail(JNIEnv* env, const char* message) {
    jclass type = env->FindClass("java/lang/IllegalStateException");
    if (type != nullptr) { env->ThrowNew(type, message); env->DeleteLocalRef(type); }
}
State* from(jlong handle) { return reinterpret_cast<State*>(static_cast<std::uintptr_t>(handle)); }
}  // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_com_ryanheise_just_1audio_KugouVirtualizerNativeBridge_nativeCreate(
        JNIEnv* env, jclass type, jint rate, jint encoding) {
#if !defined(__aarch64__) && !defined(__arm__)
    (void) type; (void) rate; (void) encoding;
    fail(env, "Unverified official virtualizer ABI"); return 0;
#else
    if ((rate != 44100 && rate != 48000) || (encoding != 2 && encoding != 4)) {
        fail(env, "Unsupported HiFi PCM format"); return 0;
    }
    auto* state = new (std::nothrow) State();
    if (state == nullptr) { fail(env, "Could not allocate HiFi state"); return 0; }
    state->encoding = encoding;
    state->library = dlopen("libeffect0.so", RTLD_NOW | RTLD_LOCAL);
    auto create = state->library == nullptr ? nullptr : reinterpret_cast<Factory>(dlsym(
        state->library, "Java_com_kugou_common_player_kugouplayer_effect_EffectInstanceCreator_createEffectInstance0"));
    if (create == nullptr) { close(state); fail(env, "Official HiFi factory unavailable"); return 0; }
    state->virtualizer = reinterpret_cast<void*>(static_cast<std::uintptr_t>(create(env, type, 16, nullptr)));
    state->surround = reinterpret_cast<void*>(static_cast<std::uintptr_t>(create(env, type, 2, nullptr)));
    if (env->ExceptionCheck() || state->virtualizer == nullptr || state->surround == nullptr) {
        close(state);
        if (!env->ExceptionCheck()) fail(env, "Official HiFi creation failed");
        return 0;
    }
    // VirtualizerEffect initializes the type-16 engine with its default mode
    // 1 and follows it with the type-2 WYF defaults. Its neutral EQ and bass
    // settings leave the other player stages disabled.
    if (!slot<Configure>(state->virtualizer, 7)(state->virtualizer, rate, 2, 1) ||
            !slot<Configure>(state->virtualizer, 3)(state->virtualizer, rate, 2, 1)) {
        close(state); fail(env, "Official HiFi initialization failed"); return 0;
    }
    slot<SetInt>(state->surround, 7)(state->surround, 1);
    slot<SetFloat>(state->surround, 8)(state->surround, 2);
    slot<SetFloat>(state->surround, 9)(state->surround, 1);
    slot<SetFloat>(state->surround, 10)(state->surround, 8);
    return static_cast<jlong>(reinterpret_cast<std::uintptr_t>(state));
#endif
}

extern "C" JNIEXPORT jint JNICALL
Java_com_ryanheise_just_1audio_KugouVirtualizerNativeBridge_nativeProcess(
        JNIEnv* env, jclass, jlong handle, jobject block) {
    State* state = from(handle);
    void* samples = env->GetDirectBufferAddress(block);
    if (state == nullptr || samples == nullptr ||
            env->GetDirectBufferCapacity(block) != kFrames * 2 * state->encoding) {
        fail(env, "Invalid HiFi PCM window"); return 0;
    }
    const bool floating = state->encoding == 4;
    const int frames = slot<Process>(state->virtualizer, floating ? 6 : 5)(
        state->virtualizer, samples, kFrames);
    if (frames < 0 || frames > kFrames) { fail(env, "Invalid HiFi output length"); return 0; }
    if (frames > 0) slot<Surround>(state->surround, floating ? 12 : 11)(
        state->surround, samples, frames);
    return frames * 2 * state->encoding;
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouVirtualizerNativeBridge_nativeDestroy(
        JNIEnv*, jclass, jlong handle) { close(from(handle)); }
