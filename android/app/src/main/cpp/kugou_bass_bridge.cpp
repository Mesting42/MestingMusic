#include <jni.h>
#include <dlfcn.h>

#include <cstddef>
#include <cstdint>
#include <new>

namespace {

// These indices come from the pinned 20.8.8 ARM64 and ARMv7 factories/players.
// libeffect0 factory type 1 dispatches to 0x2fe28 and returns an object whose
// vtable starts at 0x233078. libkugouplayer BassEffect::onInitInternal_ at
// 0x207884 and onProcess at 0x207bdc establish the argument shapes below.
// Evidence files live alongside this bridge in kugouplayer-bass-native.asm,
// effect0-bass-native.asm, kugouplayer-bass-arm32-native.asm and
// native-vtables.json. ARMv7 has the same indices at four-byte strides.
enum BassSlot : std::size_t {
    kDestroy = 0,
    kInitialize = 3,
    kDynamicBass = 4,
    kDefaultInteger = 5,
    kDefaultGain = 6,
    kDefaultMode = 7,
    kClearVoice = 8,
    kProcessSigned16 = 9,
    kProcessFloat32 = 10,
};

using Factory = jlong (*)(JNIEnv*, jclass, jint, jbyteArray);
using Destroy = void (*)(void*);
using Initialize = int (*)(void*, int, int);
using InitializeVinyl = int (*)(void*, int, int, int);
using SetInteger = void (*)(void*, int);
using SetFloat = void (*)(void*, float);
using Process = void (*)(void*, void*, int);
// IIR slot 3 takes channels, bits/sample, interleaved PCM and BYTE count. It
// differs from Bass slot 9/10, whose final argument is a frame count.
using IirProcess = void (*)(void*, int, int, void*, int);
using IirSetValues = void (*)(void*, const void*);

struct IirValues {
    std::int32_t enabled = 1;
    std::int32_t reserved = 0;
    std::int32_t bands[10] = {42, 42, 0, 0, 0, 0, -42, -42, -42, -42};
};
static_assert(sizeof(IirValues) == 48, "Official IIR values have fixed int32 layout");

struct BassState {
    void* library = nullptr;
    void* effect = nullptr;
    void* equalizer = nullptr;
    Factory factory = nullptr;
    int sample_rate = 0;
    int channels = 0;
    int bits_per_sample = 0;
    int equalizer_type = 31;
    int effect_type = 1;
    bool equalizer_enabled = false;
    int bytes_per_frame = 0;
    int maximum_frames_per_call = 0;
    std::size_t process_slot = kProcessSigned16;
};

template <typename Function>
Function bassFunction(void* effect, std::size_t slot) {
    auto** table = *reinterpret_cast<void***>(effect);
    return reinterpret_cast<Function>(table[slot]);
}

void throwJava(JNIEnv* env, const char* type, const char* message) {
    jclass exception = env->FindClass(type);
    if (exception != nullptr) {
        env->ThrowNew(exception, message);
        env->DeleteLocalRef(exception);
    }
}

void destroyState(BassState* state) {
    if (state == nullptr) return;
    if (state->effect != nullptr) {
        // Slot 0 dispatches the deleting destructor. Release the vendor object
        // while its DSO is still loaded, then release this bridge's dlopen ref.
        bassFunction<Destroy>(state->effect, kDestroy)(state->effect);
    }
    if (state->equalizer != nullptr) {
        bassFunction<Destroy>(state->equalizer, kDestroy)(state->equalizer);
    }
    if (state->library != nullptr) dlclose(state->library);
    delete state;
}

bool setModes(JNIEnv* env, jclass declaring_class, BassState* state,
              bool dynamic_bass, bool clear_voice) {
    if (dynamic_bass && state->equalizer == nullptr) {
        // IIR factory 0 (legacy) and 31 (IIR10) both require an int32 sample
        // rate as their factory input. The DEX chooses 31 at SDK >= a remote
        // threshold with default 29: bn3.b.e0 at 0x178de4.
        jbyte rate[4];
        for (unsigned i = 0; i < 4; ++i) {
            rate[i] = static_cast<jbyte>(static_cast<std::uint32_t>(state->sample_rate) >> (i * 8));
        }
        jbyteArray parameters = env->NewByteArray(4);
        if (parameters == nullptr) return false;
        env->SetByteArrayRegion(parameters, 0, 4, rate);
        const jlong handle = state->factory(env, declaring_class, state->equalizer_type, parameters);
        env->DeleteLocalRef(parameters);
        if (env->ExceptionCheck()) return false;
        state->equalizer = reinterpret_cast<void*>(static_cast<std::uintptr_t>(handle));
        if (state->equalizer == nullptr) {
            throwJava(env, "java/lang/IllegalStateException", "Official ten-band EQ factory failed");
            return false;
        }
        // Match IIREqualizer10::_initHandle at ARM64 0x2076f0: 0x3000
        // zero bytes are processed before applying the ten EQ values.
        alignas(16) std::uint8_t silence[0x3000] = {};
        bassFunction<IirProcess>(state->equalizer, 3)(state->equalizer,
                state->channels, state->bits_per_sample, silence, sizeof(silence));
    }
    if (dynamic_bass) {
        // ARM64 effect0 0x33638 and ARMv7 0x2a694 read int32 bands at +8
        // and call the vendor's own filters with band/100*12 dB for L and R.
        // No host EQ approximation or invented center frequency is used.
        const IirValues values;
        const std::size_t set_slot = state->equalizer_type == 31 ? 4 : 5;
        bassFunction<IirSetValues>(state->equalizer, set_slot)(state->equalizer, &values);
    }
    state->equalizer_enabled = dynamic_bass;
    // Official BassEffect Java keys 0 and 1 are routed by the native player to
    // vtable offsets 0x20 and 0x40 respectively, both with integer 0/1 values.
    bassFunction<SetInteger>(state->effect, kDynamicBass)(state->effect, dynamic_bass);
    bassFunction<SetInteger>(state->effect, kClearVoice)(state->effect, clear_voice);
    return true;
}

}  // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_com_ryanheise_just_1audio_KugouBassNativeBridge_nativeCreate(
        JNIEnv* env, jclass declaring_class, jint sample_rate, jint channels,
        jint pcm_encoding, jboolean dynamic_bass, jboolean clear_voice,
        jint equalizer_type, jint effect_type, jint vinyl_preset) {
#if !defined(__aarch64__) && !defined(__arm__)
    (void) declaring_class;
    (void) sample_rate;
    (void) channels;
    (void) pcm_encoding;
    (void) dynamic_bass;
    (void) clear_voice;
    (void) equalizer_type;
    (void) effect_type;
    (void) vinyl_preset;
    throwJava(env, "java/lang/UnsupportedOperationException", "Unverified official bass ABI");
    return 0;
#else
    if (sample_rate <= 0 || channels < 1 || channels > 2 ||
            (pcm_encoding != 2 && pcm_encoding != 4) ||
            (effect_type != 1 && effect_type != 21) ||
            (effect_type == 21 && (sample_rate < 44100 || channels != 2)) ||
            (equalizer_type != 0 && equalizer_type != 31)) {
        throwJava(env, "java/lang/IllegalArgumentException", "Unsupported PCM format");
        return 0;
    }
    auto* state = new (std::nothrow) BassState();
    if (state == nullptr) {
        throwJava(env, "java/lang/OutOfMemoryError", "Could not create bass processor");
        return 0;
    }
    state->library = dlopen("libeffect0.so", RTLD_NOW | RTLD_LOCAL);
    if (state->library == nullptr) {
        destroyState(state);
        throwJava(env, "java/lang/IllegalStateException", "Official effect library could not load");
        return 0;
    }
    state->factory = reinterpret_cast<Factory>(dlsym(state->library,
            "Java_com_kugou_common_player_kugouplayer_effect_EffectInstanceCreator_createEffectInstance0"));
    if (state->factory == nullptr) {
        destroyState(state);
        throwJava(env, "java/lang/IllegalStateException", "Official bass factory is unavailable");
        return 0;
    }
    state->effect = reinterpret_cast<void*>(
            static_cast<std::uintptr_t>(state->factory(env, declaring_class, effect_type, nullptr)));
    if (env->ExceptionCheck() || state->effect == nullptr) {
        destroyState(state);
        if (!env->ExceptionCheck()) {
            throwJava(env, "java/lang/IllegalStateException", "Official bass factory failed");
        }
        return 0;
    }
    state->sample_rate = sample_rate;
    state->channels = channels;
    state->bits_per_sample = pcm_encoding * 8;
    state->equalizer_type = equalizer_type;
    state->effect_type = effect_type;
    state->bytes_per_frame = channels * pcm_encoding;
    if (effect_type == 21) {
        // Official VinylEngine onInitInternal_ uses type 21, initialize slot 3
        // with a 1024-frame block. ARM64 effect0 GOT 0x235f30 and ARMv7 GOT
        // 0x1d8b1c expose identical slot order at the ABI's pointer stride.
        if (bassFunction<InitializeVinyl>(state->effect, 3)(
                state->effect, sample_rate, channels, 1024) == 0) {
            destroyState(state);
            throwJava(env, "java/lang/IllegalStateException", "Official vinyl initialization failed");
            return 0;
        }
        // LPSoundEffect uses preset 0. BlackDiamondSoundEffect selects the
        // speaker (1) or headset (2) disc year and style.
        bassFunction<SetFloat>(state->effect, 6)(state->effect, vinyl_preset == 2 ? 2000.0f : 2010.0f);
        bassFunction<SetFloat>(state->effect, 5)(state->effect, 2010.0f); // recording year
        bassFunction<SetFloat>(state->effect, 7)(state->effect, 78.0f);   // RPM
        const float style = vinyl_preset == 2 ? 0.0f : vinyl_preset == 1 ? -0.3f : -0.5f;
        bassFunction<SetFloat>(state->effect, 4)(state->effect, style);
        bassFunction<SetFloat>(state->effect, 8)(state->effect, 0.0f);   // warp
        bassFunction<SetFloat>(state->effect, 9)(state->effect, 0.0f);   // dirt
        bassFunction<SetFloat>(state->effect, 10)(state->effect, 0.0f);  // wear
        state->maximum_frames_per_call = 1024;
        state->process_slot = pcm_encoding == 2 ? 12 : 13;
        return static_cast<jlong>(reinterpret_cast<std::uintptr_t>(state));
    }
    if (bassFunction<Initialize>(state->effect, kInitialize)(
            state->effect, sample_rate, channels) == 0) {
        destroyState(state);
        throwJava(env, "java/lang/IllegalStateException", "Official bass initialization failed");
        return 0;
    }
    // Match the five initialization calls made by the owning official player.
    bassFunction<SetInteger>(state->effect, kDefaultInteger)(state->effect, 0);
    bassFunction<SetFloat>(state->effect, kDefaultGain)(state->effect, 0.0f);
    bassFunction<SetInteger>(state->effect, kDefaultMode)(state->effect, 1);
    setModes(env, declaring_class, state, false, false);
    if (!setModes(env, declaring_class, state, dynamic_bass == JNI_TRUE, clear_voice == JNI_TRUE)) {
        destroyState(state);
        return 0;
    }
    state->bytes_per_frame = channels * pcm_encoding;
    state->maximum_frames_per_call = sample_rate / 10;
    if (state->maximum_frames_per_call == 0) state->maximum_frames_per_call = 1;
    state->process_slot = pcm_encoding == 2 ? kProcessSigned16 : kProcessFloat32;
    return static_cast<jlong>(reinterpret_cast<std::uintptr_t>(state));
#endif
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouBassNativeBridge_nativeSetModes(
        JNIEnv* env, jclass declaring_class, jlong handle, jboolean dynamic_bass, jboolean clear_voice) {
    auto* state = reinterpret_cast<BassState*>(static_cast<std::uintptr_t>(handle));
    if (state == nullptr) {
        throwJava(env, "java/lang/IllegalStateException", "Official bass processor is closed");
        return;
    }
    if (state->effect_type != 1) {
        throwJava(env, "java/lang/IllegalStateException", "Bass modes require a bass processor");
        return;
    }
    setModes(env, declaring_class, state, dynamic_bass == JNI_TRUE, clear_voice == JNI_TRUE);
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouBassNativeBridge_nativeProcess(
        JNIEnv* env, jclass, jlong handle, jobject pcm, jint offset, jint byte_count) {
    auto* state = reinterpret_cast<BassState*>(static_cast<std::uintptr_t>(handle));
    auto* bytes = static_cast<std::uint8_t*>(env->GetDirectBufferAddress(pcm));
    const jlong capacity = env->GetDirectBufferCapacity(pcm);
    if (state == nullptr || bytes == nullptr || offset < 0 || byte_count < 0 ||
            static_cast<jlong>(offset) + byte_count > capacity ||
            byte_count % state->bytes_per_frame != 0) {
        throwJava(env, "java/lang/IllegalArgumentException", "Invalid PCM buffer");
        return;
    }
    const int frames = byte_count / state->bytes_per_frame;
    if (frames == 0) return;
    // bn3.b.k() puts IIREqualizer / IIREqualizer10 before BassEffect in the
    // player's effect list (DEX 0x177480..0x17748c). Zero EQ for A3 is bypassed
    // in the official controller; retain that bypass here.
    if (state->equalizer_enabled) {
        bassFunction<IirProcess>(state->equalizer, 3)(state->equalizer,
                state->channels, state->bits_per_sample, bytes + offset, byte_count);
    }
    // The official owner feeds at most approximately 100 ms per invocation.
    // Frame boundaries are retained when the final block is shorter.
    Process process = bassFunction<Process>(state->effect, state->process_slot);
    int remaining_frames = frames;
    std::uint8_t* cursor = bytes + offset;
    while (remaining_frames > 0) {
        const int block_frames = remaining_frames < state->maximum_frames_per_call
                ? remaining_frames : state->maximum_frames_per_call;
        process(state->effect, cursor, block_frames);
        cursor += block_frames * state->bytes_per_frame;
        remaining_frames -= block_frames;
    }
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouBassNativeBridge_nativeDestroy(
        JNIEnv*, jclass, jlong handle) {
    destroyState(reinterpret_cast<BassState*>(static_cast<std::uintptr_t>(handle)));
}
