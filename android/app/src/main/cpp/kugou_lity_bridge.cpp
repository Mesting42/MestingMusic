#include <jni.h>
#include <dlfcn.h>

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <new>

namespace {

// A1 in the pinned 20.8.8 client is a chain, not one generic spatializer:
// n.t ten-band EQ, neutral BV n.J={0,0,50}, then either headset WYF (type 2)
// or speaker V4A (type 17 with the bundled 3d_output2.vpf, Freestyle mode 8).
// bn3.b.k at DEX 0x177434 places EQ before WYF and V4A in the PCM chain.
// The two vendor objects below have DIFFERENT vtables despite similar names.
// See repair144/a1-contract for both ABI vtables, owner disassembly and the
// independent ARM64/ARMv7 official VPF serializer traces.
#if defined(__arm__)
#define LITY_PCS __attribute__((pcs("aapcs")))
#else
#define LITY_PCS
#endif

using EffectFactory = jlong (*)(JNIEnv*, jclass, jint, jbyteArray);
using ViperFactory = void* (*)(int, const void*, int);
using Destroy = void (*)(void*);
using SetInt = void (*)(void*, int);
using SetFloat = void (LITY_PCS *)(void*, float);
using Reset = void (*)(void*);
using ProcessFrames = void (*)(void*, void*, int);
using IirProcess = void (*)(void*, int, int, void*, int);
using IirSetValues = void (*)(void*, const void*);
using ViperCommand = int (*)(void*, unsigned, unsigned, void*, unsigned*, void*);

struct IirValues {
    std::int32_t enabled = 1;
    std::int32_t reserved = 0;
    std::int32_t bands[10] = {25, 33, 25, 0, 0, 17, 25, 33, 42, 50};
};
static_assert(sizeof(IirValues) == 48, "Official IIR values use fixed int32 fields");

// Exact serialized native V4A parameter packets, not a host gain/EQ model.
// Official 814B profile SHA256:
// ef9cdd54bea9bee041c3272cde4c942e7cb502e790b68d7b9a83d0ffee2ae52f
// Its 796B Freestyle payload is bundled unchanged in Android assets. Both
// shipped ARM serializers produce these identical 22 packets for mode=8 and
// no IRS path. In particular the default profile disables the optional V4A
// modules; existing but disabled spatial settings must not be enabled here.
struct ViperPacket {
    std::int32_t id;
    std::int32_t value_bytes;
    std::int32_t value;
};
static_assert(sizeof(ViperPacket) == 12, "V4A packets have no pointer-size fields");
constexpr ViperPacket kSpeakerProfile[] = {
    {0x10002, 4, 0}, {0x10035, 4, 0}, {0x10008, 4, 0},
    {0x1000a, 4, 0}, {0x1000c, 4, 0}, {0x1000f, 4, 0},
    {0x1003b, 4, 0}, {0x10011, 4, 0}, {0x10015, 4, 0},
    {0x10017, 4, 0}, {0x1003d, 4, 0}, {0x1001d, 4, 0},
    {0x10043, 4, 0}, {0x10026, 4, 0}, {0x1002a, 4, 0},
    {0x1002d, 4, 0}, {0x1002f, 4, 0}, {0x10030, 4, 0},
    {0x10032, 4, 174}, {0x10047, 4, 174},
    {0x10049, 4, 0}, {0x1005a, 4, 0},
};

struct State {
    void* effect_library = nullptr;
    void* viper_library = nullptr;
    void* equalizer = nullptr;
    void* route_effect = nullptr;
    int sample_rate = 0;
    int bytes_per_frame = 0;
    int bits_per_sample = 0;
    int max_frames = 0;
    bool speaker = false;
    std::size_t process_slot = 0;
};

template<class Function> Function slot(void* object, std::size_t index) {
    return reinterpret_cast<Function>((*reinterpret_cast<void***>(object))[index]);
}

void fail(JNIEnv* env, const char* kind, const char* message) {
    jclass type = env->FindClass(kind);
    if (type != nullptr) {
        env->ThrowNew(type, message);
        env->DeleteLocalRef(type);
    }
}

void close(State* state) {
    if (state == nullptr) return;
    // Destroy objects before releasing the dlopen references which own code
    // in their vtables. Each constructor failure uses this same cleanup path.
    if (state->route_effect != nullptr) slot<Destroy>(state->route_effect, 0)(state->route_effect);
    if (state->equalizer != nullptr) slot<Destroy>(state->equalizer, 0)(state->equalizer);
    if (state->viper_library != nullptr) dlclose(state->viper_library);
    if (state->effect_library != nullptr) dlclose(state->effect_library);
    delete state;
}

bool setViper(State* state, const ViperPacket& value) {
    ViperPacket packet = value;
    // V4A slot 3 accepts command-category=2 and one {id,bytes,value} buffer.
    // Its wrapper returns zero unconditionally; this is not an acceptance
    // probe of the underlying DSP and must not be presented as a device test.
    return slot<ViperCommand>(state->route_effect, 3)(state->route_effect,
            2, sizeof(packet), &packet, nullptr, nullptr) == 0;
}

[[maybe_unused]] bool makeEqualizer(JNIEnv* env, jclass type, EffectFactory factory, State* state, int eq_type) {
    jbyte rate[4];
    for (unsigned i = 0; i < 4; ++i) {
        rate[i] = static_cast<jbyte>(static_cast<std::uint32_t>(state->sample_rate) >> (8 * i));
    }
    jbyteArray parameters = env->NewByteArray(4);
    if (parameters == nullptr) return false;
    env->SetByteArrayRegion(parameters, 0, 4, rate);
    if (!env->ExceptionCheck()) {
        state->equalizer = reinterpret_cast<void*>(static_cast<std::uintptr_t>(
                factory(env, type, eq_type, parameters)));
    }
    env->DeleteLocalRef(parameters);
    if (env->ExceptionCheck() || state->equalizer == nullptr) return false;
    // Official IIREqualizer10::_initHandle primes 0x3000 zero bytes before
    // installing the selected bands. The legacy EQ uses the same PCM slot.
    alignas(16) std::uint8_t silence[0x3000] = {};
    slot<IirProcess>(state->equalizer, 3)(state->equalizer, 2,
            state->bits_per_sample, silence, sizeof(silence));
    const IirValues values;
    slot<IirSetValues>(state->equalizer, eq_type == 31 ? 4 : 5)(state->equalizer, &values);
    return true;
}

[[maybe_unused]] bool makeHeadset(JNIEnv* env, jclass type, EffectFactory factory, State* state) {
    state->route_effect = reinterpret_cast<void*>(static_cast<std::uintptr_t>(factory(env, type, 2, nullptr)));
    if (env->ExceptionCheck() || state->route_effect == nullptr) return false;
    void* effect = state->route_effect;
    // SurroundEffect::initHandleInternal_ supplies these defaults, then the
    // controller's V0(true)/W0 selects 1,2,8. ARMv7 float arguments use the
    // base AAPCS (r1), unlike ARM64's s0. LITY_PCS preserves that distinction.
    slot<SetInt>(effect, 3)(effect, state->sample_rate);
    slot<SetInt>(effect, 4)(effect, 2);
    slot<SetInt>(effect, 5)(effect, 0);
    slot<SetInt>(effect, 7)(effect, 1);
    slot<SetFloat>(effect, 8)(effect, 2.0f);
    slot<SetFloat>(effect, 9)(effect, 1.0f);
    slot<SetFloat>(effect, 10)(effect, 8.0f);
    slot<Reset>(effect, 13)(effect);
    slot<SetInt>(effect, 5)(effect, 1);
    slot<SetFloat>(effect, 6)(effect, 1.0f);
    slot<SetInt>(effect, 7)(effect, 1);
    slot<SetFloat>(effect, 8)(effect, 2.0f);
    slot<SetFloat>(effect, 10)(effect, 8.0f);
    // The owner limits work to about 100ms, rounded down to 128 frames.
    // Final shorter whole-frame blocks are also passed by the official owner.
    state->max_frames = std::max(1, (state->sample_rate / 10 / 128) * 128);
    state->process_slot = state->bits_per_sample == 16 ? 11 : 12;
    return true;
}

bool makeViper(State* state) {
    state->viper_library = dlopen("libviper4android.so", RTLD_NOW | RTLD_LOCAL);
    auto factory = state->viper_library == nullptr ? nullptr : reinterpret_cast<ViperFactory>(
        dlsym(state->viper_library,
              "_ZN11KugouPlayer33InstanceCreatorImpl_viper4android8instanceEiPKvi"));
    if (factory == nullptr) return false;
    // The independent C++ export avoids JNI_OnLoad's registration against
    // the original app class and does not load its incompatible full player.
    state->route_effect = factory(17, nullptr, 0);
    if (state->route_effect == nullptr) return false;
    if (!setViper(state, {0x9002, 4, state->sample_rate}) ||
            !setViper(state, {0x9001, 4, 1}) ||
            !setViper(state, {0x9003, 4, 1}) ||
            !setViper(state, {0x10001, 4, 1})) return false;
    state->max_frames = 4096;
    state->process_slot = state->bits_per_sample == 16 ? 4 : 5;
    return true;
}

[[maybe_unused]] bool makeSpeaker(State* state) {
    if (!makeViper(state)) return false;
    for (const auto& packet : kSpeakerProfile) {
        if (!setViper(state, packet)) return false;
    }
    return true;
}

[[maybe_unused]] bool blackDiamond(State* state, const char* path, jsize length) {
    // resetDefault, then mode-16 IRS-only commit. Both shipped serializers
    // emit the same two path packets followed by the same switch settings.
    constexpr ViperPacket reset[] = {
        {65538,4,0}, {65589,4,0}, {65544,4,0}, {65546,4,0}, {65548,4,0},
        {65551,4,0}, {65595,4,0}, {65553,4,0}, {65557,4,0}, {65559,4,0},
        {65597,4,0}, {65565,4,0}, {65603,4,0}, {65574,4,0}, {65578,4,0},
        {65581,4,0}, {65583,4,0}, {65584,4,0}, {65586,4,100}, {65607,4,100},
        {65587,4,0}, {65588,4,100}, {65608,4,100}, {65609,4,0}, {65626,4,0},
    };
    for (const auto& packet : reset) {
        if (!setViper(state, packet)) return false;
    }
    struct PathPacket { std::int32_t id, bytes, length; char path[252]; };
    static_assert(sizeof(PathPacket) == 264, "Official V4A short path command");
    if (length <= 0 || length >= static_cast<jsize>(sizeof(PathPacket::path))) return false;
    PathPacket packet{65539, 256, length, {}};
    std::memcpy(packet.path, path, length);
    const auto command = slot<ViperCommand>(state->route_effect, 3);
    if (command(state->route_effect, 2, sizeof(packet), &packet, nullptr, nullptr) != 0) return false;
    packet.id = 65590;
    if (command(state->route_effect, 2, sizeof(packet), &packet, nullptr, nullptr) != 0) return false;
    if (!setViper(state, {65538,4,1}) || !setViper(state, {65589,4,1})) return false;
    constexpr int disabled[] = {65544, 65546, 65548, 65551, 65595, 65553, 65557,
        65559, 65597, 65565, 65603, 65574, 65578, 65581, 65583, 65584, 65609, 65626};
    for (const int id : disabled) {
        if (!setViper(state, {id,4,0})) return false;
    }
    return true;
}

State* from(jlong handle) {
    return reinterpret_cast<State*>(static_cast<std::uintptr_t>(handle));
}

}  // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_com_ryanheise_just_1audio_KugouLityNativeBridge_nativeCreate(
        JNIEnv* env, jclass type, jint sample_rate, jint channels, jint encoding,
        jboolean speaker, jint eq_type, jboolean equalizer_only) {
#if !defined(__aarch64__) && !defined(__arm__)
    (void) type; (void) sample_rate; (void) channels; (void) encoding;
    (void) speaker; (void) eq_type; (void) equalizer_only;
    fail(env, "java/lang/UnsupportedOperationException", "Unverified official A1 ABI");
    return 0;
#else
    const bool output_speaker = speaker == JNI_TRUE;
    // The speaker owner explicitly resamples to 44.1/48kHz stereo. This
    // bridge only accepts its unchanged native formats; it does not invent a
    // resampler. The caller must retain dry PCM when the format is unsupported.
    if (sample_rate <= 0 || channels != 2 || (encoding != 2 && encoding != 4) ||
            (eq_type != 0 && eq_type != 31) ||
            (output_speaker && sample_rate != 44100 && sample_rate != 48000)) {
        fail(env, "java/lang/UnsupportedOperationException", "unsupported_lity_pcm");
        return 0;
    }
    auto* state = new (std::nothrow) State();
    if (state == nullptr) {
        fail(env, "java/lang/OutOfMemoryError", "Could not allocate A1 state");
        return 0;
    }
    state->sample_rate = sample_rate;
    state->bytes_per_frame = 2 * encoding;
    state->bits_per_sample = 8 * encoding;
    state->speaker = output_speaker;
    state->effect_library = dlopen("libeffect0.so", RTLD_NOW | RTLD_LOCAL);
    auto factory = state->effect_library == nullptr ? nullptr : reinterpret_cast<EffectFactory>(
        dlsym(state->effect_library,
              "Java_com_kugou_common_player_kugouplayer_effect_EffectInstanceCreator_createEffectInstance0"));
    if (factory == nullptr || !makeEqualizer(env, type, factory, state, eq_type) ||
            (equalizer_only != JNI_TRUE &&
                !(output_speaker ? makeSpeaker(state) : makeHeadset(env, type, factory, state)))) {
        close(state);
        if (!env->ExceptionCheck()) fail(env, "java/lang/IllegalStateException", "Official A1 processor unavailable");
        return 0;
    }
    if (equalizer_only == JNI_TRUE) state->max_frames = std::max(1, sample_rate / 10);
    // BV n.J={0,0,50}: disabled optional Bass/boost branches and centered
    // balance. Preserve the official neutral bypass; no extra host gain or
    // replacement filters are applied between EQ and the selected route.
    return static_cast<jlong>(reinterpret_cast<std::uintptr_t>(state));
#endif
}

