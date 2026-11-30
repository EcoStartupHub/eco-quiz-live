// Ortaq köməkçilər: Supabase RPC çağırışı (fetch), token saxlama, səs, escape
(function () {
  const CFG = window.ECO || {};
  const configured = CFG.SUPABASE_URL && !/YOUR-PROJECT/.test(CFG.SUPABASE_URL) && CFG.SUPABASE_KEY && !/YOUR-ANON/.test(CFG.SUPABASE_KEY);

  async function rpc(name, args) {
    if (!configured) throw new Error('assets/config.js doldurulmayıb (Supabase URL və açar).');
    const headers = { 'Content-Type': 'application/json', apikey: CFG.SUPABASE_KEY };
    if (/^eyJ/.test(CFG.SUPABASE_KEY)) headers.Authorization = 'Bearer ' + CFG.SUPABASE_KEY;
    let r;
    try {
      r = await fetch(CFG.SUPABASE_URL.replace(/\/$/, '') + '/rest/v1/rpc/' + name, {
        method: 'POST', headers, body: JSON.stringify(args || {}), cache: 'no-store'
      });
    } catch (e) { throw new Error('Şəbəkə xətası. İnternet bağlantısını yoxlayın.'); }
    let data = null;
    try { data = await r.json(); } catch (_) {}
    if (!r.ok) throw new Error((data && (data.message || data.hint)) || ('Server xətası (' + r.status + ')'));
    return data;
  }

  const store = {
    get(k) { try { return localStorage.getItem(k); } catch (_) { return null; } },
    set(k, v) { try { localStorage.setItem(k, v); } catch (_) {} },
    del(k) { try { localStorage.removeItem(k); } catch (_) {} }
  };

  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])); }
  const mmss = s => String(Math.floor(s / 60)).padStart(2, '0') + ':' + String(s % 60).padStart(2, '0');
  const letter = i => String.fromCharCode(65 + i);

  // Şəbəkə kəsiləndə yuxarıda xəbərdarlıq
  let bar = null;
  function netState(ok) {
    if (ok) { if (bar) { bar.remove(); bar = null; } return; }
    if (!bar) { bar = document.createElement('div'); bar.className = 'netbad'; bar.textContent = 'Bağlantı kəsilib — yenidən qoşulmağa çalışırıq…'; document.body.appendChild(bar); }
  }

  // Növbəti sorğunu əvvəlki bitəndən sonra göndərən sorğulayıcı (üst-üstə yığılmır)
  function poll(fn, ms) {
    let stop = false;
    (async function loop() {
      while (!stop) {
        const t0 = Date.now();
        try { await fn(); netState(true); } catch (e) { netState(false); }
        await new Promise(r => setTimeout(r, Math.max(150, ms - (Date.now() - t0))));
      }
    })();
    return () => { stop = true; };
  }

  // Səs
  let actx = null, lastBeep = 0;
  function audio() {
    if (!actx) { const AC = window.AudioContext || window.webkitAudioContext; if (AC) actx = new AC(); }
    if (actx && actx.state === 'suspended') actx.resume().catch(() => {});
    return actx;
  }
  ['pointerdown', 'touchstart', 'keydown'].forEach(ev => window.addEventListener(ev, () => audio(), { once: true, passive: true }));
  function tickBeep(sec) {
    if (!sec) { lastBeep = 0; return; }
    if (sec === lastBeep) return; lastBeep = sec;
    try {
      const c = audio(); if (!c) return; const n = c.currentTime, o = c.createOscillator(), g = c.createGain();
      o.type = 'sine'; o.frequency.setValueAtTime(sec === 1 ? 1046 : 784, n);
      g.gain.setValueAtTime(0.001, n); g.gain.exponentialRampToValueAtTime(0.075, n + 0.015); g.gain.exponentialRampToValueAtTime(0.0001, n + 0.13);
      o.connect(g); g.connect(c.destination); o.start(n); o.stop(n + 0.14);
    } catch (_) {}
  }
  function revealChime() {
    try {
      const c = audio(); if (!c) return; const n = c.currentTime;
      [523.25, 659.25, 783.99, 1046.5].forEach((f, i) => {
        const o = c.createOscillator(), g = c.createGain(), t = n + i * 0.07;
        o.type = 'triangle'; o.frequency.setValueAtTime(f, t);
        g.gain.setValueAtTime(0.001, t); g.gain.exponentialRampToValueAtTime(0.07, t + 0.02); g.gain.exponentialRampToValueAtTime(0.0001, t + 0.32);
        o.connect(g); g.connect(c.destination); o.start(t); o.stop(t + 0.34);
      });
    } catch (_) {}
  }

  window.Eco = { rpc, store, esc, mmss, letter, poll, tickBeep, revealChime, configured };
})();
