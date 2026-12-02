// vanta-vehiclekeys page: the key fob and the lockpicking skill check. Only the server decides results;
// the skill check just reports whether the player hit the zones.
(() => {
    const IN_GAME = typeof GetParentResourceName === 'function';
    const $ = (id) => document.getElementById(id);
    const post = (name, data) => IN_GAME
        ? fetch(`https://${GetParentResourceName()}/${name}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(data || {}) }).then((r) => r.json()).catch(() => ({}))
        : Promise.resolve(console.log('[preview]', name, data));

    const ICONS = {
        key: '<circle cx="7.5" cy="15.5" r="4.5"/><path d="m10.7 12.3 9.8-9.8M17 6l3 3M15 8l2 2"/>',
        lock: '<rect x="4" y="11" width="16" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
        unlock: '<rect x="4" y="11" width="16" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 7.8-1.3"/>',
        trunk: '<path d="M3 14h18v5H3z"/><path d="M5 14 7 7h10l2 7"/><path d="M10 17h4"/>',
        engine: '<path d="M7 7h6l2 2h3v3h2v4h-2v3h-5l-2-2H7v-3H4v-4h3Z"/>',
    };
    const svg = (n) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">${ICONS[n]}</svg>`;
    $('fobIcon').innerHTML = svg('key');
    document.querySelectorAll('[data-icon]').forEach((el) => { el.innerHTML = svg(el.dataset.icon); });

    // ── key fob ───────────────────────────────────────────────────────────────
    function closeFob() {
        $('fob').classList.add('is-hidden');
        post('fob', { action: 'close' });
    }
    document.addEventListener('click', (e) => {
        const b = e.target.closest('[data-fob]');
        if (!b) return;
        const action = b.dataset.fob;
        if (action === 'close') return closeFob();
        post('fob', { action });
    });

    // ── skill check ───────────────────────────────────────────────────────────
    // Each round a zone appears and the line sweeps back and forth; hit the key while it's inside.
    const LEVELS = { easy: { rounds: 2, zone: 22, speed: 0.9 }, medium: { rounds: 3, zone: 16, speed: 1.15 }, hard: { rounds: 4, zone: 11, speed: 1.45 } };
    let skill = null;

    function newRound() {
        const s = skill;
        s.zoneStart = 15 + Math.random() * (80 - s.level.zone);
        $('skillZone').style.left = `${s.zoneStart}%`;
        $('skillZone').style.width = `${s.level.zone}%`;
        $('skillCount').textContent = `${s.done + 1} / ${s.level.rounds}`;
        $('skill').classList.remove('is-hit', 'is-miss');
    }

    function tick(t) {
        if (!skill) return;
        if (skill.last == null) skill.last = t;
        const dt = (t - skill.last) / 1000;
        skill.last = t;
        skill.pos += skill.dir * skill.level.speed * 100 * dt;
        if (skill.pos >= 100) { skill.pos = 100; skill.dir = -1; }
        if (skill.pos <= 0) { skill.pos = 0; skill.dir = 1; }
        $('skillNeedle').style.left = `${skill.pos}%`;
        skill.frame = requestAnimationFrame(tick);
    }

    function startSkill(difficulty) {
        const level = LEVELS[difficulty] || LEVELS.medium;
        skill = { level, done: 0, pos: 0, dir: 1, last: null, locked: false };
        newRound();
        $('skill').classList.remove('is-hidden');
        skill.frame = requestAnimationFrame(tick);
    }

    function endSkill(success) {
        if (!skill) return;
        cancelAnimationFrame(skill.frame);
        skill = null;
        setTimeout(() => $('skill').classList.add('is-hidden'), 250);
        post('skillDone', { success });
    }

    function press() {
        const s = skill;
        if (!s || s.locked) return;
        const hit = s.pos >= s.zoneStart && s.pos <= s.zoneStart + s.level.zone;
        $('skill').classList.add(hit ? 'is-hit' : 'is-miss');
        if (!hit) { s.locked = true; return setTimeout(() => endSkill(false), 300); }
        s.done += 1;
        if (s.done >= s.level.rounds) { s.locked = true; return setTimeout(() => endSkill(true), 300); }
        s.locked = true;
        setTimeout(() => { if (skill === s) { s.locked = false; newRound(); } }, 300);
    }

    window.addEventListener('keydown', (e) => {
        if (skill) {
            if (e.key === 'Escape') { e.preventDefault(); return endSkill(false); }
            if (e.key === 'e' || e.key === 'E' || e.key === ' ') { e.preventDefault(); if (!e.repeat) press(); }
            return;
        }
        if (e.key === 'Escape' && !$('fob').classList.contains('is-hidden')) closeFob();
    });

    window.addEventListener('message', (e) => {
        const d = e.data || {};
        if (d.action === 'fob') $('fob').classList.toggle('is-hidden', !d.open);
        if (d.action === 'skill') startSkill(d.difficulty);
    });

    if (IN_GAME) {
        post('vantaAccent').then((d) => { if (d && /^#[0-9a-f]{3,8}$/i.test(d.accent || '')) document.documentElement.style.setProperty('--v-accent', d.accent); });
    } else {
        document.body.style.background = 'radial-gradient(ellipse at 60% 40%, #64748b, #1e293b 60%, #0f172a)';
        $('fob').classList.remove('is-hidden');
        startSkill(location.search.includes('easy') ? 'easy' : 'medium');
    }
})();
