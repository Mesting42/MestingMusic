package com.ryanheise.just_audio;

/** Pure orientation policy, isolated from Android sensors and native audio.
 * Mirrors 20.8.8 SpaceOrientationMgr: half-step smoothing within 30 degrees,
 * one-degree dead band, wrap-aware direction and a relative initial heading. */
final class KugouSpacePose {
    private float filtered = -1, baseline = -1, angle;

    static float normalize(float degrees) { return (degrees % 360 + 360) % 360; }

    float update(float azimuth, float pitch, float roll) {
        if (!Float.isFinite(azimuth) || !Float.isFinite(pitch) || !Float.isFinite(roll)) return angle;
        float yaw = normalize(azimuth);
        float x = normalize(pitch), y = normalize(roll);
        boolean screenDown = y >= 90 && y <= 270;
        boolean nearHorizon = x <= 30 || x >= 330;
        if (screenDown && !nearHorizon) yaw -= y;
        yaw = normalize(yaw);
        if (filtered < 0) filtered = yaw;
        else {
            float difference = Math.abs(yaw - filtered);
            if (difference < 180) {
                if (difference > 30) filtered = yaw;
                else if (difference > 1) filtered += .5f * (yaw - filtered);
            } else {
                float distance = 360 - difference;
                if (distance > 30) filtered = yaw;
                else if (distance > 1) filtered = normalize(filtered +
                        .5f * (filtered > yaw ? distance : -distance));
            }
        }
        if (baseline < 0) baseline = filtered;
        float next = normalize(filtered - baseline);
        if (Math.abs(next - angle) >= 1) angle = next;
        return angle;
    }
}
