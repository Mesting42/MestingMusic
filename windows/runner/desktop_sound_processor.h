#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <vector>

namespace mesting {

struct SoundPreset {
  float low = 1;
  float mid = 1;
  float high = 1;
  float width = 1;
  float echo = 0;
  float delay = 0.03f;
  float rotation = 0;
  float noise = 0;
  float cut = 0;
};

// Windows renders these presets in its PCM graph. For A2, keep the Android
// recipe's +42/-42 EQ gain (units of 0.12 dB) as broad bass/treble shelves.
inline SoundPreset SoundPresetFor(int id) {
  switch (id) {
    case 1: return {1.08f, 1.02f, 1.13f, 1.32f, .09f, .027f};
    case 2: return {1.7865f, 1.f, .5598f};
    case 3: return {.62f, 1.24f, 1.06f, .72f};
    case 4: return {1.02f, 1.f, 1.f, 1.2f, .08f, .023f, .65f};
    case 6: return {1.12f, 1.f, 1.f, 1.58f, .15f, .019f};
    case 7: return {1.14f, 1.06f, .66f, .76f, 0, .03f, 0, .0011f, .52f};
    case 9: return {.91f, 1.16f, 1.08f, 1.12f, .11f, .046f};
    case 11: return {1.17f, .98f, 1.07f, 1.42f, .25f, .071f};
    case 12: return {1.06f, 1.f, 1.09f, 1.47f, .17f, .039f, .15f};
    default: return {};
  }
}

inline bool IsDesktopSoundPreset(int id) {
  return id == 0 || id == 1 || id == 2 || id == 3 || id == 4 || id == 6 ||
         id == 7 || id == 9 || id == 11 || id == 12;
}

class DesktopSoundProcessor {
 public:
  void Configure(uint32_t sample_rate, uint32_t channels) {
    sample_rate_ = sample_rate;
    channels_ = channels;
    low_mix_ = FilterMix(180);
    high_mix_ = FilterMix(2650);
    cut_mix_ = FilterMix(4800);
    delay_.assign(static_cast<size_t>(sample_rate_) / 10 * 2, 0);
    Reset();
  }

  void Reset() noexcept {
    low_.fill(0);
    low_mid_.fill(0);
    cut_.fill(0);
    phase_ = 0;
    delay_index_ = 0;
    std::fill(delay_.begin(), delay_.end(), 0.f);
    last_preset_ = 0;
    effect_mix_ = 0;
    peak_gain_ = 1;
  }

