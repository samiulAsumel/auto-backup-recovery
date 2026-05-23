// playground.js — Backup simulation engine  v1.0.0
'use strict';

(function () {

  const TS = () => {
    const now = new Date();
    const pad = n => String(n).padStart(2, '0');
    return `[${now.getFullYear()}-${pad(now.getMonth()+1)}-${pad(now.getDate())} 02:${pad(Math.floor(Math.random()*10))}:${pad(Math.floor(Math.random()*60))}]`;
  };

  const RAND = (a, b) => (Math.random() * (b - a) + a).toFixed(1);
  const RANDI = (a, b) => Math.floor(Math.random() * (b - a + 1)) + a;
  const SIZE = () => {
    const units = ['MB', 'MB', 'GB'];
    const u = units[RANDI(0,2)];
    return u === 'GB' ? RAND(0.8, 4.2) + 'G' : RANDI(80, 950) + 'M';
  };

  const DB_CMDS = {
    mysql: {
      start: db => `Dumping MySQL database: ${db}`,
      ok: db => `${db} → mysql_${db}_2026-05-22_0200.sql.gz (${SIZE()})`,
      fail: db => `mysqldump: Error 1045 (28000): Access denied for user 'backup_user'@'localhost' to database '${db}'`,
    },
    postgres: {
      start: db => `Dumping PostgreSQL database: ${db}`,
      ok: db => `${db} → postgres_${db}_2026-05-22_0200.sql.gz (${SIZE()})`,
      fail: db => `pg_dump: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: FATAL: role "backup_user" does not exist`,
    },
    mongodb: {
      start: db => `Dumping MongoDB database: ${db}`,
      ok: db => `${db} → mongodb_${db}_2026-05-22_0200.tar.gz (${SIZE()})`,
      fail: db => `mongodump: error connecting to host: failed to connect to mongodb://localhost:27017`,
    },
  };

  const REMOTE_MSGS = {
    ssh: {
      start: () => `rsync → backup-server.example.com:/remote-backup/`,
      ok: () => `${SIZE()} transferred in ${RANDI(25, 90)}s via rsync+SSH`,
    },
    s3: {
      start: () => `S3 sync → s3://my-backup-bucket/server-backups/`,
      ok: () => `S3 sync complete → s3://my-backup-bucket/server-backups/ (${RANDI(3,8)} files)`,
    },
    ftp: {
      start: () => `FTP upload → backup-server.example.com/remote-backup/`,
      ok: () => `FTP upload complete — ${RANDI(3,8)} files`,
    },
    none: { start: () => null, ok: () => null },
  };

  // ── Simulation scenarios ──────────────────────────────────────────────────
  const SCENARIOS = {

    success: (db, remote) => {
      const dbFns = DB_CMDS[db] || DB_CMDS.mysql;
      const rmFns = REMOTE_MSGS[remote] || REMOTE_MSGS.ssh;
      const dbs   = db === 'mongodb' ? ['app_db'] : ['production', 'staging'];
      const dur   = `${RANDI(3,8)}m ${RANDI(10,58)}s`;
      const ts    = '2026-05-22_02-00';
      const lines = [
        { c: 'tline-dim',   t: '╔══════════════════════════════════════════════╗' },
        { c: 'tline-dim',   t: '║  Automated Backup & Recovery System  v1.0.0  ║' },
        { c: 'tline-dim',   t: '╚══════════════════════════════════════════════╝' },
        { c: 'tline-info',  t: `${TS()} [MASTER] Backup started on prod-server-01 (${ts})` },
        { c: 'tline-ok',    t: `${TS()} [CONFIG] Configuration valid` },
        { c: 'tline-info',  t: `${TS()} [MASTER] Creating backup directory: /backup/${ts}/` },
        { c: 'tline-ok',    t: `${TS()} [MASTER] Backup directory ready` },
        { c: 'tline-info',  t: `${TS()} [DATABASE] Starting module` },
        ...dbs.flatMap(d => [
          { c: 'tline-plain', t: `${TS()} [DATABASE] ${dbFns.start(d)}` },
          { c: 'tline-ok',    t: `${TS()} [DATABASE] ${dbFns.ok(d)}` },
        ]),
        { c: 'tline-ok',    t: `${TS()} [DATABASE] Module completed successfully` },
        { c: 'tline-info',  t: `${TS()} [FILES] Archiving: /var/www` },
        { c: 'tline-ok',    t: `${TS()} [FILES] /var/www → var_www_${ts}.tar.gz (${SIZE()})` },
        { c: 'tline-info',  t: `${TS()} [FILES] Archiving: /home/app` },
        { c: 'tline-ok',    t: `${TS()} [FILES] /home/app → home_app_${ts}.tar.gz (${SIZE()})` },
        { c: 'tline-ok',    t: `${TS()} [FILES] Module completed successfully` },
        { c: 'tline-ok',    t: `${TS()} [CONFIGS] system_configs_${ts}.tar.gz (${RANDI(8,22)}M)` },
        { c: 'tline-info',  t: `${TS()} [VERIFY] Generating SHA256 checksums` },
        { c: 'tline-ok',    t: `${TS()} [VERIFY] ${RANDI(4,7)} checksums generated` },
        { c: 'tline-ok',    t: `${TS()} [VERIFY] Archive integrity: ${RANDI(4,7)} archives OK` },
        ...( remote !== 'none' ? [
          { c: 'tline-info',  t: `${TS()} [UPLOAD] ${rmFns.start()}` },
          { c: 'tline-ok',    t: `${TS()} [UPLOAD] ${rmFns.ok()}` },
        ] : [
          { c: 'tline-plain', t: `${TS()} [UPLOAD] Skipped (REMOTE_ENABLED=false)` },
        ]),
        { c: 'tline-ok',    t: `${TS()} [CLEANUP] No backups older than 7 days` },
        { c: 'tline-ok',    t: `${TS()} [NOTIFY] Email dispatched → admin@company.com` },
        { c: 'tline-dim',   t: '' },
        { c: 'tline-ok',    t: `${TS()} [MASTER] ═══ Backup completed: SUCCESS — 7 modules ═══` },
        { c: 'tline-plain', t: `       Duration: ${dur} | Size: ${SIZE()} | Dir: /backup/${ts}/` },
      ];
      return { lines, status: 'ok' };
    },

    'db-fail': (db) => {
      const dbFns = DB_CMDS[db] || DB_CMDS.mysql;
      const ts    = '2026-05-22_02-00';
      const lines = [
        { c: 'tline-info',  t: `${TS()} [MASTER] Backup started on prod-server-01` },
        { c: 'tline-ok',    t: `${TS()} [CONFIG] Configuration valid` },
        { c: 'tline-info',  t: `${TS()} [DATABASE] Starting module` },
        { c: 'tline-plain', t: `${TS()} [DATABASE] ${dbFns.start('production')}` },
        { c: 'tline-err',   t: `${TS()} [DATABASE] ${dbFns.fail('production')}` },
        { c: 'tline-err',   t: `${TS()} [DATABASE] Module failed with exit code 1` },
        { c: 'tline-warn',  t: `${TS()} [MASTER] Continuing — tracking failure: DATABASE` },
        { c: 'tline-ok',    t: `${TS()} [FILES] /var/www → var_www_${ts}.tar.gz (${SIZE()})` },
        { c: 'tline-ok',    t: `${TS()} [CONFIGS] system_configs_${ts}.tar.gz (${RANDI(8,22)}M)` },
        { c: 'tline-ok',    t: `${TS()} [VERIFY] ${RANDI(2,4)} checksums generated (partial — DB skipped)` },
        { c: 'tline-ok',    t: `${TS()} [CLEANUP] No backups older than 7 days` },
        { c: 'tline-err',   t: `${TS()} [NOTIFY] Email dispatched — STATUS: FAILED` },
        { c: 'tline-dim',   t: '' },
        { c: 'tline-err',   t: `${TS()} [MASTER] ═══ Backup completed: FAILED ═══` },
        { c: 'tline-plain', t: `       Failed modules: DATABASE` },
        { c: 'tline-plain', t: `       Fix: Check DB credentials in /etc/backup-system/config.conf` },
        { c: 'tline-plain', t: `       Test: mysql -u backup_user -p -h localhost` },
      ];
      return { lines, status: 'failed' };
    },

    encrypt: (db) => {
      const ts   = '2026-05-22_02-00';
      const files = ['mysql_production', 'mysql_staging', 'var_www', 'system_configs'].map(n => `${n}_${ts}.tar.gz`);
      const lines = [
        { c: 'tline-info',  t: `${TS()} [MASTER] Backup started — ENCRYPT_ENABLED=true` },
        { c: 'tline-ok',    t: `${TS()} [CONFIG] GPG key found: backup@company.com` },
        { c: 'tline-ok',    t: `${TS()} [DATABASE] production → mysql_production_${ts}.sql.gz (1.3G)` },
        { c: 'tline-ok',    t: `${TS()} [DATABASE] staging → mysql_staging_${ts}.sql.gz (${SIZE()})` },
        { c: 'tline-ok',    t: `${TS()} [FILES] /var/www → var_www_${ts}.tar.gz (${SIZE()})` },
        { c: 'tline-ok',    t: `${TS()} [VERIFY] 4 checksums generated` },
        { c: 'tline-info',  t: `${TS()} [ENCRYPT] Starting GPG encryption` },
        ...files.map(f => ({ c: 'tline-info',  t: `${TS()} [ENCRYPT] Encrypting: ${f}` })),
        { c: 'tline-dim',   t: '' },
        ...files.map(f => ({ c: 'tline-ok', t: `${TS()} [ENCRYPT] ${f} → ${f}.gpg (verified)` })),
        ...files.map(f => ({ c: 'tline-plain', t: `${TS()} [ENCRYPT] Original deleted: ${f}` })),
        { c: 'tline-ok',    t: `${TS()} [ENCRYPT] 4 files encrypted with GPG AES-256` },
        { c: 'tline-ok',    t: `${TS()} [NOTIFY] Email dispatched — backup + encryption complete` },
        { c: 'tline-ok',    t: `${TS()} [MASTER] SUCCESS — all .gpg files ready for remote upload` },
      ];
      return { lines, status: 'ok' };
    },

    restore: () => {
      const ts   = '2026-05-21_02-00';
      const tcount = RANDI(18, 64);
      const dur    = `${RANDI(25, 110)}s`;
      const lines  = [
        { c: 'tline-dim',   t: '╔══════════════════════════════════════════════╗' },
        { c: 'tline-dim',   t: '║  Backup Restore Test — auto-backup-recovery  ║' },
        { c: 'tline-dim',   t: '║  Weekly integrity verification               ║' },
        { c: 'tline-dim',   t: '╚══════════════════════════════════════════════╝' },
        { c: 'tline-info',  t: `${TS()} [RESTORE] Finding latest backup` },
        { c: 'tline-ok',    t: `${TS()} [RESTORE] Testing backup: /backup/${ts}/` },
        { c: 'tline-info',  t: `${TS()} [RESTORE] Verifying checksums against manifest` },
        { c: 'tline-ok',    t: `${TS()} [RESTORE] All checksums verified ✓` },
        { c: 'tline-info',  t: `${TS()} [RESTORE] Restoring MySQL staging → _restore_test_db` },
        { c: 'tline-plain', t: `${TS()} [RESTORE] CREATE DATABASE \`_restore_test_db\`` },
        { c: 'tline-plain', t: `${TS()} [RESTORE] zcat mysql_staging_${ts}.sql.gz | mysql _restore_test_db` },
        { c: 'tline-ok',    t: `${TS()} [RESTORE] MySQL restore verified — ${tcount} tables restored` },
        { c: 'tline-plain', t: `${TS()} [RESTORE] DROP DATABASE \`_restore_test_db\`` },
        { c: 'tline-info',  t: `${TS()} [RESTORE] Extracting file archives` },
        { c: 'tline-ok',    t: `${TS()} [RESTORE] Extracted: var_www_${ts}.tar.gz` },
        { c: 'tline-ok',    t: `${TS()} [RESTORE] Extracted: home_app_${ts}.tar.gz` },
        { c: 'tline-ok',    t: `${TS()} [NOTIFY] Restore test report dispatched` },
        { c: 'tline-dim',   t: '' },
        { c: 'tline-ok',    t: '╔══════════════════════════════════╗' },
        { c: 'tline-ok',    t: '║  RESTORE TEST PASSED  ✓           ║' },
        { c: 'tline-ok',    t: '╚══════════════════════════════════╝' },
        { c: 'tline-plain', t: `  Backup tested: /backup/${ts}/` },
        { c: 'tline-plain', t: `  Duration:      ${dur}` },
        { c: 'tline-plain', t: `  Tables:        ${tcount} restored successfully` },
      ];
      return { lines, status: 'ok' };
    },

    'remote-fail': (db, remote) => {
      const rmFns = REMOTE_MSGS[remote === 'none' ? 'ssh' : remote] || REMOTE_MSGS.ssh;
      const ts    = '2026-05-22_02-00';
      const dbFns = DB_CMDS[db] || DB_CMDS.mysql;
      const lines = [
        { c: 'tline-info',  t: `${TS()} [MASTER] Backup started on prod-server-01` },
        { c: 'tline-ok',    t: `${TS()} [DATABASE] production → mysql_production_${ts}.sql.gz (1.4G)` },
        { c: 'tline-ok',    t: `${TS()} [FILES] /var/www → var_www_${ts}.tar.gz (${SIZE()})` },
        { c: 'tline-ok',    t: `${TS()} [VERIFY] 3 checksums generated, 3 archives OK` },
        { c: 'tline-info',  t: `${TS()} [UPLOAD] ${rmFns.start()}` },
        { c: 'tline-warn',  t: `${TS()} [UPLOAD] Connecting to backup-server.example.com...` },
        { c: 'tline-warn',  t: `${TS()} [UPLOAD] ssh: connect to host backup-server.example.com port 22: Connection timed out` },
        { c: 'tline-warn',  t: `${TS()} [UPLOAD] Retrying (attempt 2/3)...` },
        { c: 'tline-err',   t: `${TS()} [UPLOAD] ssh: connect to host backup-server.example.com port 22: No route to host` },
        { c: 'tline-err',   t: `${TS()} [UPLOAD] rsync failed — exit code 255` },
        { c: 'tline-err',   t: `${TS()} [UPLOAD] Module failed with exit code 1` },
        { c: 'tline-warn',  t: `${TS()} [MASTER] Continuing — backup data safe locally` },
        { c: 'tline-ok',    t: `${TS()} [CLEANUP] No local backups older than 7 days` },
        { c: 'tline-err',   t: `${TS()} [NOTIFY] Email: FAILED — upload error to backup-server` },
        { c: 'tline-dim',   t: '' },
        { c: 'tline-err',   t: `${TS()} [MASTER] ═══ Backup: FAILED ═══` },
        { c: 'tline-plain', t: `       Local backup: COMPLETE at /backup/${ts}/` },
        { c: 'tline-plain', t: `       Remote upload: FAILED (network/SSH error)` },
        { c: 'tline-plain', t: `       Fix: Check SSH key, firewall, remote server status` },
      ];
      return { lines, status: 'failed' };
    },
  };

  // ── DOM wiring ────────────────────────────────────────────────────────────
  const body     = document.getElementById('pg-body');
  const badge    = document.getElementById('pg-status-badge');
  const runBtn   = document.getElementById('pg-run-btn');
  const dbSelect = document.getElementById('pg-db-select');
  const rmSelect = document.getElementById('pg-remote-select');
  const chips    = document.querySelectorAll('.pg-chip');

  let pgRunning = false;
  let activeScenario = 'success';

  chips.forEach(chip => {
    chip.addEventListener('click', () => {
      if (pgRunning) return;
      chips.forEach(c => { c.classList.remove('active'); c.setAttribute('aria-checked', 'false'); });
      chip.classList.add('active');
      chip.setAttribute('aria-checked', 'true');
      activeScenario = chip.dataset.scenario;
    });
  });

  function setStatus(state) {
    badge.className = 'pg-status-badge pg-status-' + state;
    const map = { idle: 'IDLE', running: 'RUNNING', ok: 'SUCCESS', failed: 'FAILED' };
    badge.textContent = map[state] || state.toUpperCase();
  }

  function appendLine(cls, text) {
    if (!body) return;
    const div = document.createElement('div');
    div.className = cls;
    div.textContent = text;
    body.appendChild(div);
    body.scrollTop = body.scrollHeight;
  }

  function runSimulation() {
    if (pgRunning || !body || !badge || !runBtn) return;
    pgRunning = true;
    runBtn.disabled = true;

    body.innerHTML = '';
    setStatus('running');

    const db     = dbSelect?.value || 'mysql';
    const remote = rmSelect?.value || 'ssh';
    const sim    = SCENARIOS[activeScenario];
    const { lines, status } = sim ? sim(db, remote) : SCENARIOS.success(db, remote);

    let i = 0;
    const step = () => {
      if (i >= lines.length) {
        setStatus(status);
        runBtn.disabled = false;
        pgRunning = false;
        // Cursor
        const cur = document.createElement('div');
        cur.className = 'tline-cmd';
        cur.innerHTML = '$ <span class="term-cursor"></span>';
        body.appendChild(cur);
        body.scrollTop = body.scrollHeight;
        return;
      }
      const { c, t } = lines[i++];
      appendLine(c, t);
      // Variable delay: errors get dramatic pause
      const delay = c === 'tline-err' ? 500 : c === 'tline-warn' ? 350 : RANDI(60, 160);
      setTimeout(step, delay);
    };
    step();
  }

  if (runBtn) runBtn.addEventListener('click', runSimulation);

})();
