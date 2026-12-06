// Host inputs used by the original visual modules. Music and account state
// belong to Flutter. No Mineradio player or account UI is loaded here.
var fx = Object.assign({}, fxDefaults);
var stageLyrics = { coverPalette: null };
var SONIC_PRESET_INDEX = 7;
var SONIC_WORKSHOP_PRESET_INDEX = 8;
var shelfManager = null;
var djMode = { active: false };
var headParallax = { active: false };
var gestureRotation = { x: 0, y: 0 };
// The embedded renderer reuses the upstream transition without its player UI.
var presetTransition = { active: false, start: 0, duration: 0, from: -1, to: -1 };
var beatCam = { punch: 0, thetaKick: 0, phiKick: 0, radiusKick: 0, rollKick: 0 };
var bass = 0, mid = 0, treble = 0, beatPulse = 0, audioEnergy = 0;

function clampRange(value, minimum, maximum) {
  return Math.max(minimum, Math.min(maximum, value));
}
function clamp01(value) { return clampRange(value, 0, 1); }
function normalizeCoverResolution(value) {
  return clampRange(Number(value) || 1, 0.75, 1.55);
}
function coverParticleGridForResolution(value) {
  var grid = clampRange(Math.round(118 * normalizeCoverResolution(value)), 88, 183);
  return grid % 2 ? grid : grid + 1;
}
function normalizePerformanceQuality(value) {
  return /^(eco|balanced|high|ultra)$/.test(value) ? value : 'balanced';
}
function normalizeHexColor(value) {
  return /^#[0-9a-fA-F]{6}$/.test(value) ? value : '#9db8cf';
}
function isDeepBackgroundMode() { return document.hidden; }

// Orbit pointer events come from the Flutter stage. Only the film camera's
// music input is adapted here. Its framing and easing stay upstream.
function updateBeatCamera(dt) {
  var energy = Math.max(0, beatPulse - 0.12);
  var ease = Math.min(1, dt * (energy > beatCam.punch ? 15 : 5));
  beatCam.punch += (energy - beatCam.punch) * ease;
  beatCam.radiusKick = beatCam.punch * .17;
  beatCam.thetaKick = beatCam.punch * .013;
  beatCam.phiKick = beatCam.punch * .021;
  beatCam.rollKick = beatCam.punch * .012;
}

// WebView lifetime and foreground suspension are owned by Flutter.
function installRenderPowerHooks() {}
function applyRendererPowerMode() {}
