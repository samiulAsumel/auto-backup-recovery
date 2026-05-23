// main.js — Automated Backup & Recovery System — Web UI  v1.0.0
'use strict';

document.addEventListener('DOMContentLoaded', () => {

  // ── Scroll progress bar ──────────────────────────────────────────────────
  const progressBar = document.getElementById('progress-bar');
  if (progressBar) {
    window.addEventListener('scroll', () => {
      const total = document.documentElement.scrollHeight - window.innerHeight;
      progressBar.style.width = total > 0 ? (window.scrollY / total * 100) + '%' : '0%';
    }, { passive: true });
  }

  // ── Header scroll state ──────────────────────────────────────────────────
  const header = document.getElementById('site-header');
  if (header) {
    window.addEventListener('scroll', () => {
      header.classList.toggle('scrolled', window.scrollY > 20);
    }, { passive: true });
  }

  // ── Mobile hamburger ─────────────────────────────────────────────────────
  const hamburger = document.getElementById('hamburger');
  const mobileNav = document.getElementById('mobile-nav-overlay');
  if (hamburger && mobileNav) {
    hamburger.addEventListener('click', () => {
      const open = mobileNav.classList.toggle('open');
      hamburger.setAttribute('aria-expanded', String(open));
      mobileNav.setAttribute('aria-hidden', String(!open));
    });
    mobileNav.querySelectorAll('.mnav-link').forEach(l => {
      l.addEventListener('click', () => {
        mobileNav.classList.remove('open');
        hamburger.setAttribute('aria-expanded', 'false');
        mobileNav.setAttribute('aria-hidden', 'true');
      });
    });
  }

  // ── Copy buttons ─────────────────────────────────────────────────────────
  function copyText(text, btn) {
    navigator.clipboard.writeText(text).then(() => {
      const orig = btn.textContent;
      btn.textContent = 'COPIED';
      setTimeout(() => { btn.textContent = orig; }, 1600);
    }).catch(() => {
      const ta = document.createElement('textarea');
      ta.value = text;
      ta.style.cssText = 'position:fixed;opacity:0;top:0;left:0';
      document.body.appendChild(ta);
      ta.select(); document.execCommand('copy');
      document.body.removeChild(ta);
    });
  }

  document.addEventListener('click', e => {
    const btn = e.target.closest('.copy-btn, .script-code-copy');
    if (!btn) return;
    const targetId = btn.dataset.copy;
    const el = targetId && document.getElementById(targetId);
    if (el) copyText(el.textContent.trim(), btn);
  });

  // ── Hero terminal animation ──────────────────────────────────────────────
  const HERO_LINES = [
    { cls: 'tline-dim',   text: '╔══════════════════════════════════════════════╗' },
    { cls: 'tline-dim',   text: '║  Automated Backup & Recovery System  v1.0.0  ║' },
    { cls: 'tline-dim',   text: '╚══════════════════════════════════════════════╝' },
    { cls: 'tline-cmd',   text: '$ sudo backup_master.sh --verbose' },
    { cls: 'tline-info',  text: '[02:00:01] [MASTER] Backup started on prod-server-01' },
    { cls: 'tline-info',  text: '[02:00:01] [CONFIG] Configuration valid' },
    { cls: 'tline-info',  text: '[02:00:02] [DATABASE] Starting module' },
    { cls: 'tline-plain', text: '[02:00:02] [DATABASE] Dumping MySQL: production' },
    { cls: 'tline-ok',    text: '[02:00:18] [DATABASE] production → mysql_production_2026-05-22_0200.sql.gz (1.2G)' },
    { cls: 'tline-ok',    text: '[02:00:24] [DATABASE] staging → mysql_staging_2026-05-22_0200.sql.gz (284M)' },
    { cls: 'tline-info',  text: '[02:00:25] [FILES] Archiving: /var/www' },
    { cls: 'tline-ok',    text: '[02:00:41] [FILES] /var/www → var_www_2026-05-22_0200.tar.gz (876M)' },
    { cls: 'tline-ok',    text: '[02:00:43] [CONFIGS] system_configs_2026-05-22_0200.tar.gz (14M)' },
    { cls: 'tline-ok',    text: '[02:00:43] [VERIFY] SHA256 checksums: 5 files verified' },
    { cls: 'tline-ok',    text: '[02:00:43] [VERIFY] Archive integrity: 5 archives OK' },
    { cls: 'tline-info',  text: '[02:00:44] [UPLOAD] rsync → backup-server.com:/remote-backup/' },
    { cls: 'tline-ok',    text: '[02:01:22] [UPLOAD] 2.4 GB transferred in 38s' },
    { cls: 'tline-ok',    text: '[02:01:22] [CLEANUP] No backups older than 7 days' },
    { cls: 'tline-ok',    text: '[02:01:23] [NOTIFY] Email dispatched → admin@company.com' },
    { cls: 'tline-ok',    text: '[02:01:23] [MASTER] Backup completed: SUCCESS — 7 modules' },
  ];

  const heroTerm = document.getElementById('hero-term');
  if (heroTerm) {
    let i = 0;
    const delays = [0, 100, 200, 300, 800, 1000, 1300, 1600, 2000, 2400, 2800, 3200, 3700, 4100, 4300, 4600, 4900, 5700, 5900, 6100];
    HERO_LINES.forEach((line, idx) => {
      setTimeout(() => {
        const span = document.createElement('div');
        span.className = line.cls;
        span.textContent = line.text;
        heroTerm.appendChild(span);
        heroTerm.scrollTop = heroTerm.scrollHeight;
      }, delays[idx] || idx * 300);
    });

    // Blinking cursor after last line
    setTimeout(() => {
      const cur = document.createElement('div');
      cur.className = 'tline-cmd';
      cur.innerHTML = '$ <span class="term-cursor"></span>';
      heroTerm.appendChild(cur);
    }, 6500);
  }

  // ── Scripts explorer ─────────────────────────────────────────────────────
  const navList = document.getElementById('script-nav-list');
  const content = document.getElementById('scripts-content');

  function renderScriptNav(filter = '') {
    if (!navList) return;
    navList.innerHTML = '';
    SCRIPTS_DATA
      .filter(s => !filter || s.name.toLowerCase().includes(filter.toLowerCase())
                           || s.description.toLowerCase().includes(filter.toLowerCase()))
      .forEach(script => {
        const li = document.createElement('li');
        const btn = document.createElement('button');
        btn.className = 'script-nav-btn' + (activeScriptId === script.id ? ' active' : '');
        btn.setAttribute('role', 'option');
        btn.setAttribute('aria-selected', String(activeScriptId === script.id));
        btn.dataset.id = script.id;
        btn.innerHTML = `<span class="script-nav-icon">›</span>${script.name}`;
        btn.addEventListener('click', () => {
          activeScriptId = script.id;
          renderScriptNav(document.getElementById('scripts-search')?.value || '');
          renderScriptContent(script.id);
        });
        li.appendChild(btn);
        navList.appendChild(li);
      });
  }

  function badgeHTML(badges) {
    const map = { bash: 'BASH', module: 'MODULE', cron: 'CRON', root: 'ROOT', config: 'CONF' };
    const cls  = { bash: 'badge-bash', module: 'badge-mod', cron: 'badge-cron', root: 'badge-root', config: 'badge-bash' };
    return (badges || []).map(b => `<span class="script-badge ${cls[b] || 'badge-bash'}">${map[b] || b.toUpperCase()}</span>`).join('');
  }

  function renderScriptContent(id) {
    if (!content) return;
    const script = SCRIPTS_DATA.find(s => s.id === id);
    if (!script) return;
    content.innerHTML = `
      <div class="script-header">
        <h3 class="script-title">${script.name}</h3>
        <div class="script-badges">${badgeHTML(script.badges)}</div>
      </div>
      <p class="script-desc">${script.description}</p>
      <div class="script-code-wrap">
        <button class="script-code-copy" data-copy="script-code-${id}" aria-label="Copy script code">COPY</button>
        <pre><code class="language-bash" id="script-code-${id}">${escapeHTML(script.code)}</code></pre>
      </div>`;
    if (window.hljs) {
      content.querySelectorAll('pre code').forEach(el => hljs.highlightElement(el));
    }
  }

  function escapeHTML(str) {
    return str.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  }

  let activeScriptId = SCRIPTS_DATA[0]?.id || '';
  renderScriptNav();
  renderScriptContent(activeScriptId);

  const searchInput = document.getElementById('scripts-search');
  if (searchInput) {
    searchInput.addEventListener('input', e => renderScriptNav(e.target.value));
    document.addEventListener('keydown', e => {
      if ((e.metaKey || e.ctrlKey) && e.key === 'k') {
        e.preventDefault();
        searchInput.focus();
      }
    });
  }

  // ── Database tabs ─────────────────────────────────────────────────────────
  document.querySelectorAll('.db-tab').forEach(tab => {
    tab.addEventListener('click', () => {
      document.querySelectorAll('.db-tab').forEach(t => {
        t.classList.remove('active');
        t.setAttribute('aria-selected', 'false');
      });
      document.querySelectorAll('.db-panel').forEach(p => p.classList.remove('active'));
      tab.classList.add('active');
      tab.setAttribute('aria-selected', 'true');
      const panel = document.getElementById('db-' + tab.dataset.db);
      if (panel) {
        panel.classList.add('active');
        panel.querySelectorAll('pre code').forEach(el => {
          if (window.hljs) hljs.highlightElement(el);
        });
      }
    });
  });

  // Highlight initial tab
  document.querySelectorAll('#db-mysql pre code').forEach(el => {
    if (window.hljs) hljs.highlightElement(el);
  });

  // ── Skills grid ───────────────────────────────────────────────────────────
  const SKILLS = [
    { name: 'Bash Scripting', pct: 95 },
    { name: 'GPG Encryption', pct: 90 },
    { name: 'MySQL / mysqldump', pct: 92 },
    { name: 'PostgreSQL / pg_dump', pct: 88 },
    { name: 'MongoDB / mongodump', pct: 85 },
    { name: 'rsync / SSH', pct: 93 },
    { name: 'AWS S3 / CLI', pct: 87 },
    { name: 'Cron / systemd timer', pct: 95 },
    { name: 'SHA256 Checksums', pct: 98 },
    { name: 'tar / gzip', pct: 97 },
    { name: 'Email (mailx/sendmail)', pct: 88 },
    { name: 'RHEL 9 / Rocky Linux', pct: 94 },
  ];

  const skillsGrid = document.getElementById('skills-grid');
  if (skillsGrid) {
    SKILLS.forEach(skill => {
      const div = document.createElement('div');
      div.className = 'skill-item pre-reveal';
      div.setAttribute('role', 'listitem');
      div.innerHTML = `
        <div class="skill-header">
          <span class="skill-name">${skill.name}</span>
          <span class="skill-pct">${skill.pct}%</span>
        </div>
        <div class="skill-bar-bg">
          <div class="skill-bar-fill" style="--pct:${skill.pct / 100}"></div>
        </div>`;
      skillsGrid.appendChild(div);
    });
  }

  // ── Pipeline ──────────────────────────────────────────────────────────────
  const PIPELINE_STEPS = [
    { num: '01', label: 'Lock' },
    { num: '02', label: 'Create Dir' },
    { num: '03', label: 'Dump DBs' },
    { num: '04', label: 'Files' },
    { num: '05', label: 'Configs' },
    { num: '06', label: 'Verify' },
    { num: '07', label: 'Encrypt' },
    { num: '08', label: 'Upload' },
    { num: '09', label: 'Cleanup' },
    { num: '10', label: 'Notify' },
  ];

  const pipelineTrack = document.getElementById('pipeline-track');
  const pipelineFill  = document.getElementById('pipeline-fill');
  if (pipelineTrack && pipelineFill) {
    PIPELINE_STEPS.forEach(step => {
      const div = document.createElement('div');
      div.className = 'pipeline-step';
      div.setAttribute('role', 'listitem');
      div.innerHTML = `
        <div class="pipeline-node">${step.num}</div>
        <div class="pipeline-label">${step.label}</div>`;
      pipelineTrack.insertBefore(div, pipelineFill);
    });

    // Animate on scroll-into-view
    const pipelineObs = new IntersectionObserver(entries => {
      entries.forEach(entry => {
        if (!entry.isIntersecting) return;
        const nodes = pipelineTrack.querySelectorAll('.pipeline-node');
        nodes.forEach((node, i) => {
          setTimeout(() => node.classList.add('lit'), i * 150);
        });
        setTimeout(() => {
          pipelineFill.style.width = 'calc(100% - 52px)';
        }, 200);
        pipelineObs.unobserve(entry.target);
      });
    }, { threshold: 0.3 });
    pipelineObs.observe(pipelineTrack);
  }

  // ── Scroll-spy: active nav link ──────────────────────────────────────────
  const SPY_IDS = ['quick-install','architecture','scripts','database',
                   'encryption','notifications','pipeline','playground'];
  const navAnchors = document.querySelectorAll('.nav-link');

  const spyObs = new IntersectionObserver(entries => {
    entries.forEach(entry => {
      if (!entry.isIntersecting) return;
      const id = entry.target.id;
      navAnchors.forEach(a => {
        a.classList.toggle('active', a.getAttribute('href') === '#' + id);
      });
    });
  }, { rootMargin: '-45% 0px -50% 0px', threshold: 0 });

  SPY_IDS.forEach(id => {
    const el = document.getElementById(id);
    if (el) spyObs.observe(el);
  });

  // ── Scroll-reveal (pre-reveal → revealed) ────────────────────────────────
  const revealTargets = document.querySelectorAll('.pre-reveal');
  if (revealTargets.length) {
    const revealObs = new IntersectionObserver(entries => {
      entries.forEach(entry => {
        if (!entry.isIntersecting) return;
        entry.target.classList.add('revealed');
        if (entry.target.classList.contains('skill-item')) {
          const fill = entry.target.querySelector('.skill-bar-fill');
          if (fill) {
            const pct = parseFloat(fill.style.getPropertyValue('--pct') || 0);
            fill.style.transform = `scaleX(${pct})`;
          }
        }
        revealObs.unobserve(entry.target);
      });
    }, { threshold: 0.15 });
    revealTargets.forEach(el => revealObs.observe(el));
  }

});
