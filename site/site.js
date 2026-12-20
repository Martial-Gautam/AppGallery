document.documentElement.classList.add('js');

addEventListener('DOMContentLoaded', () => {
  // The hero's leader runs from the offline notice on one elevation to its detail bubble.
  const el = document.querySelector('.elevations');
  const svg = el.querySelector('.leader');
  const path = svg.querySelector('path');
  const from = el.querySelectorAll('.el img')[2];
  const bubble = document.querySelector('.hero .bubble');
  const detail = document.querySelector('.hero .detail');
  const place = () => {
    const box = el.getBoundingClientRect();
    if (matchMedia('(max-width: 900px)').matches) { detail.style.left = detail.style.top = ''; return; }
    if (!box.width) return;
    const f = from.getBoundingClientRect();
    const cols = el.querySelectorAll('.el');
    const last = cols[3].getBoundingClientRect();
    const field = detail.offsetParent.getBoundingClientRect();
    detail.style.left = `${last.left - field.left + (last.width - detail.offsetWidth) / 2}px`;
    detail.style.top = `${f.top - field.top + f.height * 0.5}px`;
    const b = bubble.getBoundingClientRect();
    svg.setAttribute('viewBox', `0 0 ${box.width} ${box.height}`);
    const x1 = f.left - box.left + f.width * 0.86, y1 = f.top - box.top + f.height * 0.43;
    const r = b.width / 2, cx = b.left - box.left + r, cy = b.top - box.top + r;
    const a = Math.atan2(cy - y1, cx - x1);
    path.setAttribute('d', `M${x1} ${y1} L${cx - Math.cos(a) * r} ${cy - Math.sin(a) * r}`);
    if (!svg.querySelector('circle')) svg.insertAdjacentHTML('beforeend', '<circle r="3.5"/>');
    const dot = svg.querySelector('circle');
    dot.setAttribute('cx', x1); dot.setAttribute('cy', y1);
  };
  svg.removeAttribute('preserveAspectRatio');
  if (from.complete) place(); else from.addEventListener('load', place);
  new ResizeObserver(place).observe(el);

  // A-501: leaders run from the screen's right edge, over the sheets, into the top of each one it opens.
  const plan = document.querySelector('.plan');
  const lines = plan.querySelector('.leaders');
  const route = () => {
    const box = plan.getBoundingClientRect();
    if (getComputedStyle(lines).display === 'none') return;
    lines.setAttribute('viewBox', `0 0 ${box.width} ${box.height}`);
    const p = plan.querySelector('.parent img').getBoundingClientRect();
    const below = plan.querySelector('.child img').getBoundingClientRect().top > p.bottom;
    // Side by side: out of the screen's right edge and over the sheets. Stacked: down from its foot.
    const x0 = below ? p.left - box.left + p.width / 2 : p.right - box.left;
    const y0 = below ? p.bottom - box.top : p.top - box.top + p.height * 0.22;
    lines.querySelectorAll('circle').forEach((c) => c.remove());
    [...plan.querySelectorAll('.child img')].forEach((img, i) => {
      const c = img.getBoundingClientRect();
      const x1 = c.left - box.left + c.width / 2, y1 = c.top - box.top;
      const lift = below ? (y0 + y1) / 2 : y1 - 36 - i * 30, s = Math.sign(x1 - x0) * 24;
      lines.children[i].setAttribute('d', below
        ? `M${x0} ${y0} L ${x0} ${lift - 24} Q ${x0} ${lift} ${x0 + s} ${lift} L ${x1 - s} ${lift} Q ${x1} ${lift} ${x1} ${lift + 24} L ${x1} ${y1 - 6}`
        : `M${x0} ${y0} C ${x0 + 90} ${y0}, ${x0 + 40} ${lift}, ${x0 + 160} ${lift} L ${x1 - 24} ${lift} Q ${x1} ${lift} ${x1} ${lift + 24} L ${x1} ${y1 - 6}`);
      lines.insertAdjacentHTML('beforeend', `<circle r="3.5" cx="${x1}" cy="${y1 - 6}"/>`);
    });
    lines.insertAdjacentHTML('beforeend', `<circle r="3.5" cx="${x0}" cy="${y0}"/>`);
  };
  new ResizeObserver(route).observe(plan);
  plan.querySelectorAll('img').forEach((i) => i.addEventListener('load', route));

  const io = new IntersectionObserver((es) => es.forEach((e) => {
    if (e.isIntersecting) { e.target.classList.add('drawn'); io.unobserve(e.target); }
  }), { threshold: 0.35 });
  document.querySelectorAll('[data-draw]').forEach((d) => io.observe(d));

  // A-301: one screen across its states.
  const states = {
    // Only the states this app draws differently; the rest repeat Full.
    'patients-patients-id': ['full', 'empty', 'loading', 'error', 'offline'],
    'dashboard-dashboard': ['full', 'empty', 'offline'],
    'patients-patients': ['full', 'empty', 'offline'],
  };
  const label = { full: 'Full', empty: 'Empty', loading: 'Loading', error: 'Error', offline: 'Offline', 'signed-out': 'Signed out' };
  const strip = document.querySelector('[data-strip]');
  const tabs = [...document.querySelectorAll('.index [role=tab]')];
  const show = (tab) => {
    tabs.forEach((t) => { t.setAttribute('aria-selected', t === tab); t.tabIndex = t === tab ? 0 : -1; });
    tab.classList.add('walked');
    const key = tab.dataset.screen, name = tab.textContent.trim();
    strip.classList.add('swap');
    setTimeout(() => {
      [...strip.children].forEach((fig, i) => {
        const s = states[key][i];
        fig.hidden = !s;
        if (!s) return;
        const img = fig.querySelector('img');
        img.src = `shots/${key}-${s}.webp`;
        img.alt = `${name}, ${label[s].toLowerCase()}`;
        fig.querySelector('figcaption').textContent = label[s];
      });
      requestAnimationFrame(() => strip.classList.remove('swap'));
    }, matchMedia('(prefers-reduced-motion: reduce)').matches ? 0 : 220);
  };
  tabs.forEach((t, i) => {
    t.tabIndex = i ? -1 : 0;
    t.addEventListener('click', () => show(t));
    t.addEventListener('keydown', (e) => {
      const d = { ArrowDown: 1, ArrowRight: 1, ArrowUp: -1, ArrowLeft: -1 }[e.key];
      if (!d) return;
      e.preventDefault();
      const next = tabs[(i + d + tabs.length) % tabs.length];
      next.focus(); show(next);
    });
  });

  // Open your repo: hand it to the viewer in the fragment, never a token.
  document.querySelector('[data-repo]').addEventListener('submit', (e) => {
    e.preventDefault();
    const v = e.target.repo.value.trim().replace(/^https?:\/\/github\.com\//, '').replace(/\/$/, '');
    location.href = `app/#repo=${encodeURIComponent(v)}`;
  });

  const copy = document.querySelector('[data-copy]');
  copy.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(copy.previousElementSibling.textContent);
      copy.textContent = 'Copied';
    } catch {
      copy.textContent = 'Select and copy';
    }
    setTimeout(() => { copy.textContent = 'Copy'; }, 2000);
  });
});