extern "C" JNIEXPORT jlong JNICALL
Java_com_ryanheise_just_1audio_KugouLityNativeBridge_nativeCreateBlackDiamond(
        JNIEnv* env, jclass, jint rate, jint encoding, jstring path) {
#if !defined(__aarch64__) && !defined(__arm__)
    (void) rate; (void) encoding; (void) path;
    fail(env, "java/lang/UnsupportedOperationException", "Unverified official A14 ABI"); return 0;
#else
    if ((rate != 44100 && rate != 48000) || (encoding != 2 && encoding != 4) || path == nullptr) {
        fail(env, "java/lang/IllegalArgumentException", "Unsupported A14 PCM configuration"); return 0;
    }
    auto* state = new (std::nothrow) State();
    if (state == nullptr) {
        fail(env, "java/lang/IllegalStateException", "Could not allocate A14 state"); return 0;
    }
    state->sample_rate = rate;
    state->bytes_per_frame = 2 * encoding;
    state->bits_per_sample = 8 * encoding;
    const char* chars = env->GetStringUTFChars(path, nullptr);
    if (chars == nullptr) { close(state); return 0; }
    const bool ready = makeViper(state) && blackDiamond(state, chars, env->GetStringUTFLength(path));
    env->ReleaseStringUTFChars(path, chars);
    if (!ready) {
        close(state);
        fail(env, "java/lang/IllegalStateException", "Official A14 impulse response unavailable"); return 0;
    }
    return static_cast<jlong>(reinterpret_cast<std::uintptr_t>(state));
#endif
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouLityNativeBridge_nativeProcess(
        JNIEnv* env, jclass, jlong handle, jobject pcm, jint offset, jint count) {
    State* state = from(handle);
    auto* bytes = static_cast<std::uint8_t*>(env->GetDirectBufferAddress(pcm));
    const jlong capacity = env->GetDirectBufferCapacity(pcm);
    if (state == nullptr || bytes == nullptr || offset < 0 || count < 0 ||
            static_cast<jlong>(offset) + count > capacity ||
            offset % state->bytes_per_frame != 0 || count % state->bytes_per_frame != 0) {
        fail(env, "java/lang/IllegalArgumentException", "Invalid A1 PCM buffer");
        return;
    }
    auto* cursor = bytes + offset;
    int remaining = count / state->bytes_per_frame;
    const auto process = state->route_effect == nullptr ? nullptr :
            slot<ProcessFrames>(state->route_effect, state->process_slot);
    const auto equalize = state->equalizer == nullptr ? nullptr : slot<IirProcess>(state->equalizer, 3);
    while (remaining > 0) {
        const int frames = std::min(remaining, state->max_frames);
        const int block_bytes = frames * state->bytes_per_frame;
        if (equalize != nullptr) equalize(state->equalizer, 2, state->bits_per_sample, cursor, block_bytes);
        if (process != nullptr) process(state->route_effect, cursor, frames);
        cursor += block_bytes;
        remaining -= frames;
    }
}

extern "C" JNIEXPORT void JNICALL
Java_com_ryanheise_just_1audio_KugouLityNativeBridge_nativeDestroy(
        JNIEnv*, jclass, jlong handle) { close(from(handle)); }
