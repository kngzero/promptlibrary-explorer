import Foundation

/// The page the phone opens (canvas: "The phone page"): connecting, showing a
/// picture / video / audio, nothing to show, and preview ended. Self-contained:
/// no fonts, scripts or images from anywhere else.
enum DevicePreviewPage {
    static let endedText = "Preview ended. To watch again, choose Preview on Device in PromptLibrary Explorer and scan the new code."

    static let html = #"""
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="dark">
<meta name="referrer" content="no-referrer">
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
.meta{padding:16px 20px calc(env(safe-area-inset-bottom) + 22px);display:flex;flex-direction:column;gap:4px}
#name{font-size:14px;font-weight:700;word-break:break-all}
#facts{font-size:12px;color:var(--muted)}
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
  <div class="meta"><p id="name"></p><p id="facts"></p></div>
</section>

<section id="ended" class="state" aria-live="assertive">
  <svg class="icon" width="40" height="40" viewBox="0 0 24 24" fill="none" stroke="#a3a3a8" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="7" y="2.5" width="10" height="19" rx="2.5"></rect><path d="M11 18.5h2M4 4l16 16"></path></svg>
  <h1>Preview ended</h1>
  <p style="font-size:13px;line-height:1.55;color:#c9c9cd">The Mac stopped the preview or disconnected this phone.</p>
  <p class="note">To watch again, choose Preview on Device in Explorer and scan the new code.</p>
</section>

<script>
(function () {
  var params = new URLSearchParams(location.search);
  var key = params.get('k') || '';
  var device = sessionStorage.getItem('plx-device');
  if (!device) {
    device = Math.random().toString(36).slice(2) + Date.now().toString(36);
    sessionStorage.setItem('plx-device', device);
  }
  var q = '?k=' + encodeURIComponent(key) + '&d=' + encodeURIComponent(device);
  var current = null, media = null, source = null, ended = false, lastReport = 0, failures = 0;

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
      img.src = item.src; img.alt = item.name; img.decoding = 'async';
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
      media.src = item.src;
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
  }

  function control(c) {
    if (!media) return;
    if (c.action === 'play') { var p = media.play(); if (p && p.catch) p.catch(function () {}); }
    else if (c.action === 'pause') media.pause();
    else if (c.action === 'seek' && typeof c.time === 'number') media.currentTime = c.time;
  }

  function end() {
    ended = true;
    if (media) { try { media.pause(); } catch (e) {} }
    if (source) source.close();
    show('ended');
  }

  function connect() {
    if (ended) return;
    source = new EventSource('/events' + q);
    source.addEventListener('open', function () { failures = 0; });
    source.addEventListener('item', function (e) { try { render(JSON.parse(e.data)); } catch (x) {} });
    source.addEventListener('control', function (e) { try { control(JSON.parse(e.data)); } catch (x) {} });
    source.addEventListener('end', end);
    source.onerror = function () {
      if (ended) return;
      failures += 1;
      // The browser retries on its own; after a while, check whether the session is over.
      if (failures >= 3) {
        fetch('/' + q, { method: 'HEAD', cache: 'no-store' }).then(function (r) {
          if (r.status === 410 || r.status === 403) end();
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
    if (e.touches.length !== 1) { st = 0; return; }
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

  if (!key) { end(); } else { connect(); }
})();
</script>
</body>
</html>
"""#
}
