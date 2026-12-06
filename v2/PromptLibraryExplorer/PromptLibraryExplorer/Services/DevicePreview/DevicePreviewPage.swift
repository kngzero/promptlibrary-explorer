import Foundation

/// The page the phone opens (canvas: "The phone page"): connecting, showing a
/// picture / video / audio, nothing to show, and preview ended. Self-contained:
/// no fonts, scripts or images from anywhere else.
enum DevicePreviewPage {
    static let endedText = "Preview ended. To watch again, choose Preview on Device in PromptLibrary Explorer and scan the new code."
    static let notPairedText = "This phone isn't paired anymore, or Preview on Device is off. Turn it on in PromptLibrary Explorer, or scan a new code."

    static let html = #"""
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="dark">
<meta name="referrer" content="no-referrer">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="apple-mobile-web-app-title" content="Preview">
<meta name="theme-color" content="#000000">
<link rel="apple-touch-icon" href="/icon.png">
<title>PromptLibrary Explorer · Preview</title>
<style>
:root{--ground:#000;--ink:#f2f2f4;--soft:#c9c9cd;--muted:#a3a3a8;--chip:rgba(28,28,30,.82);--line:rgba(255,255,255,.14)}
*{box-sizing:border-box}
html,body{margin:0;height:100%;background:var(--ground);color:var(--ink);font:500 15px -apple-system,BlinkMacSystemFont,"Helvetica Neue",Helvetica,Arial,sans-serif;-webkit-text-size-adjust:100%}
body{display:flex;flex-direction:column;min-height:100dvh}
.state{flex:1;display:none;flex-direction:column;align-items:center;justify-content:center;gap:16px;padding:40px 32px;text-align:center}
.state.on{display:flex}
h1{margin:0;font-size:24px;font-weight:800;letter-spacing:.02em;text-transform:uppercase}
p{margin:0}
.lead{font-size:14px;font-weight:600;color:var(--soft);display:flex;align-items:center;gap:8px}
.note{font-size:13px;line-height:1.55;color:var(--muted);max-width:300px}
.dot{width:8px;height:8px;border-radius:99px;flex:none}
.mark{width:44px;height:44px;display:grid;grid-template-columns:1fr 1fr;gap:4px}
.mark span{border-radius:4px}
#show{flex:1;display:none;flex-direction:column}
#show.on{display:flex}
#stage{flex:1;position:relative;display:flex;align-items:center;justify-content:center;overflow:hidden;touch-action:pan-y pinch-zoom}
#stage img,#stage video{max-width:100%;max-height:100%;display:block}
#stage img{width:100%;height:100%;object-fit:contain}
#stage video{width:100%;height:100%;object-fit:contain;background:#000}
.chips{position:absolute;left:16px;right:16px;top:calc(env(safe-area-inset-top) + 14px);display:flex;justify-content:space-between;pointer-events:none}
.chipm{height:26px;padding:0 10px;border-radius:999px;background:var(--chip);border:1px solid var(--line);font-size:11px;font-weight:600;display:inline-flex;align-items:center;gap:7px}
.audio{display:flex;flex-direction:column;align-items:center;gap:22px;width:100%;padding:0 24px}
.audio svg{opacity:.7}
.audio audio{width:100%}
.tap{position:absolute;inset:0;display:none;align-items:center;justify-content:center;background:rgba(0,0,0,.35);border:0;color:#111;font:inherit;cursor:pointer}
.tap.on{display:flex}
.tap span{height:56px;padding:0 24px;border-radius:999px;background:#fff;display:inline-flex;align-items:center;gap:10px;font-weight:700;font-size:15px}
.meta{padding:14px 16px calc(env(safe-area-inset-bottom) + 18px) 20px;display:flex;align-items:center;gap:12px}
.metatext{flex:1;min-width:0;display:flex;flex-direction:column;gap:4px}
#name{font-size:14px;font-weight:700;overflow-wrap:anywhere}
#facts,#hint{font-size:12px;color:var(--muted)}
#hint{display:none;color:var(--soft)}
.btns{display:flex;gap:8px;flex:none}
.round{width:44px;height:44px;border-radius:999px;border:1px solid var(--line);background:var(--chip);color:var(--ink);display:inline-flex;align-items:center;justify-content:center;padding:0;cursor:pointer}
.round[hidden]{display:none}
#show{position:relative}
.chips,.meta{transition:opacity .4s}
body.immersive.pic .meta{position:absolute;left:0;right:0;bottom:0;padding-top:40px;background:linear-gradient(transparent,rgba(0,0,0,.7))}
body.immersive.idle .chips,body.immersive.idle .meta{opacity:.35}
body.immersive.idle #facts{display:none}
body.immersive.idle #hint{display:block}
.sheetwrap{position:fixed;inset:0;z-index:5;background:rgba(0,0,0,.55);display:flex;align-items:flex-end}
.sheetwrap[hidden]{display:none}
.sheet{width:100%;padding:26px 24px calc(env(safe-area-inset-bottom) + 30px);border-radius:28px 28px 0 0;background:#1c1c1e;border-top:1px solid rgba(255,255,255,.12)}
.sheet>div{display:none;flex-direction:column;gap:14px}
.sheet>div.on{display:flex}
.sheet h2{margin:0;font-size:22px;font-weight:800;letter-spacing:.02em;text-transform:uppercase}
.sheet p{font-size:13px;line-height:1.55;color:var(--soft)}
.sheet .small{font-size:12px;color:var(--muted)}
.sheet .center{align-items:center;text-align:center}
.sheet .err{color:#fca5a5;font-weight:600}
.sheet .err:empty{display:none}
.primary{height:52px;border:0;border-radius:999px;background:#fff;color:#111;font-weight:700;font-size:15px;font-family:inherit;cursor:pointer}
.secondary{height:44px;border:1px solid rgba(255,255,255,.16);border-radius:999px;background:transparent;color:var(--ink);font-weight:600;font-size:14px;font-family:inherit;cursor:pointer}
.status{display:flex;align-items:center;gap:8px;font-weight:700;color:var(--ink)!important}
.step{display:flex;align-items:center;gap:12px;font-size:13px;font-weight:600}
.num{width:26px;height:26px;flex:none;border-radius:999px;background:#2c2c2e;display:inline-flex;align-items:center;justify-content:center;font-size:12px;font-weight:700}
#nothing .icon,#ended .icon{opacity:.7}
</style>
</head>
<body>
<section id="connecting" class="state on" aria-live="polite">
  <span class="mark" aria-hidden="true"><span style="background:#e879f9"></span><span style="background:#facc15"></span><span style="background:#22d3ee"></span><span style="background:#f472b6"></span></span>
  <h1>PromptLibrary Explorer</h1>
  <p class="lead" role="status"><span class="dot" style="background:#facc15"></span><span id="connText">Connecting to your Mac…</span></p>
  <p class="note">Keep this page open. What you select in Explorer appears here.</p>
</section>

<section id="nothing" class="state" aria-live="polite">
  <svg class="icon" width="40" height="40" viewBox="0 0 24 24" fill="none" stroke="#a3a3a8" stroke-width="1.5" aria-hidden="true"><rect x="3" y="5" width="18" height="14" rx="2"></rect><path d="m3 16 5-5 4 4 3-3 6 6"></path></svg>
  <p class="lead" id="nothingName"></p>
  <p class="note" id="nothingFacts">Select a picture, video or audio file in Explorer.</p>
</section>

<section id="show" aria-live="polite">
  <div id="stage"></div>
  <div class="meta">
    <div class="metatext"><p id="name"></p><p id="facts"></p><p id="hint">Tap to show controls</p></div>
    <div class="btns">
      <button id="homeBtn" class="round" aria-label="Keep on Home Screen" title="Keep on Home Screen"><svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3.5" y="3.5" width="17" height="17" rx="4"></rect><path d="M12 8.5v7M8.5 12h7"></path></svg></button>
      <button id="fsBtn" class="round" aria-label="Full screen" title="Full screen" hidden></button>
    </div>
  </div>
</section>

<div id="sheetWrap" class="sheetwrap" hidden>
  <section class="sheet" role="dialog" aria-modal="true" aria-label="Keep on Home Screen">
    <div id="sheetAsk">
      <svg width="36" height="36" viewBox="0 0 24 24" fill="none" stroke="#f2f2f4" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3.5" y="3.5" width="17" height="17" rx="4"></rect><path d="M12 8.5v7M8.5 12h7"></path></svg>
      <h2>Keep on Home Screen</h2>
      <p>Pair this phone with your Mac. An icon on your Home Screen then opens the preview full screen, without scanning a code.</p>
      <p class="small">It works while Preview on Device is on and you're on the same Wi-Fi. Your Mac asks you to allow it.</p>
      <p class="err" id="askMsg" role="alert"></p>
      <button class="primary" id="askBtn">Ask My Mac</button>
      <button class="secondary" id="notNow">Not Now</button>
    </div>
    <div id="sheetWait" class="center">
      <svg width="40" height="40" viewBox="0 0 24 24" fill="none" stroke="#c9c9cd" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="2.5" y="4" width="19" height="13" rx="2"></rect><path d="M8 21h8M12 17v4"></path></svg>
      <h2>Allow on your Mac</h2>
      <p class="status" role="status"><span class="dot" style="background:#facc15"></span>Waiting for Keep Paired…</p>
      <p class="small">Explorer is asking on your Mac. Click Keep Paired there to finish.</p>
      <button class="secondary" id="waitCancel" style="width:100%">Cancel</button>
    </div>
    <div id="sheetDone">
      <p class="status" role="status"><span class="dot" style="background:#22c55e"></span>Paired with your Mac</p>
      <h2>Add it to your Home Screen</h2>
      <div class="step"><span class="num">1</span><span id="step1">Tap Share <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:-4px" aria-label="(the Share icon)"><path d="M12 3v12M8 7l4-4 4 4"></path><path d="M6 11H5a1 1 0 0 0-1 1v8a1 1 0 0 0 1 1h14a1 1 0 0 0 1-1v-8a1 1 0 0 0-1-1h-1"></path></svg> in Safari</span></div>
      <div class="step"><span class="num">2</span><span id="step2">Choose Add to Home Screen</span></div>
      <div class="step"><span class="num">3</span><span>Open the icon whenever the preview is on</span></div>
      <p class="small" id="androidNote">On Android, open the browser menu and choose Add to Home screen.</p>
      <button class="primary" id="doneBtn">Done</button>
    </div>
  </section>
</div>

<section id="ended" class="state" aria-live="assertive">
  <svg class="icon" width="40" height="40" viewBox="0 0 24 24" fill="none" stroke="#a3a3a8" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="7" y="2.5" width="10" height="19" rx="2.5"></rect><path d="M11 18.5h2M4 4l16 16"></path></svg>
  <h1 id="endedTitle">Preview ended</h1>
  <p id="endedLead" style="font-size:13px;line-height:1.55;color:#c9c9cd">The Mac stopped the preview or disconnected this phone.</p>
  <p class="note" id="endedNote">To watch again, choose Preview on Device in Explorer and scan the new code.</p>
</section>

<script>
(function () {
  var params = new URLSearchParams(location.search);
  var key = params.get('k') || '';
  // A paired phone (opened from its Home Screen icon) carries a lasting key instead.
  var pair = params.get('p') || '';
  var device = sessionStorage.getItem('plx-device');
  if (!device) {
    device = Math.random().toString(36).slice(2) + Date.now().toString(36);
    sessionStorage.setItem('plx-device', device);
  }
  var q = '';
  function setAuth() {
    q = '?' + (pair ? 'p=' + encodeURIComponent(pair) : 'k=' + encodeURIComponent(key)) + '&d=' + encodeURIComponent(device);
  }
  setAuth();
  var current = null, media = null, source = null, ended = false, lastReport = 0, failures = 0;
  var isAndroid = /Android/.test(navigator.userAgent);
  var standalone = navigator.standalone === true || matchMedia('(display-mode: standalone)').matches || matchMedia('(display-mode: fullscreen)').matches;
  var docFS = !!(document.fullscreenEnabled || document.webkitFullscreenEnabled);
  var sheetOpen = false, idleTimer = null;
  function $(id) { return document.getElementById(id); }
  function mediaURL(src) { return src + (src.indexOf('?') < 0 ? q : '&' + q.slice(1)); }

  // Full screen: the whole page where the browser allows it (Android, iPad);
  // on iPhone, the video in the system player. From the Home Screen the page
  // already fills the screen.
  var ENTER = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5"></path></svg>';
  var EXIT = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5"></path></svg>';
  function fsElement() { return document.fullscreenElement || document.webkitFullscreenElement || null; }
  function immersive() { return standalone || !!fsElement(); }
  function toggleFullscreen() {
    if (fsElement()) {
      var exit = document.exitFullscreen || document.webkitExitFullscreen;
      if (exit) { var x = exit.call(document); if (x && x.catch) x.catch(function () {}); }
      return;
    }
    if (docFS) {
      var el = document.documentElement;
      var enter = el.requestFullscreen || el.webkitRequestFullscreen;
      if (enter) { var r = enter.call(el); if (r && r.catch) r.catch(function () {}); }
      return;
    }
    if (media && typeof media.webkitEnterFullscreen === 'function') { try { media.webkitEnterFullscreen(); } catch (e) {} }
  }
  function updateChrome() {
    var fsb = $('fsBtn');
    var videoOnly = !docFS && media && current && current.kind === 'video' && typeof media.webkitEnterFullscreen === 'function';
    fsb.hidden = !(docFS || videoOnly);
    var full = !!fsElement();
    fsb.innerHTML = full ? EXIT : ENTER;
    fsb.setAttribute('aria-label', full ? 'Exit full screen' : 'Full screen');
    fsb.title = full ? 'Exit full screen' : 'Full screen';
    $('homeBtn').hidden = standalone;
    document.body.classList.toggle('immersive', immersive());
    document.body.classList.toggle('pic', !!(current && current.kind === 'image'));
    wake();
  }
  // In full screen the controls fade after 3 seconds; a touch brings them back.
  function wake() {
    document.body.classList.remove('idle');
    clearTimeout(idleTimer);
    if (immersive() && !sheetOpen) idleTimer = setTimeout(function () { document.body.classList.add('idle'); }, 3000);
  }

  // Keep on Home Screen: the Mac approves, then this page carries a lasting key.
  function sheet(state, message) {
    sheetOpen = !!state;
    $('sheetWrap').hidden = !state;
    ['Ask', 'Wait', 'Done'].forEach(function (s) { $('sheet' + s).classList.toggle('on', state === s.toLowerCase()); });
    $('askMsg').textContent = message || '';
    if (state) {
      var focus = state === 'ask' ? $('askBtn') : state === 'wait' ? $('waitCancel') : $('doneBtn');
      setTimeout(function () { focus.focus(); }, 0);
    }
    wake();
  }
  function addManifest() {
    if (!pair || document.querySelector('link[rel=manifest]')) return;
    var link = document.createElement('link');
    link.rel = 'manifest';
    link.href = '/manifest.webmanifest?p=' + encodeURIComponent(pair);
    document.head.appendChild(link);
  }
  if (isAndroid) {
    $('step1').textContent = 'Open the browser menu (⋮)';
    $('step2').textContent = 'Choose Add to Home screen';
    $('androidNote').hidden = true;
  }
  $('homeBtn').addEventListener('click', function () { sheet(pair ? 'done' : 'ask'); });
  $('fsBtn').addEventListener('click', toggleFullscreen);
  $('notNow').addEventListener('click', function () { sheet(null); });
  $('doneBtn').addEventListener('click', function () { sheet(null); });
  $('waitCancel').addEventListener('click', function () { post('/pair/cancel', {}); sheet(null); });
  $('askBtn').addEventListener('click', function () {
    fetch('/pair' + q, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' }).then(function (r) {
      if (r.status === 202) { sheet('wait'); return; }
      return r.text().then(function (t) { sheet('ask', t || "Your Mac didn't answer. Try again."); });
    }).catch(function () { sheet('ask', "Couldn't reach your Mac. Check you're on the same Wi-Fi."); });
  });
  document.addEventListener('fullscreenchange', updateChrome);
  document.addEventListener('webkitfullscreenchange', updateChrome);
  document.addEventListener('click', wake);

  function show(id) {
    ['connecting', 'nothing', 'show', 'ended'].forEach(function (s) {
      document.getElementById(s).classList.toggle('on', s === id);
    });
  }

  function post(path, body) {
    try {
      fetch(path + q, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body), keepalive: true });
    } catch (e) {}
  }

  function report(force) {
    if (!media || !current) return;
    var now = Date.now();
    if (!force && now - lastReport < 1000) return;
    lastReport = now;
    post('/report', { id: current.id, playing: !media.paused && !media.ended, time: media.currentTime || 0, duration: isFinite(media.duration) ? media.duration : 0 });
  }

  function chip(text, live) {
    var c = document.createElement('span');
    c.className = 'chipm';
    if (live) {
      var d = document.createElement('span');
      d.className = 'dot'; d.style.background = '#22c55e'; d.style.width = '7px'; d.style.height = '7px';
      c.appendChild(d);
    }
    c.appendChild(document.createTextNode(text));
    return c;
  }

  function render(item) {
    if (media) { try { media.pause(); } catch (e) {} }
    media = null;
    current = item;
    if (!item.src || item.kind === 'none' || item.kind === 'unsupported') {
      document.getElementById('nothingName').textContent = item.name || '';
      document.getElementById('nothingFacts').textContent = item.facts || 'Select a picture, video or audio file in Explorer.';
      show('nothing');
      return;
    }
    var stage = document.getElementById('stage');
    stage.textContent = '';
    if (item.kind === 'image') {
      var img = document.createElement('img');
      img.src = mediaURL(item.src); img.alt = item.name; img.decoding = 'async';
      stage.appendChild(img);
    } else {
      var isVideo = item.kind === 'video';
      var holder = stage;
      if (!isVideo) {
        holder = document.createElement('div');
        holder.className = 'audio';
        holder.innerHTML = '<svg width="72" height="72" viewBox="0 0 24 24" fill="none" stroke="#f2f2f4" stroke-width="1.4" stroke-linecap="round" aria-hidden="true"><path d="M3 12h2M7 8v8M11 5v14M15 9v6M19 7v10M21 12h0"></path></svg>';
        stage.appendChild(holder);
      }
      media = document.createElement(isVideo ? 'video' : 'audio');
      media.src = mediaURL(item.src);
      media.controls = true;
      media.preload = 'auto';
      media.setAttribute('playsinline', '');
      holder.appendChild(media);
      var tap = document.createElement('button');
      tap.className = 'tap';
      tap.innerHTML = '<span><svg width="14" height="14" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M7 4v16l13-8z"></path></svg>Tap to play</span>';
      tap.addEventListener('click', function () { tap.classList.remove('on'); media.play(); });
      stage.appendChild(tap);
      ['play', 'pause', 'ended', 'seeked', 'loadedmetadata'].forEach(function (ev) { media.addEventListener(ev, function () { report(true); }); });
      media.addEventListener('timeupdate', function () { report(false); });
      var attempt = media.play();
      if (attempt && attempt.catch) attempt.catch(function () { tap.classList.add('on'); });
    }
    var chips = document.createElement('div');
    chips.className = 'chips';
    chips.appendChild(chip('Live from Explorer', true));
    if (item.index && item.count) chips.appendChild(chip(item.index + ' of ' + item.count));
    stage.appendChild(chips);
    document.getElementById('name').textContent = item.name || '';
    document.getElementById('facts').textContent = item.facts || '';
    show('show');
    updateChrome();
  }

  function control(c) {
    if (!media) return;
    if (c.action === 'play') { var p = media.play(); if (p && p.catch) p.catch(function () {}); }
    else if (c.action === 'pause') media.pause();
    else if (c.action === 'seek' && typeof c.time === 'number') media.currentTime = c.time;
  }

  function end(kind) {
    ended = true;
    if (media) { try { media.pause(); } catch (e) {} }
    if (source) source.close();
    sheet(null);
    if (kind === 'unpaired') {
      $('endedTitle').textContent = 'Not paired';
      $('endedLead').textContent = 'Your Mac forgot this phone, so its Home Screen icon no longer opens the preview.';
      $('endedNote').textContent = 'To watch again, choose Preview on Device in Explorer and scan the new code.';
    } else if (pair) {
      $('endedNote').textContent = 'To watch again, turn on Preview on Device in Explorer, then open this again.';
    }
    show('ended');
  }

  function connect() {
    if (ended) return;
    source = new EventSource('/events' + q);
    source.addEventListener('open', function () { failures = 0; });
    source.addEventListener('item', function (e) { try { render(JSON.parse(e.data)); } catch (x) {} });
    source.addEventListener('control', function (e) { try { control(JSON.parse(e.data)); } catch (x) {} });
    source.addEventListener('end', function () { end(); });
    source.addEventListener('unpaired', function () { end('unpaired'); });
    source.addEventListener('paired', function (e) {
      try {
        var data = JSON.parse(e.data);
        if (!data.key) return;
        pair = data.key;
        setAuth();
        // Add to Home Screen keeps this address, so the icon opens the preview.
        history.replaceState(null, '', '/?p=' + encodeURIComponent(pair));
        addManifest();
        sheet('done');
      } catch (x) {}
    });
    source.addEventListener('pair-denied', function () { sheet('ask', "Your Mac didn't allow it."); });
    source.onerror = function () {
      if (ended) return;
      failures += 1;
      // The browser retries on its own; after a while, check whether the session is over.
      if (failures >= 3) {
        fetch('/' + q, { method: 'HEAD', cache: 'no-store' }).then(function (r) {
          if (r.status === 410 || r.status === 403) end(pair ? 'unpaired' : undefined);
        }).catch(function () {
          // The Mac is gone (stopped while this phone slept): give up after about a minute.
          if (failures >= 20) { end(); return; }
          document.getElementById('connText').textContent = 'Reconnecting to your Mac…';
          if (!current) show('connecting');
        });
      }
    };
  }

  // Swipe left / right (not while zoomed in) steps through Explorer's items.
  var sx = 0, sy = 0, st = 0;
  document.addEventListener('touchstart', function (e) {
    wake();
    if (sheetOpen || e.touches.length !== 1) { st = 0; return; }
    sx = e.touches[0].clientX; sy = e.touches[0].clientY; st = Date.now();
  }, { passive: true });
  document.addEventListener('touchend', function (e) {
    if (!st || ended) return;
    var t = e.changedTouches[0];
    var dx = t.clientX - sx, dy = t.clientY - sy;
    var zoomed = window.visualViewport && window.visualViewport.scale > 1.05;
    if (!zoomed && Date.now() - st < 600 && Math.abs(dx) > 60 && Math.abs(dy) < 50) {
      post('/nav', { dir: dx < 0 ? 'next' : 'prev' });
    }
    st = 0;
  }, { passive: true });

  document.addEventListener('visibilitychange', function () {
    if (document.visibilityState === 'visible' && !ended && source && source.readyState === 2) connect();
  });

  addManifest();
  updateChrome();
  if (!key && !pair) { end(); } else { connect(); }
})();
</script>
</body>
</html>
"""#
}
