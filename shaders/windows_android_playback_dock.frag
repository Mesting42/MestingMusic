#include <flutter/runtime_effect.glsl>

// The spherical refraction, tint and light equations are adapted from the
// vendored liquid_glass_widgets shaders (MIT). Windows supplies a cropped
// Skia capture and evaluates the single capsule here in logical pixels.
uniform vec3 uGeometry;  // Width, height, corner radius.
uniform vec2 uOrigin;    // Capsule origin in capture UVs.
uniform vec2 uAxisX;     // Capture UV step per horizontal logical pixel.
uniform vec2 uAxisY;     // Capture UV step per vertical logical pixel.
uniform vec4 uTint;
uniform vec4 uOptics;    // Blur sigma, saturation, thickness, refractive index.
uniform vec4 uLight;     // Direction XY, directional intensity, Fresnel.
uniform float uDispersion;
uniform sampler2D uBackdrop;
out vec4 fragColor;

const vec3 lumaWeights = vec3(0.2126, 0.7152, 0.0722);

vec4 sampleBackdrop(vec2 point) {
  vec2 uv = uOrigin + point.x * uAxisX + point.y * uAxisY;
  return texture(uBackdrop, clamp(uv, vec2(0.0), vec2(1.0)));
}

vec4 sampleBlurred(vec2 point) {
  // A separable nine-tap kernel retains the Android blur's logical sigma.
  float d = 1.41421356 * uOptics.x;
  vec2 x = vec2(d, 0.0);
  vec2 y = vec2(0.0, d);
  return sampleBackdrop(point) * 0.25
      + (sampleBackdrop(point + x) + sampleBackdrop(point - x)
          + sampleBackdrop(point + y) + sampleBackdrop(point - y)) * 0.125
      + (sampleBackdrop(point + x + y) + sampleBackdrop(point + x - y)
          + sampleBackdrop(point - x + y)
          + sampleBackdrop(point - x - y)) * 0.0625;
}

vec3 adaptiveTint(vec3 backdrop) {
  float luma = dot(backdrop, lumaWeights);
  float tintLuma = dot(uTint.rgb, lumaWeights);
  vec3 shifted = clamp(uTint.rgb + (luma - tintLuma), 0.0, 1.0);
  float chroma = max(max(uTint.r, uTint.g), uTint.b)
      - min(min(uTint.r, uTint.g), uTint.b);
  vec3 direct = mix(backdrop, uTint.rgb, uTint.a);
  vec3 luminancePreserving = mix(backdrop, shifted, uTint.a);
  vec3 color = mix(direct, luminancePreserving, clamp(chroma * 8.0, 0.0, 1.0));
  float strength = mix(1.2, 0.8, luma);
  color = clamp(mix(vec3(dot(color, lumaWeights)), color, uOptics.y * strength),
                0.0, 1.0);
  return mix(color, uTint.rgb, uTint.a * 0.12 * (strength - 1.0));
}

vec3 highlightColor(vec3 backdrop) {
  float luma = dot(backdrop, lumaWeights);
  float lum = luma * 2.5;
  float sat = max(max(backdrop.r, backdrop.g), backdrop.b) * 2.5;
  float weight = (lum / (1.0 + lum)) * (sat / (1.0 + sat));
  return mix(vec3(1.0), backdrop / max(luma, 0.001), weight);
}

void main() {
  vec2 point = FlutterFragCoord().xy;
  vec2 halfSize = uGeometry.xy * 0.5;
  float radius = min(uGeometry.z, min(halfSize.x, halfSize.y));
  vec2 centered = point - halfSize;
  vec2 corner = abs(centered) - (halfSize - vec2(radius));
  vec2 outside = max(corner, vec2(0.0));
  float outsideLength = length(outside);
  float sdf = outsideLength + min(max(corner.x, corner.y), 0.0) - radius;
  float coverage = 1.0 - smoothstep(-0.75, 0.75, sdf);
  if (coverage < 0.01) {
    fragColor = vec4(0.0);
    return;
  }

  // A round bevel is flat after one optical thickness. Use its true normal
  // for both the refraction and the directional light.
  vec2 direction = outsideLength > 0.0001
      ? sign(centered) * outside / outsideLength
      : vec2(0.0);
  float thickness = uOptics.z;
  float slope = clamp(1.0 + sdf / thickness, 0.0, 1.0);
  float normalizedHeight = sqrt(max(0.0, 1.0 - slope * slope));
  vec3 normal = vec3(direction * slope, normalizedHeight);
  vec2 displacement = vec2(0.0);
  if (slope > 0.0001) {
    vec3 ray = refract(vec3(0.0, 0.0, -1.0), normal, 1.0 / uOptics.w);
    displacement = ray.xy * thickness * (8.0 + normalizedHeight)
        / max(0.001, abs(ray.z));
    displacement *= min(1.0, min(halfSize.x, halfSize.y)
        / max(0.001, length(displacement)));
  }
  vec4 backdropSample = sampleBlurred(point + displacement);
  if (slope > 0.01 && backdropSample.a > 0.001) {
    // Keep the reference channel split proportional to optical displacement.
    vec2 split = displacement * (uDispersion * 0.5);
    vec4 red = sampleBlurred(point + displacement + split);
    vec4 blue = sampleBlurred(point + displacement - split);
    backdropSample.r = red.r * backdropSample.a / max(red.a, 0.001);
    backdropSample.b = blue.b * backdropSample.a / max(blue.a, 0.001);
  }
  vec3 backdrop = clamp(
      backdropSample.rgb / max(backdropSample.a, 0.001), 0.0, 1.0);
  vec3 color = adaptiveTint(backdrop);
  // Android's edge coefficient is calibrated at 3×. Translate its scale
  // to logical pixels just as we did for the bevel thickness.
  float thicknessScale = clamp((40.0 / 3.0) / thickness, 1.0, 4.0);
  float edge = 1.0 - smoothstep(
      0.0, mix(0.8, 0.5, 1.0 / thicknessScale), normalizedHeight);
  float alignment = dot(direction, uLight.xy);
  float directional = max(alignment, 0.0) + max(-alignment, 0.0) * 0.8;
  float specular = directional * sqrt(directional) * uLight.z * 3.0
      * edge * thicknessScale * 0.8;
  color = mix(color, highlightColor(backdrop), specular / (1.0 + specular));
  color = clamp(color + vec3((1.0 - normal.z) * edge * 0.12 * uLight.w),
                0.0, 1.0);

  // The cropped page can leave transparent gaps over a Windows wallpaper.
  // Preserve those gaps and blend the capsule tint over the real theme there.
  float tintAlpha = uTint.a * (1.0 - backdropSample.a);
  fragColor = vec4(color * backdropSample.a + uTint.rgb * tintAlpha,
                   backdropSample.a + tintAlpha) * coverage;
}
