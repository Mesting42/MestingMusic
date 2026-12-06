// Bridge the mobile player's FFT, user preferences and drag offsets to the
// original preset dispatcher, shader uniforms, cameras and workshop.
(function () {
  'use strict';
  var active = false;
  var dirtyUntil = 0;
  var pendingFrame = 0;
  var lastFrame = 0;
  var selected = -1;
  var audio = {};
  var artwork = '';
  var artworkVersion = 0;
  var artworkReady = true;
  var sceneRevision = null;
  var reportedRevision = null;
  var background = document.getElementById('stage-bg');
  var coverBackground = document.getElementById('stage-cover');

  function applyArtwork(url) {
    if (artwork === url) return;
    artwork = url;
    var version = ++artworkVersion;
    artworkReady = !url;
    if (!url) {
      uniforms.uHasCover.value = 0;
      uniforms.uHasDepth.value = 0;
      return;
    }
    var image = new Image();
    image.onload = function () {
      if (artworkVersion !== version) return;
      var canvas = document.createElement('canvas');
      canvas.width = canvas.height = 224;
      var context = canvas.getContext('2d');
      context.drawImage(image, 0, 0, 224, 224);
      var old = coverTex.image;
      coverTex.image = canvas;
      coverTex.needsUpdate = true;
      prevCoverTex.image = old || canvas;
      prevCoverTex.needsUpdate = true;
      uniforms.uColorMixT.value = 1;
      uniforms.uHasCover.value = 1;
      if (fx.edge || fx.mestingRelief) {
        coverEdgeTex.image = buildEdgeAndDepth(canvas);
        coverEdgeTex.needsUpdate = true;
        uniforms.uHasDepth.value = fx.mestingRelief ? 1 : 0;
      }
      refreshBackCoverColorsFromCanvas(canvas);
      refreshFloatColorsFromCover(canvas);
      artworkReady = true;
      drawFor(380);
    };
    image.onerror = function () {
      if (artworkVersion !== version) return;
      uniforms.uHasCover.value = 0;
      uniforms.uHasDepth.value = 0;
      artworkReady = true;
      drawFor(380);
    };
    image.src = url;
  }

  function applyOptions(options) {
    var oldPreset = selected;
    var oldQuality = fx.performanceQuality;
    Object.assign(fx, fxDefaults, options);
    selected = fx.preset;
    if (selected !== oldPreset) {
      if (oldPreset === SKULL_PRESET_INDEX) clearSkullPresetResidue();
      applyPresetOrbitBaseline(selected, { syncCurrent: true });
      MineradioSonicTopography.onPresetChange(oldPreset, selected, { scene: scene, fx: fx });
      if (oldPreset === SONIC_WORKSHOP_PRESET_INDEX) {
        // The embedded renderer owns a separate GPU context. Release it as
        // soon as the native preset selector has switched to another scene.
        MineradioSonicWorkshop.clear();
      }
      MineradioSonicWorkshop.onPresetChange(oldPreset, selected, { scene: scene, fx: fx });
      if (selected === SKULL_PRESET_INDEX) {
        loadSkullParticleAsset().then(function () { drawFor(1300); });
      }
    }
    if (oldQuality !== fx.performanceQuality) resize();
    applyCoverParticleResolution(fx.coverResolution, { reload: false });
    syncFxUniforms();
    if (fx.mestingFloating && !floatGroup) createFloatLayer();
    if (!fx.mestingFloating && floatGroup) destroyFloatLayer();
    if (fx.mestingBack && !backCoverGroup) createBackCoverLayer();
    if (!fx.mestingBack && backCoverGroup) destroyBackCoverLayer();
    uniforms.uFloatAlpha.value = fx.mestingFloating ? 0.62 : 0;
    background.style.background = selected === 3
      ? 'radial-gradient(ellipse at center,' + (options.mestingBackground || '#30222b') + ',#100e15 63%,#08080b)'
      : 'radial-gradient(ellipse at center,' + (options.mestingBackground || '#121820') + ',#05070a 76%)';
    background.style.opacity = options.mestingBackgroundOpacity;
  }

  function resize() {
    camera.aspect = innerWidth / Math.max(1, innerHeight);
    camera.updateProjectionMatrix();
    renderer.setPixelRatio(getRenderPixelRatio());
    renderer.setSize(innerWidth, innerHeight);
    uniforms.uPixel.value = renderer.getPixelRatio();
    drawFor(500);
  }

  function drawFor(milliseconds) {
    dirtyUntil = Math.max(dirtyUntil, performance.now() + milliseconds);
    requestDraw();
  }
  function requestDraw() {
    if (!pendingFrame && !document.hidden) pendingFrame = requestAnimationFrame(frame);
  }

  function frame(now) {
    pendingFrame = 0;
    if (document.hidden) { lastFrame = 0; return; }
    if (active || now < dirtyUntil) requestDraw();
    if (lastFrame && now - lastFrame < (fx.performanceQuality === 'eco' ? 31 : 15)) return;
    var dt = lastFrame ? clampRange((now - lastFrame) / 1000, 0.008, 0.05) : 0.016;
    lastFrame = now;
    bass = audio.bass || 0;
    mid = audio.mid || 0;
    treble = audio.treble || 0;
    beatPulse = audio.beat || 0;
    audioEnergy = audio.energy || 0;
    var u = uniforms;
    u.uTime.value += dt;
    u.uBass.value = bass;
    u.uMid.value = mid;
    u.uTreble.value = treble;
    u.uBeat.value = beatPulse;
    u.uEnergy.value = audioEnergy;
    u.uAlpha.value = 1;
    u.uVinylSpin.value = (u.uVinylSpin.value + dt * (0.40 + bass * .09) * fx.speed) % (Math.PI * 2);
    var skull = selected === SKULL_PRESET_INDEX;
    var ground = selected === SONIC_PRESET_INDEX;
    var workshop = selected === SONIC_WORKSHOP_PRESET_INDEX;
    u.uParticleDim.value = ground ? .82 : 1;
    particles.visible = !skull && !workshop && selected !== 3 &&
      (!(ground || selected === 5) || fx.backgroundStarRiver !== false);
    bloomParticles.visible = particles.visible && fx.bloom && fx.bloomStrength > .01;
    particles.rotation.y += (gestureRotation.y - particles.rotation.y) * .055;
    particles.rotation.x += (gestureRotation.x - particles.rotation.x) * .055;
    bloomParticles.rotation.copy(particles.rotation);
    if (backCoverGroup) backCoverGroup.rotation.copy(particles.rotation);
    if (floatGroup) floatGroup.rotation.copy(particles.rotation);
    backgroundStarRiverUniforms.uTime.value = u.uTime.value;
    backgroundStarRiverUniforms.uBass.value = bass;
    backgroundStarRiverUniforms.uTreble.value = treble;
    backgroundStarRiverUniforms.uEnergy.value = audioEnergy;
    updateBackgroundStarRiverState(dt, false);
    if (selected === 3) backgroundStarRiverParticles.visible = false;
    updateRipples(dt);
    updateFloatLayer(dt);
    updateCinema(dt);
    updateCamera();
    applySkullCameraPose(dt);
    updateSkullParticleLayer(dt);
    MineradioSonicTopography.update(dt, {
      scene: scene, fx: fx, time: u.uTime.value, audio: audio,
      visualRotation: particles.rotation, visualRotationActive: orbit.rotating
    });
    MineradioSonicWorkshop.update(dt, { scene: scene, fx: fx, time: u.uTime.value, audio: audio });
    renderer.render(scene, camera);
    reportFirstFrame(skull, workshop);
    if (!pendingFrame) lastFrame = 0;
  }

  function reportFirstFrame(skull, workshop) {
    if (sceneRevision === null || reportedRevision === sceneRevision ||
        selected < 0 || !artworkReady || !innerWidth || !innerHeight ||
        (skull && !skullParticleAsset.data && !skullParticleAsset.failed) ||
        (workshop && !MineradioSonicWorkshop.hasVisibleFrame())) return;
    // Let the rendered scene cross a browser frame boundary. Dart also asks
    // the native WebView to confirm the resulting state is ready to draw.
    var revision = sceneRevision;
    reportedRevision = revision;
    requestAnimationFrame(function () {
      if (revision === sceneRevision && window.MestingStage) {
        MestingStage.postMessage('frame-ready:' + revision);
      }
    });
  }

  window.mestingStage = {
    update: function (packet) {
      if (packet.sceneRevision !== undefined) sceneRevision = packet.sceneRevision;
      if (packet.options) applyOptions(packet.options);
      if (packet.palette !== undefined) stageLyrics.coverPalette = packet.palette;
      if (packet.artwork !== undefined) applyArtwork(packet.artwork);
      if (packet.audio) audio = packet.audio;
      if (packet.orbit) {
        gestureRotation.y = packet.orbit[0];
        gestureRotation.x = packet.orbit[1];
      }
      if (packet.active !== undefined) active = packet.active;
      window.playing = active;
      if (packet.media) {
        window.currentIdx = 0;
        window.playQueue = [{ title: packet.media.title, artist: packet.media.artist, cover: artwork }];
        window.audio = {
          paused: !active,
          duration: packet.media.duration,
          currentTime: packet.media.position
        };
      }
      coverBackground.style.backgroundImage = fx.mestingAlbum && artwork ? 'url("' + artwork + '")' : '';
      coverBackground.style.backgroundSize = (100 * (fx.mestingAlbumZoom || 1)) + '% auto';
      coverBackground.style.backgroundPosition = fx.mestingAlbumX + '% ' + fx.mestingAlbumY + '%';
      coverBackground.style.opacity = fx.mestingAlbum ? '.22' : '0';
      drawFor(packet.options ? 1000 : 90);
    },
    pause: function () {
      active = false;
      window.playing = false;
      if (window.audio) window.audio.paused = true;
      dirtyUntil = 0;
      if (pendingFrame) cancelAnimationFrame(pendingFrame);
      pendingFrame = 0;
      lastFrame = 0;
      if (selected === SONIC_WORKSHOP_PRESET_INDEX) MineradioSonicWorkshop.clear();
    }
  };
  window.addEventListener('resize', resize);
  window.addEventListener('mesting-workshop-first-frame', function () { drawFor(600); });
  document.addEventListener('visibilitychange', function () {
    if (document.hidden) window.mestingStage.pause();
    else drawFor(600);
  });
  renderer.domElement.addEventListener('webglcontextlost', function (event) {
    event.preventDefault();
    if (window.MestingStage) MestingStage.postMessage('error:WebGL context lost');
  });
  if (window.MestingStage) MestingStage.postMessage('ready');
})();
