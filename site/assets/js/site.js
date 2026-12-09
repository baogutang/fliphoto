/* FliPhoto site script. Plain JavaScript, no dependencies, no network requests
   (the only fetches are the site's own page-turn sounds, and only after you turn sound on). */
(() => {
  'use strict';

  const root = document.documentElement;
  root.classList.remove('no-js');
  const LANG = (root.lang || 'zh').toLowerCase().startsWith('zh') ? 'zh' : 'en';
  const mqReduce = window.matchMedia('(prefers-reduced-motion: reduce)');
  const reduced = () => mqReduce.matches;
  const SCRIPT_URL = (document.currentScript && document.currentScript.src) || location.href;

  const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
  const D2R = Math.PI / 180;
  const now = () => performance.now();

  /* ------------------------------------------------------------------ strings */
  const STR = {
    zh: {
      months: ['一月', '二月', '三月', '四月', '五月', '六月', '七月', '八月', '九月', '十月', '十一月', '十二月'],
      idx: ['一月', '二月', '三月', '四月', '五月', '六月', '七月', '八月', '九月', '十月', '十一月', '十二月'],
      week: ['一', '二', '三', '四', '五', '六', '日'],
      cover: '封面',
      pageLabel: (p) => (p === 0 ? '封面' : STR.zh.months[p - 1]),
      pageStatus: (p, y) => (p === 0 ? `${y} 年，封面` : `${y} 年${STR.zh.months[p - 1]}，第 ${p} 页，共 12 页`),
      bookAria: (y) => `演示：${y} 年的月历书`,
      today: '今日',
      onThisDay: '那年今日',
      bookButton: (label, sel) => `${label}${sel ? '，当前选中，按回车在上面翻开' : ''}`,
      yearLabel: (y) => `${y} 年`,
      spines: ['暖黄', '朱红', '森绿', '钴蓝', '鸢尾', '橘橙', '绯红', '曜黑'],
      similar: (n) => `${n} 张相似`,
      pending: (n, mb) => `待删 ${n} 项 · ${mb} MB`,
      photoAria: (it) => `${it.date}，${it.size}${it.video ? '，视频' : ''}`,
      detailDate: (d) => {
        const [m, day] = d.split('.');
        return `${m}月${day}日`;
      },
      announceDelete: '已放进待删，可以撤销',
      announceUndo: '已撤销',
      announceKeep: '留着，下一张',
      sound: '翻页声',
    },
    en: {
      months: ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'],
      idx: ['J', 'F', 'M', 'A', 'M', 'J', 'J', 'A', 'S', 'O', 'N', 'D'],
      week: ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
      cover: 'Cover',
      pageLabel: (p) => (p === 0 ? 'Cover' : STR.en.months[p - 1]),
      pageStatus: (p, y) => (p === 0 ? `${y}, cover` : `${STR.en.months[p - 1]} ${y}, page ${p} of 12`),
      bookAria: (y) => `Demo: calendar book for ${y}`,
      today: 'Today',
      onThisDay: 'On This Day',
      bookButton: (label, sel) => `${label}${sel ? ', selected. Press Enter to open it above' : ''}`,
      yearLabel: (y) => `${y}`,
      spines: ['Saffron', 'Vermilion', 'Meadow', 'Cobalt', 'Iris', 'Tangerine', 'Rose', 'Obsidian'],
      similar: (n) => `${n} similar`,
      pending: (n, mb) => `${n} to delete · ${mb} MB`,
      photoAria: (it) => `${it.date}, ${it.size}${it.video ? ', video' : ''}`,
      detailDate: (d) => {
        const [m, day] = d.split('.');
        return `${STR.en.months[+m - 1]} ${day}`;
      },
      announceDelete: 'Marked for deletion. You can undo it.',
      announceUndo: 'Restored',
      announceKeep: 'Kept. Next photo.',
      sound: 'Page sound',
    },
  };
  const S = STR[LANG];

  /* ------------------------------------------------------------------ palette (Stage.kt) */
  const MONTH_COLORS = ['#D9534F', '#D3A24D', '#4FA58A', '#D9668C', '#4C8FD6', '#3FA7A0', '#9A6BB0', '#E0784F', '#B98B5E', '#C9503F', '#8D7BC8', '#3E8FA3'];
  const SPINES = [
    ['#F2C94C', '#C99D24'],
    ['#E85D4A', '#B83B2B'],
    ['#5EC46D', '#399446'],
    ['#4D8DF5', '#2C61BA'],
    ['#9373F5', '#684AC4'],
    ['#F08A4B', '#C26227'],
    ['#E86B8B', '#B84564'],
    ['#34353C', '#1D1E22'],
  ];

  /* ------------------------------------------------------------------ dates */
  const NOW = new Date();
  const TODAY = { y: NOW.getFullYear(), m: NOW.getMonth() + 1, d: NOW.getDate() };
  const DEMO_YEAR = TODAY.y;
  const START_PAGE = clamp(TODAY.m, 1, 12);
  const isFuture = (y, m, d) => y > TODAY.y || (y === TODAY.y && (m > TODAY.m || (m === TODAY.m && d > TODAY.d)));

  function mulberry32(a) {
    return function () {
      a |= 0;
      a = (a + 0x6d2b79f5) | 0;
      let t = Math.imul(a ^ (a >>> 15), 1 | a);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }
  const seedOf = (...n) => n.reduce((h, v) => Math.imul(h ^ v, 2654435761) >>> 0, 2166136261);

  /* ------------------------------------------------------------------ demo photos
     Stock landscapes, food and pets (Unsplash License, credited in THIRD_PARTY.md).
     Each key maps to a CSS class in photos.css, e.g. 'beach.0' -> .s-beach-0. */
  const POOLS = {
    winter: ['snow.0', 'snow.1', 'citynight.0', 'nightsky.0', 'coffee.0', 'window.0', 'cake.0', 'food.0', 'cat.0', 'fireworks.0', 'citynight.1'],
    spring: ['blossom.0', 'blossom.1', 'flower.0', 'flower.1', 'field.0', 'rain.0', 'cat.1', 'window.1', 'food.1', 'mountains.0', 'balloon.0'],
    summer: ['beach.0', 'beach.1', 'sunset.0', 'sea.0', 'lake.0', 'forest.0', 'field.0', 'balloon.0', 'food.1', 'cake.1', 'sunset.1'],
    autumn: ['autumn.0', 'autumn.1', 'mountains.2', 'lake.1', 'sunset.0', 'coffee.1', 'cat.0', 'dunes.0', 'citynight.0', 'field.1', 'forest.1', 'mountains.1'],
  };
  const season = (m) => (m === 12 || m <= 2 ? 'winter' : m <= 5 ? 'spring' : m <= 8 ? 'summer' : 'autumn');

  // photos.css swaps in the larger copies under .near; mark sections shortly before they scroll in.
  (function markNear() {
    const secs = document.querySelectorAll('main > section, .hero');
    if (!('IntersectionObserver' in window)) {
      secs.forEach((el) => el.classList.add('near'));
      return;
    }
    const io = new IntersectionObserver(
      (entries) =>
        entries.forEach((e) => {
          if (e.isIntersecting) {
            e.target.classList.add('near');
            io.unobserve(e.target);
          }
        }),
      { rootMargin: '120% 0px 120% 0px' }
    );
    secs.forEach((el) => io.observe(el));
  })();
  const sceneClass = (id) => 's-' + id.replace('.', '-');

  /* ------------------------------------------------------------------ calendar content */
  const monthCache = new Map();
  function monthData(y, m) {
    const key = y * 100 + m;
    if (monthCache.has(key)) return monthCache.get(key);
    const r = mulberry32(seedOf(y, m, 77));
    const days = new Date(y, m, 0).getDate();
    const pool = POOLS[season(m)];
    const out = [null];
    let prev = null;
    for (let d = 1; d <= days; d++) {
      if (isFuture(y, m, d)) {
        out.push(null);
        prev = null;
        continue;
      }
      const dow = (new Date(y, m - 1, d).getDay() + 6) % 7;
      const chance = 0.44 + (dow >= 5 ? 0.26 : 0) + (prev ? 0.1 : 0);
      if (r() > chance) {
        out.push(null);
        prev = null;
        continue;
      }
      const scene = prev && r() < 0.36 ? prev : pool[Math.floor(r() * pool.length)];
      const count = 1 + Math.floor(Math.pow(r(), 2.4) * 16);
      out.push({ scene, count, video: r() < 0.07 });
      prev = scene;
    }
    monthCache.set(key, out);
    return out;
  }

  function monthSpread(y, m) {
    const md = monthData(y, m);
    const first = (new Date(y, m - 1, 1).getDay() + 6) % 7;
    const days = md.length - 1;
    let cells = '';
    for (let i = 0; i < 42; i++) {
      const d = i - first + 1;
      if (d < 1 || d > days) {
        cells += '<i></i>';
        continue;
      }
      const info = md[d];
      const c = [];
      if (i % 7 >= 5) c.push('we');
      if (info) c.push('ph', sceneClass(info.scene));
      if (y === TODAY.y && m === TODAY.m && d === TODAY.d) c.push('today');
      cells += `<i${c.length ? ` class="${c.join(' ')}"` : ''}><b>${d}</b>${info && info.count > 1 ? `<u>${info.count}</u>` : ''}${info && info.video ? '<s></s>' : ''}</i>`;
    }
    const idx = S.idx.map((n, i) => `<em data-goto="${i + 1}"${i + 1 === m ? ' class="on"' : ''}>${n}</em>`);
    return (
      `<div class="spread" style="--mc:${MONTH_COLORS[m - 1]}">` +
      `<div class="sp-head"><span class="sp-month">${S.months[m - 1]}</span><span class="sp-year">${y}</span>` +
      `<span class="sp-idx"><span>${idx.slice(0, 4).join('')}</span><span>${idx.slice(4).join('')}</span></span>` +
      `<span class="sp-num">${String(m).padStart(2, '0')}</span></div>` +
      `<div class="sp-week">${S.week.map((w) => `<span>${w}</span>`).join('')}</div>` +
      `<div class="sp-grid">${cells}</div></div>`
    );
  }

  const coverSpread = (y, sp) =>
    `<div class="spread cover" style="--sp:${sp[0]};--sp-deep:${sp[1]}"><span class="cover-year">${y}</span><span class="cover-mark">FliPhoto</span></div>`;

  /* ------------------------------------------------------------------ animation helpers */
  const loop = (() => {
    const tasks = new Set();
    let raf = 0,
      last = 0;
    function frame(t) {
      const dt = last ? Math.min(0.05, (t - last) / 1000) : 1 / 60;
      last = t;
      for (const fn of Array.from(tasks)) if (!fn(dt, t)) tasks.delete(fn);
      if (tasks.size) raf = requestAnimationFrame(frame);
      else {
        raf = 0;
        last = 0;
      }
    }
    return {
      add(fn) {
        tasks.add(fn);
        if (!raf) raf = requestAnimationFrame(frame);
      },
    };
  })();

  function springStep(s, target, dt, k, zeta) {
    const c = 2 * zeta * Math.sqrt(k);
    let t = dt;
    while (t > 1e-6) {
      const h = Math.min(t, 1 / 240);
      const a = -k * (s.x - target) - c * s.v;
      s.v += a * h;
      s.x += s.v * h;
      t -= h;
    }
  }

  const hermite = (p0, v0, p1, v1, T, t) => {
    const s = t / T,
      s2 = s * s,
      s3 = s2 * s;
    return (2 * s3 - 3 * s2 + 1) * p0 + (s3 - 2 * s2 + s) * T * v0 + (-2 * s3 + 3 * s2) * p1 + (s3 - s2) * T * v1;
  };

  function velocityOf(samples, windowMs = 90) {
    if (samples.length < 2) return 0;
    const t1 = samples[samples.length - 1][0];
    let i = samples.length - 1;
    while (i > 0 && t1 - samples[i - 1][0] <= windowMs) i--;
    const a = samples[i],
      b = samples[samples.length - 1];
    if (b[0] - a[0] < 8) return 0;
    return (b[1] - a[1]) / ((b[0] - a[0]) / 1000);
  }

  /* ------------------------------------------------------------------ sound (off by default) */
  const Sound = {
    on: false,
    ctx: null,
    buf: {},
    loading: null,
    files: {
      lift1: 'fliphoto-page-lift-1.wav',
      lift2: 'fliphoto-page-lift-2.wav',
      land1: 'fliphoto-page-land-1.wav',
      land2: 'fliphoto-page-land-2.wav',
      trash: 'fliphoto-trash.wav',
    },
    async enable() {
      if (!this.ctx) {
        const AC = window.AudioContext || window.webkitAudioContext;
        if (!AC) return;
        this.ctx = new AC();
      }
      if (this.ctx.state === 'suspended') this.ctx.resume();
      if (!this.loading) {
        this.loading = Promise.all(
          Object.entries(this.files).map(async ([k, f]) => {
            try {
              const res = await fetch(new URL('../sfx/' + f, SCRIPT_URL));
              const ab = await res.arrayBuffer();
              this.buf[k] = await new Promise((ok, no) => this.ctx.decodeAudioData(ab, ok, no));
            } catch (e) {
              /* a missing sound is not worth breaking the page */
            }
          })
        );
      }
      await this.loading;
    },
    play(kind, gain = 1) {
      if (!this.on || !this.ctx) return;
      const pick = kind === 'lift' ? (Math.random() < 0.5 ? 'lift1' : 'lift2') : kind === 'land' ? (gain > 0.6 ? 'land1' : 'land2') : kind;
      const b = this.buf[pick];
      if (!b) return;
      const src = this.ctx.createBufferSource();
      const g = this.ctx.createGain();
      g.gain.value = clamp(gain, 0.15, 1) * 0.9;
      src.buffer = b;
      src.playbackRate.value = 0.96 + Math.random() * 0.08;
      src.connect(g).connect(this.ctx.destination);
      src.start();
    },
  };
  const buzz = (ms, type) => {
    if (type === 'touch' && navigator.vibrate && !reduced()) {
      try {
        navigator.vibrate(ms);
      } catch (e) {}
    }
  };

  /* ------------------------------------------------------------------ the flip book */
  function FlipBook(bookEl, opts) {
    const FOLD = 8,
      SPAN = 180 - 2 * FOLD;
    const press = bookEl.querySelector('.book-press');
    const floor = bookEl.parentNode.querySelector('.book-floor');
    const interactive = !!opts.interactive;
    let year = opts.year,
      spine = opts.spine,
      cur = opts.page;
    let leaves = [],
      peekL,
      peekR,
      baseL,
      baseR,
      castL,
      castR;
    const pressS = { x: 0, v: 0 };
    const rubber = { side: 0, x: 0, v: 0, drag: false };
    let lastLanded = null,
      lastPointerType = 'mouse',
      pending = [];

    const phiOf = (th) => (FOLD + (th * SPAN) / 180) * D2R;
    const thOfPhi = (phi) => clamp(((phi / D2R - FOLD) * 180) / SPAN, 0, 180);

    function build() {
      const sp = [coverSpread(year, spine)];
      for (let m = 1; m <= 12; m++) sp.push(monthSpread(year, m));
      let h =
        `<div class="peek peek-l"><div class="pg pg-l"></div></div><div class="peek peek-r"><div class="pg pg-r"></div></div>` +
        `<div class="half half-l"><div class="pg pg-l">${sp[0]}</div><div class="shade"></div></div>` +
        `<div class="half half-r"><div class="pg pg-r">${sp[12]}</div><div class="shade"></div></div>`;
      for (let k = 0; k < 12; k++) {
        h += `<div class="leaf is-hidden"><div class="face face-front"><div class="pg pg-r">${sp[k]}</div><div class="shade"></div></div><div class="face face-back"><div class="pg pg-l">${sp[k + 1]}</div><div class="shade"></div></div></div>`;
      }
      h += `<div class="cast cast-l"></div><div class="cast cast-r"></div>`;
      press.innerHTML = h;
      press.spreads = sp;
      peekL = press.querySelector('.peek-l .pg');
      peekR = press.querySelector('.peek-r .pg');
      baseL = press.querySelector('.half-l');
      baseR = press.querySelector('.half-r');
      castL = press.querySelector('.cast-l');
      castR = press.querySelector('.cast-r');
      leaves = Array.from(press.querySelectorAll('.leaf')).map((el, k) => ({
        el,
        k,
        shF: el.querySelector('.face-front .shade'),
        shB: el.querySelector('.face-back .shade'),
        th: k < cur ? 180 : 0,
        target: k < cur ? 180 : 0,
        anim: null,
        drag: null,
        z: -1,
        vis: null,
        back: null,
      }));
      updatePeeks();
      refresh();
    }

    function updatePeeks() {
      const sp = press.spreads;
      peekL.parentNode.style.visibility = cur >= 1 ? '' : 'hidden';
      peekR.parentNode.style.visibility = cur <= 11 ? '' : 'hidden';
      if (cur >= 1 && peekL.dataset.s !== String(cur - 1)) {
        peekL.innerHTML = sp[cur - 1];
        peekL.dataset.s = String(cur - 1);
      }
      if (cur <= 11 && peekR.dataset.s !== String(cur + 1)) {
        peekR.innerHTML = sp[cur + 1];
        peekR.dataset.s = String(cur + 1);
      }
    }

    function commit() {
      let c = 0;
      while (c < 12 && leaves[c].target === 180) c++;
      if (c !== cur) {
        cur = c;
        updatePeeks();
        opts.onPage && opts.onPage(cur, year);
      }
    }

    const moving = (L) => !!(L.anim || L.drag || (L === lastLanded && Math.abs(pressS.x) > 0.001));

    function refresh() {
      // which resting leaves can be seen: the top two of each stack
      let r = 0,
        l = 0;
      const show = new Set();
      for (let k = 0; k < 12; k++) {
        const L = leaves[k];
        if (!moving(L) && L.th === 0 && r < 2) {
          show.add(k);
          r++;
        }
      }
      for (let k = 11; k >= 0; k--) {
        const L = leaves[k];
        if (!moving(L) && L.th === 180 && l < 2) {
          show.add(k);
          l++;
        }
      }
      for (const L of leaves) applyLeaf(L, moving(L) || show.has(L.k));
      applyCasts();
    }

    function applyLeaf(L, visible) {
      let th = L.th;
      if (L === lastLanded && !L.anim && !L.drag) th += (L.th >= 90 ? 1 : -1) * pressS.x * 5;
      const a = -FOLD - (th * SPAN) / 180;
      L.el.style.transform = `rotateY(${a.toFixed(3)}deg)`;
      const isMoving = moving(L);
      const back = th > 90;
      const z = isMoving ? (back ? 400 + L.k : 400 - L.k) : back ? 100 + L.k : 200 - L.k;
      if (z !== L.z) {
        L.el.style.zIndex = z;
        L.z = z;
      }
      if (visible !== L.vis) {
        L.el.classList.toggle('is-hidden', !visible);
        L.vis = visible;
      }
      if (back !== L.back) {
        L.el.classList.toggle('is-back', back);
        L.back = back;
      }
      const sh = Math.sin(clamp(th, 0, 180) * D2R);
      const o = (0.36 * sh).toFixed(3);
      if (back) {
        L.shB.style.opacity = o;
        L.shF.style.opacity = '0';
      } else {
        L.shF.style.opacity = o;
        L.shB.style.opacity = '0';
      }
    }

    function applyCasts() {
      let right = null,
        left = null;
      for (const L of leaves) {
        if (!(L.anim || L.drag)) continue;
        if (L.th < 90) {
          if (!right || L.k < right.k) right = L;
        } else if (!left || L.k > left.k) left = L;
      }
      setCast(castR, right, 'right');
      setCast(castL, left, 'left');
    }

    function setCast(el, L, side) {
      if (!L) {
        el.style.opacity = '0';
        return;
      }
      const phi = phiOf(L.th);
      const e = Math.abs(Math.cos(phi)) * 100;
      const s = Math.sin(L.th * D2R);
      const w = 4 + 26 * s;
      const a = (0.32 * s).toFixed(3);
      el.style.opacity = '1';
      el.style.background = `linear-gradient(to ${side}, rgba(0,0,0,${(0.1 * s).toFixed(3)}) 0%, rgba(0,0,0,${a}) ${Math.max(0, e - 1)}%, rgba(0,0,0,0) ${Math.min(100, e + w)}%)`;
    }

    function applyPress() {
      const x = pressS.x;
      press.style.transform = x ? `translate3d(0, ${(x * 0.45).toFixed(3)}cqw, 0) scale(${(1 - x * 0.006).toFixed(4)})` : '';
      if (floor) floor.style.transform = x ? `scale(${(1 + x * 0.035).toFixed(4)}, ${(1 - x * 0.02).toFixed(4)})` : '';
      if (floor) floor.style.opacity = x ? String(clamp(1 + x * 0.18, 0, 1.2)) : '';
    }

    function applyRubber() {
      const lift = rubber.x;
      if (rubber.side === 1) baseR.style.transform = `rotateY(${(-FOLD - lift).toFixed(2)}deg)`;
      else if (rubber.side === -1) baseL.style.transform = `rotateY(${(FOLD + lift).toFixed(2)}deg)`;
      if (!lift && !rubber.drag) {
        baseR.style.transform = '';
        baseL.style.transform = '';
      }
    }

    function tick(dt) {
      let active = false;
      for (const L of leaves) {
        if (L.anim) {
          const A = L.anim;
          A.t += dt;
          if (A.t >= A.T) {
            L.th = A.p1;
            L.anim = null;
            land(L, Math.abs(A.v1));
          } else L.th = clamp(hermite(A.p0, A.v0, A.p1, A.v1, A.T, A.t), 0, 180);
          active = true;
        } else if (L.drag) active = true;
      }
      if (pressS.x !== 0 || pressS.v !== 0) {
        springStep(pressS, 0, dt, 620, 0.38);
        if (Math.abs(pressS.x) < 0.002 && Math.abs(pressS.v) < 0.02) {
          pressS.x = 0;
          pressS.v = 0;
          lastLanded = null;
        }
        applyPress();
        active = true;
      }
      if (!rubber.drag && (rubber.x !== 0 || rubber.v !== 0)) {
        springStep(rubber, 0, dt, 320, 0.86);
        if (Math.abs(rubber.x) < 0.02 && Math.abs(rubber.v) < 0.05) {
          rubber.x = 0;
          rubber.v = 0;
          rubber.side = 0;
        }
        active = true;
      }
      applyRubber();
      refresh();
      return active || rubber.drag;
    }

    function land(L, speed) {
      const intensity = clamp(speed / 420, 0.25, 1);
      lastLanded = L;
      if (!reduced()) pressS.v += 9 * intensity;
      Sound.play('land', intensity);
      buzz(intensity > 0.6 ? 12 : 8, lastPointerType);
    }

    function launch(k, target, w, force) {
      const L = leaves[k];
      if (!L || L.drag) return false;
      if (force) {
        /* the caller has already made the order consistent */
      } else if (target === 180) {
        for (let j = 0; j < k; j++) if (leaves[j].target !== 180) return false;
      } else {
        for (let j = k + 1; j < 12; j++) if (leaves[j].target !== 0) return false;
      }
      L.target = target;
      const d = target - L.th,
        dist = Math.abs(d),
        dir = Math.sign(d) || 1;
      if (reduced() || dist < 0.5) {
        L.th = target;
        L.anim = null;
      } else {
        const toward = Math.max(0, w * dir);
        const T = clamp((1.7 * dist) / (toward + 520), 0.2, 0.4);
        L.anim = { t: 0, T, p0: L.th, v0: w, p1: target, v1: dir * (dist / T) * 0.8 };
      }
      commit();
      refresh();
      loop.add(tick);
      return true;
    }

    const nextForward = () => {
      for (let k = 0; k < 12; k++) if (leaves[k].target === 0 && !leaves[k].drag) return k;
      return -1;
    };
    const nextBackward = () => {
      for (let k = 11; k >= 0; k--) if (leaves[k].target === 180 && !leaves[k].drag) return k;
      return -1;
    };

    function cancelPending() {
      pending.forEach(clearTimeout);
      pending = [];
    }

    function flip(dir) {
      cancelPending();
      if (dir > 0) {
        const k = nextForward();
        if (k < 0) return nudge(1);
        if (leaves[k].th === 0) Sound.play('lift', 0.7);
        launch(k, 180, 300);
      } else {
        const k = nextBackward();
        if (k < 0) return nudge(-1);
        if (leaves[k].th === 180) Sound.play('lift', 0.7);
        launch(k, 0, -300);
      }
    }

    function nudge(side) {
      if (reduced()) return;
      rubber.side = side;
      rubber.v = 120;
      loop.add(tick);
    }

    function goTo(page) {
      page = clamp(page, 0, 12);
      cancelPending();
      if (page === cur) return;
      const ks = [];
      if (page > cur) for (let k = cur; k < page; k++) ks.push([k, 180, 520]);
      else for (let k = cur - 1; k >= page; k--) ks.push([k, 0, -520]);
      if (reduced()) {
        ks.forEach(([k, t, w]) => launch(k, t, w));
        return;
      }
      ks.forEach(([k, t, w], i) => {
        pending.push(
          setTimeout(() => {
            if (i % 2 === 0) Sound.play('lift', 0.45);
            launch(k, t, w);
          }, i * 70)
        );
      });
    }

    function setYear(y, sp) {
      cancelPending();
      year = y;
      spine = sp;
      for (const L of leaves) {
        L.anim = null;
        L.drag = null;
      }
      build();
      opts.onPage && opts.onPage(cur, year);
    }

    /* pointer handling */
    let ptr = null;
    function geom() {
      const r = press.getBoundingClientRect();
      return { spine: r.left + r.width / 2, h: r.width / 2 };
    }

    function grab(k, x, g) {
      const L = leaves[k];
      L.anim = null;
      if (lastLanded === L) {
        lastLanded = null;
        pressS.x = 0;
        pressS.v = 0;
        applyPress();
      }
      const phi0 = phiOf(L.th),
        c0 = Math.cos(phi0);
      const px = x - g.spine;
      let r = g.h;
      const onLeaf = Math.sign(px) === Math.sign(c0) && Math.abs(px) <= Math.abs(c0) * g.h + 24;
      if (onLeaf && Math.abs(c0) > 0.22) r = clamp(Math.abs(px / c0), 0.5 * g.h, g.h);
      if (L.th === 0 || L.th === 180) Sound.play('lift', 0.8);
      L.drag = { r, u0: r * c0, x0: x, samples: [[now(), L.th]] };
      bookEl.classList.add('is-dragging');
      loop.add(tick);
    }

    function flyingAt(x, g) {
      let best = null;
      for (const L of leaves) {
        if (!L.anim) continue;
        const c = Math.cos(phiOf(L.th));
        const px = x - g.spine;
        const edge = c * g.h;
        const inside = c >= 0 ? px >= -12 && px <= edge + 28 : px <= 12 && px >= edge - 28;
        if (inside && (!best || L.z > best.z)) best = L;
      }
      return best;
    }

    function onDown(e) {
      if (!interactive || (e.button !== undefined && e.button !== 0) || ptr) return;
      lastPointerType = e.pointerType || 'mouse';
      cancelPending();
      if (Sound.on && Sound.ctx && Sound.ctx.state === 'suspended') Sound.ctx.resume();
      const g = geom();
      ptr = { id: e.pointerId, x0: e.clientX, y0: e.clientY, t0: now(), mode: 'pending', g, target: e.target };
      if (!reduced()) {
        const L = flyingAt(e.clientX, g);
        if (L) {
          grab(L.k, e.clientX, g);
          ptr.mode = 'leaf';
          ptr.k = L.k;
          try {
            bookEl.setPointerCapture(e.pointerId);
          } catch (err) {}
        }
      }
    }

    function onMove(e) {
      if (!ptr || e.pointerId !== ptr.id) return;
      const dx = e.clientX - ptr.x0,
        dy = e.clientY - ptr.y0;
      if (ptr.mode === 'pending') {
        if (Math.abs(dy) > 10 && Math.abs(dy) > Math.abs(dx)) {
          ptr = null;
          return;
        }
        if (Math.abs(dx) < 6 || Math.abs(dx) < Math.abs(dy)) return;
        if (reduced()) {
          ptr.mode = 'swipe';
          return;
        }
        const k = dx < 0 ? nextForward() : nextBackward();
        try {
          bookEl.setPointerCapture(e.pointerId);
        } catch (err) {}
        if (k < 0) {
          ptr.mode = 'rubber';
          rubber.side = dx < 0 ? 1 : -1;
          rubber.drag = true;
          rubber.x0 = ptr.x0;
          loop.add(tick);
        } else {
          grab(k, ptr.x0, ptr.g);
          ptr.mode = 'leaf';
          ptr.k = k;
        }
      }
      if (ptr.mode === 'leaf') {
        const L = leaves[ptr.k],
          D = L.drag;
        if (!D) return;
        const u = D.u0 + (e.clientX - D.x0);
        const c = clamp(u / D.r, Math.cos(phiOf(180)), Math.cos(phiOf(0)));
        L.th = thOfPhi(Math.acos(c));
        D.samples.push([now(), L.th]);
        if (D.samples.length > 10) D.samples.shift();
        e.preventDefault();
      } else if (ptr.mode === 'rubber') {
        const d = Math.abs(e.clientX - ptr.x0);
        rubber.x = 22 * (1 - Math.exp(-d / (0.8 * ptr.g.h)));
      }
    }

    function onUp(e) {
      if (!ptr || e.pointerId !== ptr.id) return;
      const p = ptr;
      ptr = null;
      bookEl.classList.remove('is-dragging');
      const dx = e.clientX - p.x0;
      if (p.mode === 'pending') {
        if (e.type === 'pointercancel') return;
        if (Math.abs(dx) < 8 && Math.abs(e.clientY - p.y0) < 8) {
          const go = p.target && p.target.closest && p.target.closest('[data-goto]');
          if (go) return goTo(+go.dataset.goto);
          flip(e.clientX >= p.g.spine ? 1 : -1);
        }
        return;
      }
      if (p.mode === 'swipe') {
        if (Math.abs(dx) > 30) flip(dx < 0 ? 1 : -1);
        return;
      }
      if (p.mode === 'rubber') {
        rubber.drag = false;
        loop.add(tick);
        return;
      }
      const L = leaves[p.k],
        D = L.drag;
      if (!D) return;
      D.samples.push([now(), L.th]);
      L.drag = null;
      const w = e.type === 'pointercancel' ? 0 : clamp(velocityOf(D.samples), -2600, 2600);
      const proj = L.th + w * 0.11;
      let target = proj > 90 ? 180 : 0;
      // pages cannot pass through each other: keep the stack order whatever the flick said
      if (target === 0 && leaves.some((M) => M.k > p.k && M.target === 180)) target = 180;
      if (target === 180 && leaves.some((M) => M.k < p.k && M.target === 0)) target = 0;
      launch(p.k, target, w, true);
    }

    function onKey(e) {
      const k = e.key;
      if (k === 'ArrowRight' || k === 'PageDown') flip(1);
      else if (k === 'ArrowLeft' || k === 'PageUp') flip(-1);
      else if (k === 'Home') goTo(0);
      else if (k === 'End') goTo(12);
      else return;
      e.preventDefault();
    }

    if (interactive) {
      bookEl.addEventListener('pointerdown', onDown);
      window.addEventListener('pointermove', onMove, { passive: false });
      window.addEventListener('pointerup', onUp);
      window.addEventListener('pointercancel', onUp);
      bookEl.addEventListener('keydown', onKey);
      bookEl.addEventListener('dragstart', (e) => e.preventDefault());
    }

    build();
    return {
      flip,
      goTo,
      setYear,
      get page() {
        return cur;
      },
      get year() {
        return year;
      },
    };
  }

  /* ------------------------------------------------------------------ hero book */
  function initHero() {
    const hero = document.querySelector('.hero');
    const bookEl = hero && hero.querySelector('.book');
    if (!bookEl) return null;
    const label = hero.querySelector('.book-label');
    const status = hero.querySelector('.book-status');
    const prev = hero.querySelector('[data-act="prev"]');
    const next = hero.querySelector('[data-act="next"]');
    const sound = hero.querySelector('[data-act="sound"]');

    let quiet = false; // the opening riffle should not read out twelve page changes
    function onPage(p, y) {
      if (label) label.innerHTML = `${S.pageLabel(p)}<span class="num">${y}</span>`;
      if (status && !quiet) status.textContent = S.pageStatus(p, y);
      if (prev) prev.disabled = p === 0;
      if (next) next.disabled = p === 12;
      bookEl.setAttribute('aria-label', S.bookAria(y));
    }
    // first visit at the top of the page: the book lands closed, then opens itself to this month
    const riffle = root.classList.contains('intro') && !reduced() && !location.hash && window.scrollY < 40;
    const book = FlipBook(bookEl, { year: DEMO_YEAR, spine: SPINES[1], page: riffle ? 0 : START_PAGE, interactive: true, onPage });
    onPage(book.page, book.year);
    if (riffle) {
      quiet = true;
      let timer = setTimeout(() => {
        timer = 0;
        if (book.page === 0) book.goTo(START_PAGE);
        setTimeout(speak, 1800);
      }, 1050);
      const speak = () => {
        if (!quiet) return;
        quiet = false;
        if (status) status.textContent = S.pageStatus(book.page, book.year);
      };
      const stop = () => {
        speak();
        if (timer) clearTimeout(timer);
        timer = 0;
      };
      bookEl.addEventListener('pointerdown', stop);
      bookEl.addEventListener('keydown', stop);
      prev && prev.addEventListener('click', stop);
      next && next.addEventListener('click', stop);
    }
    prev && prev.addEventListener('click', () => book.flip(-1));
    next && next.addEventListener('click', () => book.flip(1));
    if (sound) {
      sound.addEventListener('click', async () => {
        Sound.on = !Sound.on;
        sound.setAttribute('aria-pressed', String(Sound.on));
        if (Sound.on) {
          await Sound.enable();
          Sound.play('lift', 0.6);
        }
      });
    }
    // keep the blob field centred on the book
    const setTop = () => {
      const r = bookEl.getBoundingClientRect(),
        h = hero.getBoundingClientRect();
      hero.style.setProperty('--book-top', `${r.top - h.top}px`);
    };
    setTop();
    window.addEventListener('resize', setTop);
    if (document.fonts && document.fonts.ready) document.fonts.ready.then(setTop);
    return book;
  }

  /* ------------------------------------------------------------------ mock spreads inside phone frames */
  function initMocks() {
    document.querySelectorAll('[data-mock-spread]').forEach((el) => {
      const [y0, m] = el.dataset.mockSpread.split('-').map(Number);
      const y = y0 || DEMO_YEAR;
      const s = monthSpread(y, m);
      el.innerHTML =
        `<div class="book-floor"></div><div class="book-press" aria-hidden="true"><div class="half half-l"><div class="pg pg-l">${s}</div></div>` +
        `<div class="half half-r"><div class="pg pg-r">${s}</div></div></div>`;
    });
    document.querySelectorAll('[data-year]').forEach((el) => {
      const off = +el.dataset.year || 0;
      el.textContent = String(DEMO_YEAR + off);
    });
  }

  /* ------------------------------------------------------------------ wheel geometry (WheelGeometry defaults) */
  const GEO = { itemX: 0.683, itemR: 1.77, itemStep: 19.7, labelX: 0.25, labelR: 1.74, labelStep: 11.8 };
  const labelOpacity = (ad) => (ad < 1 ? 1 - 0.45 * ad : ad < 2 ? 0.55 - 0.25 * (ad - 1) : Math.max(0, 0.3 - 0.3 * (ad - 2)));
  const smooth = (t) => t * t * (3 - 2 * t);

  /* ------------------------------------------------------------------ shelf: pick a book */
  function initShelf(heroBook) {
    const sec = document.querySelector('.wheel-sec');
    if (!sec) return;
    const stage = sec.querySelector('.wheel-stage');
    const track = sec.querySelector('.wheel-track');
    const swatchBox = sec.querySelector('.swatches');
    const status = sec.querySelector('.wheel-status');
    const books = [
      { label: S.today, title: S.onThisDay, text: true, scene: season(TODAY.m) === 'winter' ? 'snow.0' : 'field.0', spine: 0 },
      { year: TODAY.y, scene: 'autumn.0', spine: 1 },
      { year: TODAY.y - 1, scene: 'citynight.0', spine: 0 },
      { year: TODAY.y - 2, scene: 'beach.0', spine: 3 },
      { year: TODAY.y - 3, scene: 'blossom.0', spine: 2 },
      { year: TODAY.y - 4, scene: 'mountains.1', spine: 4 },
      { year: TODAY.y - 5, scene: 'sunset.0', spine: 5 },
    ];
    const n = books.length;
    const band = (sp) =>
      `<svg viewBox="0 0 100 40" preserveAspectRatio="none" aria-hidden="true"><path d="M0 0H100V30Q52 41 0 35Z" fill="#2b2621"/><path d="M0 35Q52 41 100 30" fill="none" stroke="var(--sp)" stroke-width="2.2" vector-effect="non-scaling-stroke"/></svg>`;

    let html = `<div class="wheel-pointer" aria-hidden="true"></div>`;
    books.forEach((b, i) => {
      const lbl = b.text ? b.label : String(b.year);
      html += `<span class="wl${b.text ? ' is-text' : ''}" aria-hidden="true">${lbl}</span>`;
      html +=
        `<button class="wb" type="button" data-i="${i}" tabindex="-1" aria-label="${b.text ? b.title : S.yearLabel(b.year)}">` +
        `<span class="wb-shadow"></span><span class="wb-board"></span><span class="wb-pages"></span>` +
        `<span class="wb-cover ${sceneClass(b.scene)}"><span class="wb-band">${band()}<span class="wb-title${b.text ? ' is-text' : ''}">${b.text ? b.title : b.year}</span></span></span></button>`;
    });
    stage.insertAdjacentHTML('beforeend', html);
    const labels = Array.from(stage.querySelectorAll('.wl'));
    const btns = Array.from(stage.querySelectorAll('.wb'));
    const blobs = Array.from(stage.querySelectorAll('.blob'));
    const paint = (i) => {
      const sp = SPINES[books[i].spine];
      btns[i].style.setProperty('--sp', sp[0]);
      btns[i].style.setProperty('--sp-deep', sp[1]);
    };
    books.forEach((_, i) => paint(i));

    // spine swatches
    if (swatchBox) {
      swatchBox.innerHTML = SPINES.map(
        (sp, i) => `<button class="swatch" type="button" role="radio" aria-checked="false" aria-label="${S.spines[i]}" style="--sw:${sp[0]}" data-sw="${i}"><i></i></button>`
      ).join('');
    }
    const swatches = swatchBox ? Array.from(swatchBox.querySelectorAll('.swatch')) : [];

    let W = 0,
      H = 0,
      pitch = 1,
      trackTop = 0,
      range = 0,
      bw = 0,
      bh = 0,
      lsz = [];
    const vis = { x: 0, v: 0 };
    let target = 0,
      idle = true,
      overscroll = 0,
      sel = -1,
      dragging = null,
      scrollAnim = null,
      idleTimer = 0;
    const K = 0.3;
    const shaped = (p) => {
      const i = Math.floor(p),
        f = p - i;
      return i + f - (K * Math.sin(2 * Math.PI * f)) / (2 * Math.PI);
    };
    const tracked = () => !reduced();

    function measure() {
      W = stage.clientWidth;
      H = stage.clientHeight;
      // a hidden stage has no size; keep the last good geometry
      pitch = Math.max(1, GEO.itemR * W * Math.sin(GEO.itemStep * D2R));
      bw = 0.41 * W;
      bh = 0.5 * W;
      track.style.height = tracked() ? `${Math.round(H + (n - 1) * pitch)}px` : '';
      trackTop = track.getBoundingClientRect().top + window.scrollY;
      range = (n - 1) * pitch;
      lsz = labels.map((l) => [l.offsetWidth, l.offsetHeight]);
    }

    function pScroll() {
      return clamp((window.scrollY - trackTop) / pitch, 0, n - 1);
    }

    function render(p) {
      if (!Number.isFinite(p)) return;
      const cxI = (GEO.itemX - GEO.itemR) * W,
        cy = 0.5 * H,
        RI = GEO.itemR * W;
      const cxL = (GEO.labelX - GEO.labelR) * W,
        RL = GEO.labelR * W;
      for (let i = 0; i < n; i++) {
        const d = i - p,
          ad = Math.abs(d);
        const b = btns[i],
          l = labels[i];
        if (ad > 3.4) {
          b.style.visibility = 'hidden';
          l.style.visibility = 'hidden';
          continue;
        }
        b.style.visibility = '';
        l.style.visibility = '';
        const th = d * GEO.itemStep * D2R;
        const x = cxI + RI * Math.cos(th),
          y = cy + RI * Math.sin(th);
        const s = 1 + 0.08 * (1 - smooth(clamp(ad, 0, 1)));
        b.style.transform = `translate3d(${(x - bw / 2).toFixed(1)}px, ${(y - bh / 2).toFixed(1)}px, 0) rotate(${(d * GEO.itemStep).toFixed(2)}deg) scale(${s.toFixed(4)})`;
        b.style.zIndex = String(30 - Math.round(ad * 4));
        const tl = d * GEO.labelStep * D2R;
        const lx = cxL + RL * Math.cos(tl),
          ly = cy + RL * Math.sin(tl);
        const [lw, lh] = lsz[i];
        l.style.transform = `translate3d(${(lx - lw / 2).toFixed(1)}px, ${(ly - lh / 2).toFixed(1)}px, 0) rotate(${(d * GEO.labelStep).toFixed(2)}deg)`;
        l.style.opacity = labelOpacity(ad).toFixed(3);
      }
      const drift = -p * 0.05 * W;
      blobs.forEach((bl) => {
        const k = +bl.dataset.drift || 0;
        bl.style.transform = k ? `translate3d(0, ${(drift * k).toFixed(1)}px, 0)` : '';
      });
      const s = clamp(Math.round(p), 0, n - 1);
      if (s !== sel) select(s);
    }

    function select(s) {
      sel = s;
      btns.forEach((b, i) => {
        b.tabIndex = i === s ? 0 : -1;
        const bk = books[i];
        b.setAttribute('aria-label', S.bookButton(bk.text ? bk.title : S.yearLabel(bk.year), i === s));
        if (i === s) b.setAttribute('aria-current', 'true');
        else b.removeAttribute('aria-current');
      });
      swatches.forEach((w, i) => w.setAttribute('aria-checked', String(i === books[s].spine)));
      if (status) status.textContent = books[s].text ? books[s].title : S.yearLabel(books[s].year);
    }

    function tick(dt) {
      const goal = target + overscroll;
      springStep(vis, goal, dt, idle ? 300 : 2400, idle ? 0.82 : 1);
      render(vis.x);
      const done = Math.abs(vis.x - goal) < 0.0005 && Math.abs(vis.v) < 0.002;
      if (done) {
        vis.x = goal;
        vis.v = 0;
        render(vis.x);
      }
      return !done || !!dragging;
    }

    function inTrack() {
      const y = window.scrollY;
      return y >= trackTop - 2 && y <= trackTop + range + 2;
    }

    function onScroll() {
      if (!tracked()) return;
      const p = pScroll();
      target = shaped(p);
      idle = false;
      loop.add(tick);
      clearTimeout(idleTimer);
      if (!scrollAnim && !dragging) idleTimer = setTimeout(onIdle, 140);
    }

    function onIdle() {
      idle = true;
      target = shaped(pScroll());
      loop.add(tick);
      if (scrollAnim || dragging || !inTrack()) return;
      const p = pScroll(),
        r = Math.round(p);
      if (Math.abs(p - r) * pitch > 1) animateScrollTo(trackTop + r * pitch, 0);
      else {
        target = r;
      }
    }

    function animateScrollTo(y, v0) {
      cancelScroll();
      const y0 = window.scrollY,
        dist = y - y0;
      if (Math.abs(dist) < 1) return;
      if (reduced()) {
        window.scrollTo(0, y);
        return;
      }
      const T = clamp((Math.abs(dist) / (Math.abs(v0) + 900)) * 2.2, 0.28, 0.85);
      const A = { t: 0, T, y0, y1: y, v0: clamp(v0, -6000, 6000) };
      scrollAnim = A;
      loop.add((dt) => {
        if (scrollAnim !== A) return false;
        A.t += dt;
        const done = A.t >= A.T;
        const yy = done ? A.y1 : hermite(A.y0, A.v0, A.y1, 0, A.T, A.t);
        window.scrollTo(0, Math.round(yy));
        if (done) {
          scrollAnim = null;
          idle = true;
          target = Math.round(pScroll());
          loop.add(tick);
        }
        return !done;
      });
    }

    function cancelScroll() {
      scrollAnim = null;
    }

    function goToIndex(i, v0 = 0) {
      i = clamp(i, 0, n - 1);
      if (!tracked()) {
        target = i;
        vis.x = i;
        vis.v = 0;
        render(i);
        return;
      }
      animateScrollTo(trackTop + i * pitch, v0);
    }

    // mouse / pen drag: turning the shelf scrolls the page underneath, so the two never disagree
    stage.addEventListener('pointerdown', (e) => {
      if (e.pointerType === 'touch' || e.button !== 0 || !tracked()) return;
      cancelScroll();
      dragging = { id: e.pointerId, y0: e.clientY, s0: window.scrollY, moved: false, samples: [[now(), window.scrollY]] };
    });
    window.addEventListener('pointermove', (e) => {
      if (!dragging || e.pointerId !== dragging.id) return;
      const dy = e.clientY - dragging.y0;
      if (!dragging.moved) {
        if (Math.abs(dy) < 5) return;
        dragging.moved = true;
        stage.classList.add('is-dragging');
        try {
          stage.setPointerCapture(e.pointerId);
        } catch (err) {}
      }
      const want = dragging.s0 - dy;
      const lo = trackTop,
        hi = trackTop + range;
      const y = clamp(want, lo, hi);
      overscroll = ((want - y) / pitch) * 0.3;
      window.scrollTo(0, y);
      dragging.samples.push([now(), want]);
      if (dragging.samples.length > 12) dragging.samples.shift();
      target = shaped(pScroll());
      idle = false;
      loop.add(tick);
      e.preventDefault();
    });
    const endDrag = (e) => {
      if (!dragging || e.pointerId !== dragging.id) return;
      const d = dragging;
      dragging = null;
      stage.classList.remove('is-dragging');
      overscroll = 0;
      if (!d.moved) return;
      d.samples.push([now(), d.samples[d.samples.length - 1][1]]);
      const v = e.type === 'pointercancel' ? 0 : velocityOf(d.samples, 100);
      const natural = window.scrollY + v * 0.3;
      const i = clamp(Math.round((natural - trackTop) / pitch), 0, n - 1);
      goToIndex(i, v);
      suppressClick = true;
      setTimeout(() => (suppressClick = false), 0);
    };
    let suppressClick = false;
    window.addEventListener('pointerup', endDrag);
    window.addEventListener('pointercancel', endDrag);
    ['wheel', 'touchstart', 'keydown'].forEach((ev) => window.addEventListener(ev, () => scrollAnim && cancelScroll(), { passive: true }));

    stage.addEventListener('click', (e) => {
      if (suppressClick) return;
      const b = e.target.closest('.wb');
      if (!b) return;
      const i = +b.dataset.i;
      if (i === sel) openBook(i);
      else goToIndex(i);
    });

    stage.addEventListener('keydown', (e) => {
      const b = e.target.closest('.wb');
      if (!b) return;
      let i = null;
      if (e.key === 'ArrowDown' || e.key === 'ArrowRight') i = sel + 1;
      else if (e.key === 'ArrowUp' || e.key === 'ArrowLeft') i = sel - 1;
      else if (e.key === 'Home') i = 0;
      else if (e.key === 'End') i = n - 1;
      if (i === null) return;
      e.preventDefault();
      i = clamp(i, 0, n - 1);
      goToIndex(i);
      if (!tracked()) select(i);
      btns[i].focus({ preventScroll: true });
    });

    function openBook(i) {
      const b = books[i];
      if (!heroBook || b.text) {
        if (reduced()) return;
        // a small bump: the "on this day" book has no calendar to open here
        vis.v -= 1.2;
        idle = true;
        loop.add(tick);
        return;
      }
      heroBook.setYear(b.year, SPINES[b.spine]);
      const hero = document.getElementById('book');
      if (hero) hero.scrollIntoView({ behavior: reduced() ? 'auto' : 'smooth', block: 'start' });
    }

    swatches.forEach((w) =>
      w.addEventListener('click', () => {
        books[sel].spine = +w.dataset.sw;
        paint(sel);
        select(sel);
      })
    );

    measure();
    vis.x = target = tracked() ? shaped(pScroll()) : 1;
    render(vis.x);
    window.addEventListener('scroll', onScroll, { passive: true });
    if ('onscrollend' in window) window.addEventListener('scrollend', () => !scrollAnim && !dragging && onIdle());
    let rz = 0;
    window.addEventListener('resize', () => {
      cancelAnimationFrame(rz);
      rz = requestAnimationFrame(() => {
        measure();
        if (tracked()) vis.x = target = shaped(pScroll());
        render(vis.x);
      });
    });
    mqReduce.addEventListener &&
      mqReduce.addEventListener('change', () => {
        measure();
        vis.x = target = tracked() ? shaped(pScroll()) : sel;
        render(vis.x);
      });
    if (document.fonts && document.fonts.ready) document.fonts.ready.then(() => (measure(), render(vis.x)));
  }

  /* ------------------------------------------------------------------ night: the photo wheel */
  function initPhotoWheel() {
    const pw = document.querySelector('.pw');
    if (!pw) return;
    const live = document.querySelector('.pw-live');
    const pendingEl = pw.querySelector('.pw-pending');
    const countEl = pw.querySelector('.pw-count');
    const emptyEl = pw.querySelector('.pw-empty');
    const glow = pw.querySelector('.pw-glow');
    const trash = pw.querySelector('.pw-trash');
    const keepIc = pw.querySelector('.pw-keep');
    const detail = pw.querySelector('.pw-detail');
    const detailDate = detail && detail.querySelector('.pw-detail-top b');
    const detailSize = detail && detail.querySelector('.pw-detail-top span');

    const SEED = [
      { date: '8.21', size: '5.1 MB', mb: 5.1, scene: 'sunset.1', o: 'l' },
      { date: '8.22', size: '4.2 MB', mb: 4.2, scene: 'beach.0', o: 'l', grp: 'beach' },
      { date: '8.22', size: '4.4 MB', mb: 4.4, scene: 'beach.0', o: 'l', shift: '38% 50%', star: true, grp: 'beach' },
      { date: '8.22', size: '4.1 MB', mb: 4.1, scene: 'beach.0', o: 'l', shift: '64% 46%', grp: 'beach' },
      { date: '8.22', size: '2.9 MB', mb: 2.9, scene: 'cat.1', o: 'p' },
      { date: '8.23', size: '6.3 MB', mb: 6.3, scene: 'sea.0', o: 'p' },
      { date: '8.23', size: '0:17', mb: 21.4, scene: 'food.1', o: 'l', video: '0:17' },
      { date: '8.24', size: '7.4 MB', mb: 7.4, scene: 'lake.0', o: 'l' },
      { date: '8.24', size: '2.2 MB', mb: 2.2, scene: 'balloon.0', o: 'p' },
      { date: '8.25', size: '5.6 MB', mb: 5.6, scene: 'forest.0', o: 'p' },
    ];
    let items = [];
    let uid = 0;
    const deleted = [];
    const starSvg = `<svg class="star" viewBox="0 0 24 24" aria-hidden="true"><path fill="currentColor" d="M12 2.8l2.8 5.9 6.4.8-4.7 4.4 1.2 6.4L12 17.2l-5.7 3.1 1.2-6.4-4.7-4.4 6.4-.8z"/></svg>`;

    function makeItem(s) {
      const el = document.createElement('button');
      el.type = 'button';
      el.className = `pc ${sceneClass(s.scene)}`;
      el.tabIndex = -1;
      if (s.shift) el.style.backgroundPosition = s.shift;
      if (s.shift) el.style.backgroundSize = '135%';
      el.innerHTML = `${s.star ? starSvg : ''}${s.video ? `<span class="vid">${s.video}</span>` : ''}`;
      el.setAttribute('aria-label', S.photoAria(s));
      const lab = document.createElement('div');
      lab.className = 'pl';
      lab.setAttribute('aria-hidden', 'true');
      lab.innerHTML = `<b>${s.date}</b><span>${s.size}</span>`;
      pw.appendChild(el);
      pw.appendChild(lab);
      return { ...s, id: uid++, el, lab, off: { x: 0, v: 0 }, sw: { x: 0, v: 0 }, fly: null, w: 0, h: 0, lw: 0, lh: 0 };
    }

    function reset() {
      items.forEach((it) => {
        it.el.remove();
        it.lab.remove();
      });
      deleted.length = 0;
      items = SEED.map(makeItem);
      pos.x = 1;
      pos.v = 0;
      goal = 1;
      measure();
      updatePending();
      emptyEl.hidden = true;
      kick();
    }

    let W = 0,
      H = 0,
      pitch = 1;
    const pos = { x: 1, v: 0 };
    let goal = 1,
      glide = null,
      sel = -1,
      ptr = null,
      swipe = null,
      armed = false;
    const zoom = { x: 0, v: 0, target: 0 };

    function boxOf(it) {
      // full-size box is the detail size; the wheel shows it scaled down
      const land = it.o === 'l';
      const wheelW = land ? 0.48 * W : 0.3 * W;
      const wheelH = land ? 0.3 * W : 0.535 * W;
      const maxW = 0.94 * W,
        maxH = 0.6 * H;
      const k = Math.min(maxW / wheelW, maxH / wheelH);
      return { w: wheelW * k, h: wheelH * k, s0: 1 / k };
    }

    function measure() {
      W = pw.clientWidth;
      H = pw.clientHeight;
      pitch = Math.max(1, GEO.itemR * W * Math.sin(GEO.itemStep * D2R));
      items.forEach((it) => {
        const b = boxOf(it);
        it.w = b.w;
        it.h = b.h;
        it.s0 = b.s0;
        it.el.style.width = `${b.w}px`;
        it.el.style.height = `${b.h}px`;
        it.lw = it.lab.offsetWidth;
        it.lh = it.lab.offsetHeight;
      });
    }

    function render() {
      const p = pos.x,
        z = zoom.x;
      const cxI = (GEO.itemX - GEO.itemR) * W,
        cy = 0.5 * H,
        RI = GEO.itemR * W;
      const cxL = (GEO.labelX - GEO.labelR) * W,
        RL = GEO.labelR * W;
      items.forEach((it, i) => {
        const e = i + it.off.x,
          d = e - p,
          ad = Math.abs(d);
        if (ad > 3.2 && !it.fly) {
          it.el.style.visibility = 'hidden';
          it.lab.style.visibility = 'hidden';
          return;
        }
        it.el.style.visibility = '';
        it.lab.style.visibility = '';
        const th = d * GEO.itemStep * D2R;
        let x = cxI + RI * Math.cos(th),
          y = cy + RI * Math.sin(th);
        let rot = d * GEO.itemStep;
        let s = it.s0 * (1 + 0.08 * (1 - smooth(clamp(ad, 0, 1))));
        let op = 1;
        const isSel = i === sel;
        if (isSel && z > 0) {
          const dx = 0.5 * W,
            dy = 0.47 * H;
          x += (dx - x) * z;
          y += (dy - y) * z;
          rot *= 1 - z;
          s += (1 - s) * z;
        } else if (z > 0) op = 1 - z;
        const sx = it.sw.x;
        const tilt = sx > 0 ? (sx / W) * 10 : (sx / W) * 4;
        it.el.style.transform = `translate3d(${(x - it.w / 2 + sx).toFixed(1)}px, ${(y - it.h / 2).toFixed(1)}px, 0) rotate(${(rot + tilt).toFixed(2)}deg) scale(${s.toFixed(4)})`;
        it.el.style.zIndex = String(isSel ? 15 : 10 - Math.round(ad * 2));
        it.el.style.opacity = it.fly ? String(clamp(1 - it.fly.t / it.fly.T, 0, 1)) : op === 1 ? '' : op.toFixed(3);
        const tl = d * GEO.labelStep * D2R;
        const lx = cxL + RL * Math.cos(tl),
          ly = cy + RL * Math.sin(tl);
        it.lab.style.transform = `translate3d(${(lx - it.lw / 2).toFixed(1)}px, ${(ly - it.lh / 2).toFixed(1)}px, 0) rotate(${(d * GEO.labelStep).toFixed(2)}deg)`;
        it.lab.style.opacity = (labelOpacity(ad) * (1 - z) * (it.fly ? 0 : 1)).toFixed(3);
        if (isSel) {
          const q = clamp(sx / (0.22 * W), 0, 1.5);
          it.el.style.setProperty('--red', (Math.min(q, 1) * 0.42).toFixed(3));
          glow.style.opacity = Math.min(1, q).toFixed(3);
          trash.style.opacity = Math.min(1, q * 1.5).toFixed(3);
          trash.style.transform = `scale(${(q >= 1 ? 1.16 : 0.7 + 0.3 * q).toFixed(3)})`;
          const ql = clamp(-sx / (0.1 * W), 0, 1);
          keepIc.style.opacity = ql.toFixed(3);
          keepIc.style.transform = `scale(${(0.7 + 0.3 * ql).toFixed(3)})`;
        } else it.el.style.setProperty('--red', '0');
      });
      if (sel < 0 || !items[sel]) {
        glow.style.opacity = '0';
        trash.style.opacity = '0';
        keepIc.style.opacity = '0';
      }
      if (detail) {
        detail.style.opacity = z.toFixed(3);
        detail.classList.toggle('is-open', zoom.target === 1);
      }
      pw.classList.toggle('is-zoomed', zoom.target === 1);
    }

    function select(s) {
      sel = s;
      items.forEach((it, i) => {
        it.el.tabIndex = -1;
        if (i === s) it.el.setAttribute('aria-current', 'true');
        else it.el.removeAttribute('aria-current');
      });
    }

    function tick(dt) {
      let active = false;
      if (glide) {
        glide.t += dt;
        if (glide.t >= glide.T) {
          pos.x = glide.p1;
          pos.v = 0;
          glide = null;
        } else pos.x = hermite(glide.p0, glide.v0, glide.p1, 0, glide.T, glide.t);
        active = true;
      } else if (!ptr || ptr.mode !== 'wheel') {
        springStep(pos, goal, dt, 320, 0.86);
        if (Math.abs(pos.x - goal) > 0.0005 || Math.abs(pos.v) > 0.002) active = true;
        else {
          pos.x = goal;
          pos.v = 0;
        }
      } else active = true;
      for (const it of items) {
        if (it.off.x !== 0 || it.off.v !== 0) {
          springStep(it.off, 0, dt, 300, 0.9);
          if (Math.abs(it.off.x) < 0.001 && Math.abs(it.off.v) < 0.003) {
            it.off.x = 0;
            it.off.v = 0;
          } else active = true;
        }
        if (it.fly) {
          it.fly.t += dt;
          it.sw.x = hermite(it.fly.x0, it.fly.v0, it.fly.x1, it.fly.v1, it.fly.T, Math.min(it.fly.t, it.fly.T));
          if (it.fly.t >= it.fly.T) {
            const done = it.fly.done;
            it.fly = null;
            done && done();
          }
          active = true;
        } else if (!swipe || swipe.it !== it) {
          if (it.sw.x !== 0 || it.sw.v !== 0) {
            springStep(it.sw, 0, dt, 420, 0.72);
            if (Math.abs(it.sw.x) < 0.3 && Math.abs(it.sw.v) < 2) {
              it.sw.x = 0;
              it.sw.v = 0;
            } else active = true;
          }
        } else active = true;
      }
      if (zoom.x !== zoom.target || zoom.v !== 0) {
        springStep(zoom, zoom.target, dt, 260, 0.9);
        if (Math.abs(zoom.x - zoom.target) < 0.001 && Math.abs(zoom.v) < 0.003) {
          zoom.x = zoom.target;
          zoom.v = 0;
        } else active = true;
      }
      const s = clamp(Math.round(pos.x), 0, Math.max(0, items.length - 1));
      if (s !== sel && items.length) select(s);
      render();
      return active;
    }
    const kick = () => loop.add(tick);

    function glideTo(i, v0 = 0) {
      i = clamp(i, 0, items.length - 1);
      goal = i;
      if (reduced()) {
        pos.x = i;
        pos.v = 0;
        glide = null;
        kick();
        return;
      }
      const dist = Math.abs(i - pos.x);
      glide = { t: 0, T: clamp(dist * 0.16 + 0.18, 0.24, 0.8), p0: pos.x, v0, p1: i };
      kick();
    }

    function announce(t) {
      if (live) live.textContent = t;
    }

    // the first photo of a burst carries the count of what is left of it
    function relabel() {
      const count = {},
        seen = {};
      items.forEach((it) => it.grp && (count[it.grp] = (count[it.grp] || 0) + 1));
      items.forEach((it) => {
        const first = it.grp && !seen[it.grp];
        if (it.grp) seen[it.grp] = true;
        const txt = first && count[it.grp] > 1 ? S.similar(count[it.grp]) : it.size;
        const span = it.lab.lastChild;
        if (span.textContent !== txt) {
          span.textContent = txt;
          it.lw = it.lab.offsetWidth;
        }
      });
    }

    function updatePending(bump) {
      relabel();
      if (!pendingEl) return;
      const n = deleted.length;
      pendingEl.hidden = n === 0;
      if (n) {
        const mb = deleted.reduce((a, d) => a + d.item.mb, 0).toFixed(1);
        countEl.textContent = S.pending(n, mb);
        if (bump && !reduced()) {
          pendingEl.classList.remove('bump');
          void pendingEl.offsetWidth;
          pendingEl.classList.add('bump');
        }
      }
    }

    function removeSelected(v = 0) {
      const i = sel,
        it = items[i];
      if (!it || it.fly) return;
      Sound.play('trash', 0.8);
      const finish = () => {
        const idx = items.indexOf(it);
        if (idx < 0) return;
        items.splice(idx, 1);
        it.el.remove();
        it.lab.remove();
        it.sw.x = 0;
        deleted.push({ item: it, index: idx });
        if (!reduced()) {
          for (let j = idx; j < items.length; j++) {
            items[j].off.x += 1;
          }
        }
        if (idx >= items.length) {
          goal = Math.max(0, items.length - 1);
        } else goal = idx;
        pos.x = Math.min(pos.x, Math.max(0, items.length - 1));
        sel = -1;
        updatePending(true);
        announce(S.announceDelete);
        if (!items.length) emptyEl.hidden = false;
        kick();
      };
      if (reduced()) return finish();
      it.fly = { t: 0, T: 0.26, x0: it.sw.x, v0: Math.max(v, 1400), x1: W * 0.9, v1: 1600, done: finish };
      kick();
    }

    function undo() {
      const d = deleted.pop();
      if (!d) return;
      const it = d.item;
      pw.appendChild(it.el);
      pw.appendChild(it.lab);
      const idx = Math.min(d.index, items.length);
      items.splice(idx, 0, it);
      if (!reduced()) {
        for (let j = idx + 1; j < items.length; j++) items[j].off.x -= 1;
        it.sw.x = W * 0.7;
      } else {
        it.sw.x = 0;
      }
      it.sw.v = 0;
      it.off.x = 0;
      emptyEl.hidden = true;
      measure();
      glideTo(idx);
      updatePending();
      announce(S.announceUndo);
    }

    function keepSelected() {
      announce(S.announceKeep);
      if (sel < items.length - 1) glideTo(sel + 1);
      else kick();
    }

    function setZoom(open) {
      if (open && (!items[sel] || items[sel].fly)) return;
      zoom.target = open ? 1 : 0;
      if (reduced()) zoom.x = zoom.target;
      if (open && detailDate) {
        const it = items[sel];
        detailDate.textContent = S.detailDate(it.date);
        detailSize.textContent = it.video ? `${it.video} · ${it.mb} MB` : it.size;
      }
      kick();
    }

    // pointer
    pw.addEventListener('pointerdown', (e) => {
      if (e.button !== 0 || ptr) return;
      if (e.target.closest('button.pill, .pw-pending')) return;
      const card = e.target.closest('.pc');
      const it = card ? items.find((x) => x.el === card) : null;
      ptr = { id: e.pointerId, x0: e.clientX, y0: e.clientY, mode: 'pending', it, type: e.pointerType, samples: [[now(), 0]], p0: pos.x };
      glide = null;
      goal = pos.x;
    });
    window.addEventListener(
      'pointermove',
      (e) => {
        if (!ptr || e.pointerId !== ptr.id) return;
        const dx = e.clientX - ptr.x0,
          dy = e.clientY - ptr.y0;
        if (ptr.mode === 'pending') {
          if (Math.abs(dx) < 6 && Math.abs(dy) < 6) return;
          if (zoom.target === 1) {
            ptr.mode = 'none';
            return;
          }
          if (Math.abs(dx) > Math.abs(dy) && ptr.it && items.indexOf(ptr.it) === sel && !ptr.it.fly) {
            ptr.mode = 'swipe';
            swipe = { it: ptr.it };
            armed = false;
          } else if (ptr.type !== 'touch' && Math.abs(dy) >= Math.abs(dx)) {
            ptr.mode = 'wheel';
          } else {
            ptr = null;
            goal = Math.round(pos.x);
            kick();
            return;
          }
          try {
            pw.setPointerCapture(e.pointerId);
          } catch (err) {}
          // keep the touch-down point as the origin so the card stays under the finger
          ptr.p0 = pos.x;
          ptr.samples = [[now(), ptr.mode === 'wheel' ? pos.x : dx]];
        }
        if (ptr.mode === 'swipe') {
          const raw = e.clientX - ptr.x0;
          const x = raw > 0 ? raw : Math.max(-0.16 * W, raw * 0.55);
          swipe.it.sw.x = x;
          swipe.it.sw.v = 0;
          ptr.samples.push([now(), raw]);
          if (ptr.samples.length > 10) ptr.samples.shift();
          const over = raw > 0.22 * W;
          if (over !== armed) {
            armed = over;
            if (over) buzz(10, ptr.type);
          }
          kick();
          e.preventDefault();
        } else if (ptr.mode === 'wheel') {
          const raw = ptr.p0 - (e.clientY - ptr.y0) / pitch;
          const lo = 0,
            hi = Math.max(0, items.length - 1);
          pos.x = raw < lo ? lo - (lo - raw) * 0.35 : raw > hi ? hi + (raw - hi) * 0.35 : raw;
          pos.v = 0;
          ptr.samples.push([now(), pos.x]);
          if (ptr.samples.length > 10) ptr.samples.shift();
          kick();
          e.preventDefault();
        }
      },
      { passive: false }
    );
    const up = (e) => {
      if (!ptr || e.pointerId !== ptr.id) return;
      const p = ptr;
      ptr = null;
      if (p.mode !== 'wheel') {
        goal = clamp(Math.round(pos.x), 0, Math.max(0, items.length - 1));
        kick();
      }
      if (p.mode === 'pending') {
        if (e.type === 'pointercancel') return;
        if (zoom.target === 1) {
          if (!e.target.closest('.pw-detail-bar')) setZoom(false);
          return;
        }
        if (p.it) {
          const i = items.indexOf(p.it);
          if (i === sel) setZoom(true);
          else if (i >= 0) glideTo(i);
        }
        return;
      }
      if (p.mode === 'swipe') {
        const it = swipe.it;
        swipe = null;
        p.samples.push([now(), p.samples[p.samples.length - 1][1]]);
        const v = e.type === 'pointercancel' ? 0 : velocityOf(p.samples);
        const raw = p.samples[p.samples.length - 1][1];
        if (raw > 0.22 * W || (v > 900 && raw > 0.05 * W)) removeSelected(v);
        else if (raw < -0.1 * W || (v < -700 && raw < -0.03 * W)) {
          it.sw.v = 0;
          keepSelected();
          kick();
        } else kick();
        return;
      }
      if (p.mode === 'wheel') {
        p.samples.push([now(), pos.x]);
        const v = e.type === 'pointercancel' ? 0 : velocityOf(p.samples);
        const natural = pos.x + v * 0.3;
        glideTo(Math.round(natural), clamp(v, -30, 30));
      }
    };
    window.addEventListener('pointerup', up);
    window.addEventListener('pointercancel', up);
    pw.addEventListener('dragstart', (e) => e.preventDefault());

    pw.addEventListener('click', (e) => {
      const act = e.target.closest('[data-act]');
      if (!act) return;
      const a = act.dataset.act;
      if (a === 'delete') {
        if (zoom.target === 1) setZoom(false);
        removeSelected(0);
      } else if (a === 'keep') {
        if (zoom.target === 1) setZoom(false);
        keepSelected();
      } else if (a === 'undo') undo();
      else if (a === 'reset') reset();
      else if (a === 'close') setZoom(false);
    });

    pw.addEventListener('keydown', (e) => {
      if (e.target.closest('button.pill')) return;
      const k = e.key;
      if (k === 'ArrowDown') glideTo(sel + 1);
      else if (k === 'ArrowUp') glideTo(sel - 1);
      else if (k === 'Delete' || k === 'Backspace') removeSelected(0);
      else if (k === 'ArrowRight') removeSelected(0);
      else if (k === 'ArrowLeft') keepSelected();
      else if (k === 'Enter' || k === ' ') setZoom(zoom.target !== 1);
      else if (k === 'Escape') setZoom(false);
      else if ((k === 'z' || k === 'Z') && (e.metaKey || e.ctrlKey)) undo();
      else return;
      e.preventDefault();
    });

    reset();
    let rz = 0;
    window.addEventListener('resize', () => {
      cancelAnimationFrame(rz);
      rz = requestAnimationFrame(() => {
        measure();
        kick();
      });
    });
    if (document.fonts && document.fonts.ready) document.fonts.ready.then(() => (measure(), kick()));
  }

  /* ------------------------------------------------------------------ copy button for the build commands */
  function initCopy() {
    document.querySelectorAll('[data-copy]').forEach((btn) => {
      const src = document.getElementById(btn.dataset.copy);
      if (!src || !navigator.clipboard) {
        btn.hidden = true;
        return;
      }
      const label = btn.textContent;
      btn.addEventListener('click', async () => {
        const text = src.textContent
          .split('\n')
          .map((l) => l.replace(/^\$\s?/, ''))
          .join('\n')
          .trim();
        try {
          await navigator.clipboard.writeText(text);
          btn.textContent = btn.dataset.done || label;
          setTimeout(() => (btn.textContent = label), 1600);
        } catch (e) {}
      });
    });
  }

  /* ------------------------------------------------------------------ scroll story
     Copy blocks rise in once as they arrive; the hero, the phones, the black section's
     edges and the privacy copy are tied to the scroll position itself. Nothing here runs
     with reduced motion, and every effect ends in the plain static layout. */
  function initMotion() {
    if (reduced()) {
      root.classList.remove('motion', 'intro');
      return;
    }
    root.classList.add('motion');
    setTimeout(() => root.classList.remove('intro'), 2800);

    /* one-shot reveals */
    const groups = [
      ...document.querySelectorAll('main > section:not(.hero) .chapter-copy'),
      ...document.querySelectorAll('.toc, .dl-more'),
    ];
    const items = [];
    groups.forEach((g) =>
      Array.from(g.children).forEach((el, i) => {
        el.setAttribute('data-rv', '');
        el.style.setProperty('--i', Math.min(i, 5));
        items.push(el);
      })
    );
    document.querySelectorAll('.colophon').forEach((el) => {
      el.setAttribute('data-rv', '');
      items.push(el);
    });
    document.querySelectorAll('.more-row .shot figcaption').forEach((el, i) => {
      el.setAttribute('data-rv', '');
      el.style.setProperty('--i', i);
      items.push(el);
    });
    const io = new IntersectionObserver(
      (entries) =>
        entries.forEach((e) => {
          if (!e.isIntersecting) return;
          e.target.classList.add('in');
          io.unobserve(e.target);
        }),
      { rootMargin: '0px 0px -8% 0px' }
    );
    items.forEach((el) => io.observe(el));

    /* scrubbed scenes: read every rect first, then write */
    const ease = (t) => 1 - Math.pow(1 - t, 3);
    const smooth = (t) => t * t * (3 - 2 * t);
    const scenes = [];
    const hero = document.querySelector('.hero');
    const bookWrap = hero && hero.querySelector('.book-wrap');
    const heroCopy = hero && hero.querySelector('.hero-copy');
    if (bookWrap) {
      scenes.push({
        el: hero,
        run(r) {
          const p = clamp(-r.top / (r.height * 0.75), 0, 1);
          bookWrap.style.transform = p ? `translate3d(0, ${(p * 6).toFixed(2)}%, 0) scale(${(1 - 0.1 * p).toFixed(4)})` : '';
          bookWrap.style.opacity = p ? (1 - 0.55 * p).toFixed(3) : '';
          heroCopy.style.transform = p ? `translate3d(0, ${(p * 90).toFixed(1)}px, 0)` : '';
          heroCopy.style.opacity = p ? clamp(1 - 1.6 * p, 0, 1).toFixed(3) : '';
          bookWrap.style.willChange = p > 0 && p < 1 ? 'transform, opacity' : '';
        },
      });
    }
    // phones rise and settle into place; in the row of three each one trails the last
    document.querySelectorAll('.shot').forEach((shot) => {
      const phone = shot.querySelector('.phone');
      if (!phone) return;
      const row = shot.closest('.more-row');
      const lag = row ? Array.prototype.indexOf.call(row.children, shot) * 0.07 : 0;
      scenes.push({
        el: shot,
        run(r, vh) {
          const t = ease(clamp((vh * (1 - lag) - r.top) / (vh * 0.62), 0, 1));
          phone.style.transform = t < 1 ? `translate3d(0, ${((1 - t) * 110).toFixed(1)}px, 0) scale(${(0.86 + 0.14 * t).toFixed(4)})` : '';
          phone.style.opacity = t < 1 ? Math.min(1, t * 1.8).toFixed(3) : '';
          // a layer only while it is moving on screen
          phone.style.willChange = t > 0 && t < 1 ? 'transform, opacity' : '';
        },
      });
    });
    // the black section arrives as an inset card and opens to the full width, then closes again
    const night = document.querySelector('.night');
    if (night) {
      scenes.push({
        el: night,
        run(r, vh, vw) {
          const t = smooth(Math.min(clamp((vh - r.top) / (vh * 0.8), 0, 1), clamp(r.bottom / (vh * 0.8), 0, 1)));
          const ix = (1 - t) * Math.min(vw * 0.05, 64);
          night.style.clipPath = t < 1 ? `inset(0 ${ix.toFixed(1)}px round ${((1 - t) * 44).toFixed(1)}px)` : '';
        },
      });
    }
    // privacy copy lights up a sentence at a time as it passes the middle of the screen
    const priv = document.querySelector('.privacy-sec .chapter-copy');
    if (priv) {
      const parts = [];
      priv.querySelectorAll('p').forEach((p) => {
        if (p.children.length) return;
        // split after each clause mark, keeping the mark (no lookbehind: older Safari can't parse it)
        const raw = p.textContent.split(LANG === 'zh' ? /([。，；！？])/ : /([.,;!?])\s+/);
        const bits = [];
        for (let i = 0; i < raw.length; i += 2) if ((raw[i] + (raw[i + 1] || '')).trim()) bits.push(raw[i] + (raw[i + 1] || ''));
        if (!bits.length) return;
        p.textContent = '';
        bits.forEach((b, i) => {
          const s = document.createElement('span');
          s.className = 'lit';
          s.textContent = b + (LANG === 'en' && i < bits.length - 1 ? ' ' : '');
          p.appendChild(s);
          parts.push(s);
        });
      });
      if (parts.length) {
        let last = -1;
        scenes.push({
          el: priv,
          run(r, vh) {
            const a = vh * 0.82,
              b = vh * 0.5 - r.height;
            const p = clamp((a - r.top) / (a - b), 0, 1);
            const key = Math.round(p * 400);
            if (key === last) return;
            last = key;
            const n = parts.length;
            parts.forEach((s, k) => {
              const v = clamp(p * (n + 1.5) - k, 0, 1);
              s.style.setProperty('--lit', v.toFixed(3));
            });
          },
        });
      }
    }

    let raf = 0;
    function frame() {
      raf = 0;
      const vh = window.innerHeight,
        vw = window.innerWidth;
      const rects = scenes.map((s) => s.el.getBoundingClientRect());
      scenes.forEach((s, i) => {
        const r = rects[i];
        // far away scenes keep whatever end state they were last given
        if (r.bottom < -vh || r.top > vh * 2) {
          if (s.parked) return;
          s.parked = true;
        } else s.parked = false;
        s.run(r, vh, vw);
      });
    }
    const request = () => raf || (raf = requestAnimationFrame(frame));
    window.addEventListener('scroll', request, { passive: true });
    window.addEventListener('resize', request);
    frame();

    mqReduce.addEventListener &&
      mqReduce.addEventListener('change', () => {
        if (!reduced()) return;
        window.removeEventListener('scroll', request);
        window.removeEventListener('resize', request);
        root.classList.remove('motion', 'intro');
        items.forEach((el) => el.classList.add('in'));
        scenes.forEach((s) => s.run({ top: -1e6, bottom: 1e6, height: 1, left: 0 }, 1, 1));
        if (bookWrap) ['transform', 'opacity'].forEach((k) => ((bookWrap.style[k] = ''), (heroCopy.style[k] = '')));
      });
  }

  function start() {
    initMocks();
    const hero = initHero();
    initShelf(hero);
    initPhotoWheel();
    initCopy();
    initMotion();
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start);
  else start();
})();
