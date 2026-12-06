// Copyright 2025 Kyant
// SPDX-License-Identifier: Apache-2.0
// Adapted from AndroidLiquidGlass Shaders.kt. See NOTICE.md beside this file.

#include <flutter/runtime_effect.glsl>

uniform vec2 backdropSize;
uniform vec2 glassOrigin;
uniform vec2 glassSize;
uniform float deviceScale;
uniform float cornerRadius;
uniform float lensHeight;
uniform float lensAmount;
uniform float blurRadius;
uniform vec4 tint;
uniform sampler2D backdrop;

out vec4 fragColor;

float roundedDistance(vec2 point, vec2 halfSize, float radius) {
    vec2 corner = abs(point) - (halfSize - vec2(radius));
    return length(max(corner, 0.0)) - radius + min(max(corner.x, corner.y), 0.0);
}

vec2 roundedNormal(vec2 point, vec2 halfSize, float radius) {
    vec2 corner = abs(point) - (halfSize - vec2(radius));
    vec2 positive = max(corner, 0.0);
    float magnitude = length(positive);
    float dominant = step(corner.y, corner.x);
    vec2 normal = magnitude > 0.001
        ? positive / magnitude
        : vec2(dominant, 1.0 - dominant);
    return sign(point) * normal;
}

vec4 sampleBackdrop(vec2 pixel) {
    vec2 uv = clamp(pixel / backdropSize, vec2(0.0), vec2(1.0));
#if defined(IMPELLER_TARGET_OPENGLES) && !defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)
    uv.y = 1.0 - uv.y;
#endif
    return texture(backdrop, uv);
}

vec4 frost(vec2 pixel) {
    // A separable 3-by-3 Gaussian kernel in one pass. Scaling the taps by
    // device pixels keeps the visible blur stable at Windows DPI changes.
    float stepSize = blurRadius * deviceScale;
    vec2 x = vec2(stepSize, 0.0);
    vec2 y = vec2(0.0, stepSize);
    return (4.0 * sampleBackdrop(pixel)
        + 2.0 * (sampleBackdrop(pixel + x) + sampleBackdrop(pixel - x)
               + sampleBackdrop(pixel + y) + sampleBackdrop(pixel - y))
        + sampleBackdrop(pixel + x + y) + sampleBackdrop(pixel + x - y)
        + sampleBackdrop(pixel - x + y) + sampleBackdrop(pixel - x - y)) / 16.0;
}

void main() {
    vec2 pixel = FlutterFragCoord().xy;
    vec2 halfSize = glassSize * 0.5;
    vec2 point = pixel - glassOrigin - halfSize;
    float halfShortSide = min(halfSize.x, halfSize.y);
    float radius = min(cornerRadius * deviceScale, halfShortSide);
    float distance = roundedDistance(point, halfSize, radius);
    vec2 normal = roundedNormal(point, halfSize, min(radius * 1.5, halfShortSide));

    // Kyant's circular lens profile bends rays toward the center at the rim.
    float edge = clamp(1.0 + distance / (lensHeight * deviceScale), 0.0, 1.0);
    float displacement = (1.0 - sqrt(1.0 - edge * edge)) * lensAmount * deviceScale;
    vec4 color = frost(pixel - displacement * normal);
    color = vec4(tint.rgb * tint.a, tint.a) + color * (1.0 - tint.a);

    // Kyant's directional highlight falls off with the angle of the normal.
    float incidence = abs(dot(normal, vec2(-0.52, -0.854)));
    float rim = smoothstep(-2.1 * deviceScale, 0.0, distance);
    float light = rim * (0.08 + 0.36 * pow(incidence, 3.0));
    float lightMaterial = smoothstep(0.58, 0.84, dot(tint.rgb, vec3(0.2126, 0.7152, 0.0722)));
    float outline = rim * lightMaterial * 0.21;
    color = vec4(vec3(0.17, 0.24, 0.38) * outline, outline) + color * (1.0 - outline);
    light *= 1.0 - 0.64 * lightMaterial;
    fragColor = vec4(vec3(light), light) + color * (1.0 - light);
}