  template <typename Sample>
  size_t Process(Sample* samples, size_t count, int id) noexcept {
    if (channels_ == 0 || channels_ > low_.size() || sample_rate_ == 0 ||
        !IsDesktopSoundPreset(id)) {
      return 0;
    }
    if (last_preset_ != id) {
      Reset();
      last_preset_ = id;
    }
    if (id == 0) return 0;

    const auto preset = SoundPresetFor(id);
    const auto delay_frames = delay_.size() / 2;
    const float rate = static_cast<float>(sample_rate_);
    const auto delay_length = static_cast<size_t>(preset.delay * rate);
    const auto frames = count / channels_;
    size_t changed_frames = 0;
    std::array<float, 8> dry{}, wet{};
    for (size_t frame = 0; frame < frames; ++frame) {
      for (uint32_t channel = 0; channel < channels_; ++channel) {
        const float value = ToFloat(samples[frame * channels_ + channel]);
        dry[channel] = value;
        low_[channel] += low_mix_ * (value - low_[channel]);
        low_mid_[channel] += high_mix_ * (value - low_mid_[channel]);
        const float mid = low_mid_[channel] - low_[channel];
        const float high = value - low_mid_[channel];
        float shaped = low_[channel] * preset.low + mid * preset.mid +
                       high * preset.high;
        if (preset.cut > 0) {
          cut_[channel] += cut_mix_ * (shaped - cut_[channel]);
          shaped += preset.cut * (cut_[channel] - shaped);
          noise_state_ = noise_state_ * 1664525u + 1013904223u;
          shaped += preset.noise *
                    (static_cast<float>(noise_state_ >> 24) / 127.5f - 1);
        }
        wet[channel] = shaped;
      }
      if (channels_ >= 2) {
        const float mid = (wet[0] + wet[1]) * .5f;
        const float side = (wet[0] - wet[1]) * .5f * preset.width;
        wet[0] = mid + side;
        wet[1] = mid - side;
        if (preset.echo > 0 && delay_frames > delay_length) {
          const size_t read =
              (delay_index_ + delay_frames - delay_length) % delay_frames;
          const float left = wet[0] + preset.echo * delay_[read * 2 + 1];
          const float right = wet[1] + preset.echo * delay_[read * 2];
          delay_[delay_index_ * 2] = left;
          delay_[delay_index_ * 2 + 1] = right;
          delay_index_ = (delay_index_ + 1) % delay_frames;
          wet[0] = left;
          wet[1] = right;
        }
        if (preset.rotation > 0) {
          const float pan = preset.rotation * std::sin(phase_);
          phase_ += 2 * kPi * .35f / static_cast<float>(sample_rate_);
          if (phase_ >= 2 * kPi) phase_ -= 2 * kPi;
          wet[0] *= 1 - std::max(0.f, pan);
          wet[1] *= 1 + std::min(0.f, pan);
        }
      }
      // Fade a new effect in over about 8 ms to avoid a transient on selection.
      effect_mix_ = std::min(1.f, effect_mix_ + 125.f / rate);
      float peak = 1.f;
      for (uint32_t channel = 0; channel < channels_; ++channel) {
        wet[channel] = dry[channel] + effect_mix_ * (wet[channel] - dry[channel]);
        peak = std::max(peak, std::abs(wet[channel]));
      }
      // Preserve each preset's actual gain until a peak would clip. Apply the
      // same reduction to all channels and release it over roughly 50 ms.
      peak_gain_ = std::min(1.f / peak, peak_gain_ + 20.f / rate);
      float input_level = 0;
      float difference = 0;
      for (uint32_t channel = 0; channel < channels_; ++channel) {
        const auto output = FromFloat<Sample>(wet[channel] * peak_gain_);
        samples[frame * channels_ + channel] = output;
        input_level = std::max(input_level, std::abs(dry[channel]));
        difference = std::max(difference,
                              std::abs(ToFloat(output) - dry[channel]));
      }
      // Do not acknowledge an effect from silent buffers, vinyl self-noise
      // during silence, or floating-point differences below the signal floor.
      if (input_level > .001f && difference > .0001f) {
        ++changed_frames;
      }
    }
    return changed_frames;
  }

 private:
  static constexpr float kPi = 3.14159265f;
  float FilterMix(float hz) const noexcept {
    return 1 - std::exp(-2 * kPi * hz / static_cast<float>(sample_rate_));
  }
  static float ToFloat(float sample) noexcept { return sample; }
  static float ToFloat(int16_t sample) noexcept { return sample / 32768.f; }

  template <typename Sample>
  static Sample FromFloat(float value) noexcept {
    const float peak = std::clamp(value, -1.f, 1.f);
    if constexpr (sizeof(Sample) == sizeof(int16_t)) {
      return static_cast<int16_t>(std::clamp(peak * 32768.f, -32768.f, 32767.f));
    } else {
      return peak;
    }
  }

  uint32_t sample_rate_ = 0;
  uint32_t channels_ = 0;
  uint32_t noise_state_ = 381u;
  float low_mix_ = 0, high_mix_ = 0, cut_mix_ = 0, phase_ = 0, effect_mix_ = 0;
  float peak_gain_ = 1;
  int last_preset_ = 0;
  size_t delay_index_ = 0;
  std::array<float, 8> low_{}, low_mid_{}, cut_{};
  std::vector<float> delay_;
};

}  // namespace mesting
