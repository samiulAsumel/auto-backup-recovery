// scripts-data.js — Embedded script content for the web script explorer
// Each entry mirrors the actual file in the repo.

const SCRIPTS_DATA = [
  {
    id: 'config',
    name: 'config.conf',
    path: 'config.conf',
    description: 'Central configuration file. All settings for database, storage paths, encryption, remote targets, schedules, and notifications. Edit this file first.',
    badges: ['config'],
    code: `# ═══════════════════════════════════════════════════════════
# Automated Backup & Recovery System — Configuration v1.0.0
# ═══════════════════════════════════════════════════════════

# Database settings
DB_ENABLED=true
DB_TYPE="mysql"            # mysql | postgres | mongodb
DB_HOST="localhost"
DB_PORT="3306"
DB_USER="backup_user"
DB_PASS="change_me_secure_password"
DB_NAMES="production staging"  # space-separated or "ALL"

# Files to back up
FILES_ENABLED=true
BACKUP_DIRS="/var/www /home/app /opt/app"
EXCLUDE_PATTERNS="*.tmp *.log *.pid *.sock node_modules .git"

# System config backup
CONFIGS_ENABLED=true
CONFIG_DIRS="/etc/nginx /etc/mysql /etc/postgresql /etc/ssh/sshd_config"

# Local storage
LOCAL_BACKUP_PATH="/backup"
KEEP_LOCAL_DAYS=7

# Remote storage
REMOTE_ENABLED=false
REMOTE_TYPE="ssh"          # ssh | s3 | ftp
REMOTE_HOST="backup-server.example.com"
REMOTE_USER="backup"
REMOTE_PATH="/remote-backup"
KEEP_REMOTE_DAYS=30

# S3 settings
S3_BUCKET="my-backup-bucket"
S3_REGION="us-east-1"
S3_STORAGE_CLASS="STANDARD_IA"

# Encryption
ENCRYPT_ENABLED=false
GPG_KEY_ID="backup@company.com"
DELETE_AFTER_ENCRYPT=true

# Schedule
BACKUP_CRON="0 2 * * *"        # 2:00 AM daily
RESTORE_TEST_CRON="0 3 * * 0"  # 3:00 AM every Sunday

# Notifications
NOTIFY_EMAIL="admin@company.com"
NOTIFY_ON="both"               # success | failure | both
NOTIFY_METHOD="email"          # email | slack | both

# Advanced
COMPRESSION_LEVEL=6
NICE_LEVEL=10
MAX_BACKUP_DURATION=7200
CHECKSUM_ALGO="sha256"
VERSION="1.0.0"`
  },
  {
    id: 'master',
    name: 'backup_master.sh',
    path: 'backup_master.sh',
    description: 'Main orchestrator. Creates timestamped backup directory, runs all modules in sequence, tracks per-module exit codes, generates JSON manifest, dispatches notification.',
    badges: ['bash', 'cron', 'root'],
    code: `#!/usr/bin/env bash
# backup_master.sh — Orchestrator v1.0.0
# Cron: 0 2 * * * /usr/local/bin/backup-system/backup_master.sh
set -euo pipefail
trap '_on_error $LINENO "$BASH_COMMAND"' ERR

SCRIPT_DIR="$(cd "$(dirname "\${BASH_SOURCE[0]}")" && pwd)"

# Source config and all modules
source "\${SCRIPT_DIR}/config.conf"
for _mod in backup_database backup_files backup_configs encrypt_backup \\
            upload_remote cleanup_old verify_backup notify; do
    source "\${SCRIPT_DIR}/modules/\${_mod}.sh"
done

# Concurrency lock — prevents overlapping runs
_acquire_lock() {
    if [[ -f "$LOCK_FILE" ]]; then
        local pid; pid=$(cat "$LOCK_FILE" 2>/dev/null || echo 0)
        kill -0 "$pid" 2>/dev/null && {
            echo "[FATAL] Backup already running (PID \${pid})" >&2; exit 1
        }
    fi
    echo $$ > "$LOCK_FILE"
}

BACKUP_TS=$(date +%Y-%m-%d_%H-%M)
BACKUP_DIR="\${LOCAL_BACKUP_PATH}/\${BACKUP_TS}"

MODULE_RESULTS=(); FAILED_MODULES=(); BACKUP_STATUS="SUCCESS"

run_module() {
    local name="$1" fn="$2"; shift 2
    local rc=0
    "\$fn" "\$@" || rc=$?
    if [[ $rc -eq 0 ]]; then
        MODULE_RESULTS+=("\${name}:OK")
    else
        MODULE_RESULTS+=("\${name}:FAILED(rc=\${rc})")
        FAILED_MODULES+=("\$name"); BACKUP_STATUS="FAILED"
    fi
}

_acquire_lock
mkdir -p "$BACKUP_DIR"

run_module "DATABASE" run_backup_database "$BACKUP_DIR"
run_module "FILES"    run_backup_files    "$BACKUP_DIR"
run_module "CONFIGS"  run_backup_configs  "$BACKUP_DIR"
run_module "VERIFY"   run_verify_backup   "$BACKUP_DIR"
run_module "ENCRYPT"  run_encrypt_backup  "$BACKUP_DIR"
run_module "UPLOAD"   run_upload_remote   "$BACKUP_DIR"
run_module "CLEANUP"  run_cleanup_old

# Generate JSON manifest + send notification
_generate_manifest && send_notify "$BACKUP_STATUS" "$BACKUP_DIR" ...
[[ "\$BACKUP_STATUS" == "SUCCESS" ]] && exit 0 || exit 1`
  },
  {
    id: 'database',
    name: 'backup_database.sh',
    path: 'modules/backup_database.sh',
    description: 'Backs up MySQL, PostgreSQL, or MongoDB databases. Supports backing up specific databases or ALL. Compresses with gzip. Named: dbtype_dbname_YYYY-MM-DD_HHMM.sql.gz',
    badges: ['bash', 'module'],
    code: `#!/usr/bin/env bash
# backup_database.sh — MySQL / PostgreSQL / MongoDB backup module
set -euo pipefail

run_backup_database() {
    local backup_dir="\${1:?backup_dir required}"
    local db_dir="\${backup_dir}/databases"
    mkdir -p "$db_dir"

    case "\${DB_TYPE,,}" in
        mysql)    _backup_mysql    "$db_dir" ;;
        postgres) _backup_postgres "$db_dir" ;;
        mongodb)  _backup_mongodb  "$db_dir" ;;
    esac
}

_backup_mysql() {
    local db_dir="$1"
    local ts; ts=$(date +%Y-%m-%d_%H%M)

    # Expand "ALL" to every non-system database
    if [[ "\${DB_NAMES}" == "ALL" ]]; then
        db_list=$(mysql -h "$DB_HOST" -u "$DB_USER" -p"\${DB_PASS}" \\
            -e "SHOW DATABASES;" | grep -Ev 'information_schema|performance_schema|sys|mysql')
    fi

    for db in \$db_list; do
        local out="\${db_dir}/mysql_\${db}_\${ts}.sql.gz"
        mysqldump \\
            -h "\$DB_HOST" -P "\$DB_PORT" -u "\$DB_USER" -p"\${DB_PASS}" \\
            --single-transaction --routines --triggers --events \\
            "\$db" | gzip -\${COMPRESSION_LEVEL} > "\$out"

        echo "[OK] [DATABASE] \${db} → \$(basename "\$out") (\$(du -sh "\$out" | awk '{print \$1}'))"
    done
}

_backup_postgres() {
    export PGPASSWORD="\${DB_PASS}"
    for db in \$DB_NAMES; do
        pg_dump -h "\$DB_HOST" -p "\$DB_PORT" -U "\$DB_USER" \\
            --format=plain --no-owner --no-acl "\$db" \\
            | gzip -\${COMPRESSION_LEVEL} > "\${db_dir}/postgres_\${db}_\${ts}.sql.gz"
    done
    unset PGPASSWORD
}

_backup_mongodb() {
    mongodump --host "\${DB_HOST}:\${DB_PORT}" \\
        --username "\$DB_USER" --password "\${DB_PASS}" \\
        --out "\$out_dir" && tar -czf "\${out_dir}.tar.gz" "\$out_dir"
}`
  },
  {
    id: 'files',
    name: 'backup_files.sh',
    path: 'modules/backup_files.sh',
    description: 'Archives all directories listed in BACKUP_DIRS with tar.gz compression. Applies EXCLUDE_PATTERNS to skip temp files, logs, caches. Named: dirname_YYYY-MM-DD_HHMM.tar.gz',
    badges: ['bash', 'module'],
    code: `#!/usr/bin/env bash
# backup_files.sh — Directory/file backup module
set -euo pipefail

run_backup_files() {
    local backup_dir="\${1:?backup_dir required}"
    local files_dir="\${backup_dir}/files"
    mkdir -p "$files_dir"

    local ts; ts=$(date +%Y-%m-%d_%H%M)

    # Build --exclude flags from EXCLUDE_PATTERNS
    local exclude_args=()
    for pattern in \$EXCLUDE_PATTERNS; do
        exclude_args+=(--exclude="\$pattern")
    done

    for src_dir in \$BACKUP_DIRS; do
        [[ ! -e "\$src_dir" ]] && {
            echo "[WARN] Source not found, skipping: \${src_dir}"; continue
        }

        # Flatten path: /var/www → var_www
        local safe_name; safe_name=\$(echo "\$src_dir" | sed 's|^/||; s|/|_|g')
        local out="\${files_dir}/\${safe_name}_\${ts}.tar.gz"

        nice -n \${NICE_LEVEL} tar \\
            "\${exclude_args[@]}" \\
            --warning=no-file-changed \\
            -czf "\$out" "\$src_dir" 2>/dev/null
        # tar rc=1 means "file changed during read" — treat as warning

        local size; size=\$(du -sh "\$out" | awk '{print \$1}')
        echo "[OK] [FILES] \${src_dir} → \$(basename "\$out") (\${size})"
    done
}`
  },
  {
    id: 'configs',
    name: 'backup_configs.sh',
    path: 'modules/backup_configs.sh',
    description: 'Backs up system configuration files and directories (/etc/nginx, /etc/mysql, SSH config, cron, etc.) into a single compressed archive.',
    badges: ['bash', 'module'],
    code: `#!/usr/bin/env bash
# backup_configs.sh — System config backup module
set -euo pipefail

run_backup_configs() {
    local backup_dir="\${1:?backup_dir required}"
    local cfg_dir="\${backup_dir}/configs"
    mkdir -p "$cfg_dir"

    local ts; ts=$(date +%Y-%m-%d_%H%M)
    local out="\${cfg_dir}/system_configs_\${ts}.tar.gz"

    # Filter to only existing paths
    local existing_paths=()
    for path in \$CONFIG_DIRS; do
        [[ -e "\$path" ]] && existing_paths+=("\$path") || \\
            echo "[WARN] Config path not found, skipping: \${path}"
    done

    [[ \${#existing_paths[@]} -eq 0 ]] && {
        echo "[WARN] No config paths found"; return 0
    }

    nice -n \${NICE_LEVEL} tar \\
        --warning=no-file-changed \\
        --ignore-failed-read \\
        -czf "\$out" "\${existing_paths[@]}"

    local size; size=\$(du -sh "\$out" | awk '{print \$1}')
    echo "[OK] [CONFIGS] \${#existing_paths[@]} paths → \$(basename "\$out") (\${size})"
}`
  },
  {
    id: 'encrypt',
    name: 'encrypt_backup.sh',
    path: 'modules/encrypt_backup.sh',
    description: 'GPG-encrypts all .gz backup files using the configured key. Verifies the encrypted file exists before deleting the original. Never deletes unless encryption succeeds.',
    badges: ['bash', 'module'],
    code: `#!/usr/bin/env bash
# encrypt_backup.sh — GPG encryption module
set -euo pipefail

run_encrypt_backup() {
    local backup_dir="\${1:?backup_dir required}"

    # Validate key is in keyring
    gpg --list-keys "\$GPG_KEY_ID" &>/dev/null || {
        echo "[ERROR] GPG key not found: \${GPG_KEY_ID}" >&2; return 1
    }

    while IFS= read -r -d '' src; do
        local dst="\${src}.gpg"
        echo "[INFO] Encrypting: \$(basename "\$src")"

        gpg --batch --yes --trust-model always \\
            --recipient "\$GPG_KEY_ID" \\
            --output "\$dst" --encrypt "\$src"

        # Only delete original AFTER verifying encrypted file has content
        if [[ -s "\$dst" ]]; then
            local size; size=\$(du -sh "\$dst" | awk '{print \$1}')
            echo "[OK] [ENCRYPT] \$(basename "\$src") → .gpg (\${size})"
            [[ "\${DELETE_AFTER_ENCRYPT}" == "true" ]] && rm -f "\$src"
        else
            echo "[ERROR] Encrypted file empty — keeping original" >&2
            rm -f "\$dst"; return 1
        fi
    done < <(find "\$backup_dir" \\
             \\( -name "*.tar.gz" -o -name "*.sql.gz" \\) \\
             -not -name "*.gpg" -print0)
}`
  },
  {
    id: 'upload',
    name: 'upload_remote.sh',
    path: 'modules/upload_remote.sh',
    description: 'Uploads backup to remote storage via SSH/rsync, AWS S3 sync, or FTP/cURL. Reports transfer size and speed. SSH upload uses rsync --checksum for verified transfer.',
    badges: ['bash', 'module'],
    code: `#!/usr/bin/env bash
# upload_remote.sh — Remote storage upload module
set -euo pipefail

run_upload_remote() {
    local backup_dir="\${1:?backup_dir required}"
    case "\${REMOTE_TYPE,,}" in
        ssh)  _upload_ssh  "\$backup_dir" ;;
        s3)   _upload_s3   "\$backup_dir" ;;
        ftp)  _upload_ftp  "\$backup_dir" ;;
    esac
}

_upload_ssh() {
    local backup_dir="$1"
    local start_time; start_time=\$(date +%s)

    rsync -az --checksum --stats \\
        -e "ssh -p \${REMOTE_PORT} -i \${REMOTE_KEY} -o BatchMode=yes" \\
        "\$backup_dir/" \\
        "\${REMOTE_USER}@\${REMOTE_HOST}:\${REMOTE_PATH}/\$(basename "\$backup_dir")/"

    local elapsed=\$(( \$(date +%s) - start_time ))
    local size; size=\$(du -sh "\$backup_dir" | awk '{print \$1}')
    echo "[OK] [UPLOAD] \${size} transferred in \${elapsed}s via rsync+SSH"
}

_upload_s3() {
    aws s3 sync "\$backup_dir/" \\
        "s3://\${S3_BUCKET}/\${S3_PREFIX}/\$(basename "\$backup_dir")/" \\
        --storage-class "\${S3_STORAGE_CLASS}" \\
        --region "\${S3_REGION}" --only-show-errors
    echo "[OK] [UPLOAD] S3 sync complete → s3://\${S3_BUCKET}/\${S3_PREFIX}/"
}`
  },
  {
    id: 'cleanup',
    name: 'cleanup_old.sh',
    path: 'modules/cleanup_old.sh',
    description: 'Enforces retention policy by deleting local backups older than KEEP_LOCAL_DAYS and remote backups older than KEEP_REMOTE_DAYS. Logs every deletion.',
    badges: ['bash', 'module'],
    code: `#!/usr/bin/env bash
# cleanup_old.sh — Retention policy cleanup module
set -euo pipefail

run_cleanup_old() {
    local local_removed=0 remote_removed=0

    # Local cleanup: find dirs older than KEEP_LOCAL_DAYS
    while IFS= read -r old_dir; do
        [[ -z "\$old_dir" ]] && continue
        local size; size=\$(du -sh "\$old_dir" | awk '{print \$1}')
        rm -rf "\$old_dir"
        echo "[OK] [CLEANUP] Removed local: \$(basename "\$old_dir") (\${size})"
        local_removed=\$(( local_removed + 1 ))
    done < <(find "\$LOCAL_BACKUP_PATH" -maxdepth 1 -mindepth 1 \\
                  -type d -mtime +"\${KEEP_LOCAL_DAYS}" 2>/dev/null)

    # Remote cleanup via SSH (ssh → list old dirs → rm -rf)
    if [[ "\${REMOTE_ENABLED}" == "true" && "\${REMOTE_TYPE}" == "ssh" ]]; then
        local old_remote
        old_remote=\$(ssh -p "\${REMOTE_PORT}" -i "\${REMOTE_KEY}" \\
            "\${REMOTE_USER}@\${REMOTE_HOST}" \\
            "find '\${REMOTE_PATH}' -maxdepth 1 -mindepth 1 \\
             -type d -mtime +\${KEEP_REMOTE_DAYS} -printf '%f\\n'" 2>/dev/null)

        while IFS= read -r dir; do
            [[ -z "\$dir" ]] && continue
            ssh "\${REMOTE_USER}@\${REMOTE_HOST}" "rm -rf '\${REMOTE_PATH}/\${dir}'"
            echo "[OK] [CLEANUP] Removed remote: \${dir}"
            remote_removed=\$(( remote_removed + 1 ))
        done <<< "\$old_remote"
    fi

    echo "[OK] [CLEANUP] Local: \${local_removed} | Remote: \${remote_removed} removed"
}`
  },
  {
    id: 'verify',
    name: 'verify_backup.sh',
    path: 'modules/verify_backup.sh',
    description: 'Generates SHA256/MD5/SHA512 checksums for all backup files. Tests gzip archive integrity. Writes checksums.sha256 manifest for future validation.',
    badges: ['bash', 'module'],
    code: `#!/usr/bin/env bash
# verify_backup.sh — Integrity verification module
set -euo pipefail

run_verify_backup() {
    local backup_dir="\${1:?backup_dir required}"
    local algo="\${CHECKSUM_ALGO:-sha256}"
    local manifest="\${backup_dir}/checksums.\${algo}"

    # Generate checksums for every backup file
    local file_count=0
    while IFS= read -r -d '' file; do
        local checksum
        checksum=\$("\${algo}sum" "\$file" | awk '{print \$1}')
        echo "\${checksum}  \${file}" >> "\$manifest"
        echo "[OK] [VERIFY] \$(basename "\$file") = \${checksum:0:16}..."
        file_count=\$(( file_count + 1 ))
    done < <(find "\$backup_dir" -type f -not -name "checksums.*" -print0)

    # Gzip integrity test on every .gz file
    local gz_ok=0 gz_fail=0
    while IFS= read -r -d '' gz; do
        gzip -t "\$gz" 2>/dev/null && gz_ok=\$(( gz_ok + 1 )) || {
            echo "[ERROR] Corrupt archive: \$(basename "\$gz")" >&2
            gz_fail=\$(( gz_fail + 1 ))
        }
    done < <(find "\$backup_dir" -name "*.gz" -print0)

    echo "[OK] [VERIFY] \${file_count} checksums | \${gz_ok} archives OK"
    [[ \$gz_fail -eq 0 ]] || return 1
}`
  },
  {
    id: 'notify',
    name: 'notify.sh',
    path: 'modules/notify.sh',
    description: 'Sends HTML email and/or Slack notification with backup status, duration, size, backup directory, and list of failed modules. Respects NOTIFY_ON setting.',
    badges: ['bash', 'module'],
    code: `#!/usr/bin/env bash
# notify.sh — Email and Slack notification module
set -euo pipefail

send_notify() {
    local status="\$1" backup_dir="\$2" duration_secs="\$3"
    local failed_modules="\$4" manifest_file="\$5"

    # Respect NOTIFY_ON filter
    case "\${NOTIFY_ON}" in
        success) [[ "\$status" == "SUCCESS" ]] || return 0 ;;
        failure) [[ "\$status" == "FAILED"  ]] || return 0 ;;
    esac

    local ts; ts=\$(date '+%Y-%m-%d %H:%M:%S')
    local backup_size; backup_size=\$(du -sh "\$backup_dir" | awk '{print \$1}')

    # HTML email with amber/obsidian design, metrics table
    # dispatched via mailx (HTML) or sendmail, with Slack webhook fallback

    case "\${NOTIFY_METHOD}" in
        email) _send_email ;;
        slack) _send_slack ;;
        both)  _send_email; _send_slack ;;
    esac

    echo "[OK] [NOTIFY] Dispatched via \${NOTIFY_METHOD} — \${status}"
}`
  },
  {
    id: 'restore',
    name: 'test_restore.sh',
    path: 'tests/test_restore.sh',
    description: 'Weekly automated restore test. Finds the latest backup, verifies checksums, restores the test database to an isolated test DB, extracts file archives, reports pass/fail, then notifies.',
    badges: ['bash', 'cron', 'root'],
    code: `#!/usr/bin/env bash
# test_restore.sh — Weekly automated restore verification
# Cron: 0 3 * * 0 root /usr/local/bin/backup-system/tests/test_restore.sh
set -euo pipefail

source "\${SCRIPT_DIR}/config.conf"

# Find latest backup
LATEST_BACKUP=\$(find "\$LOCAL_BACKUP_PATH" -maxdepth 1 \\
    -mindepth 1 -type d | sort | tail -1)

# Step 1: Verify checksums against manifest
sha256sum --check "\${LATEST_BACKUP}/checksums.sha256" --quiet

# Step 2: Test restore MySQL to isolated test DB
mysql -u "\$DB_USER" -p"\${DB_PASS}" -e "CREATE DATABASE \`_restore_test\`;"
zcat "\${db_dir}/mysql_\${RESTORE_TEST_DB}_*.sql.gz" | \\
    mysql -u "\$DB_USER" -p"\${DB_PASS}" "_restore_test"

# Verify table count
table_count=\$(mysql -u "\$DB_USER" -p"\${DB_PASS}" \\
    -e "SELECT COUNT(*) FROM information_schema.TABLES \\
        WHERE TABLE_SCHEMA='_restore_test';" -B -N)
echo "[OK] Restored \${table_count} tables from \$(basename "\$LATEST_BACKUP")"

# Step 3: Drop test DB + clean up
mysql -u "\$DB_USER" -p"\${DB_PASS}" -e "DROP DATABASE \`_restore_test\`;"

# Step 4: Extract file archives to /tmp/backup-restore-test/
tar -xzf files/*.tar.gz -C "\${RESTORE_TEST_DIR}/"

# Step 5: Notify result
send_notify "\$TEST_STATUS" "\$LATEST_BACKUP" "\$DURATION" "" ""`
  },
  {
    id: 'install',
    name: 'install.sh',
    path: 'install.sh',
    description: 'One-command installer. Checks dependencies, creates directories, installs scripts and config, sets up two cron jobs (daily backup + weekly restore test), runs dry-run verification.',
    badges: ['bash', 'root'],
    code: `#!/usr/bin/env bash
# install.sh — One-command setup for auto-backup-recovery v1.0.0
# Usage: sudo bash install.sh [--uninstall] [--dry-run]
set -euo pipefail

INSTALL_DIR="/usr/local/bin/backup-system"
CONFIG_DIR="/etc/backup-system"
LOG_DIR="/var/log/backup-system"
BACKUP_ROOT="/backup"

[[ \$EUID -eq 0 ]] || die "Must be run as root: sudo bash install.sh"

# Uninstall mode
if [[ "\${1:-}" == "--uninstall" ]]; then
    rm -f "/etc/cron.d/backup-system"
    rm -rf "\$INSTALL_DIR" "\$CONFIG_DIR"
    warn "Backup data at \${BACKUP_ROOT} preserved."
    exit 0
fi

# Check required commands
for cmd in tar gzip nice find awk date; do
    command -v "\$cmd" &>/dev/null && ok "Found: \$cmd" || MISSING+=("\$cmd")
done
# Optional: gpg rsync aws mailx

# Install everything
mkdir -p "\$INSTALL_DIR/modules" "\$INSTALL_DIR/tests" "\$CONFIG_DIR" "\$LOG_DIR" "\$BACKUP_ROOT"
cp config.conf "\${CONFIG_DIR}/config.conf" && chmod 640 "\${CONFIG_DIR}/config.conf"
cp backup_master.sh "\${INSTALL_DIR}/"
cp modules/*.sh "\${INSTALL_DIR}/modules/"
cp tests/test_restore.sh "\${INSTALL_DIR}/tests/"
find "\$INSTALL_DIR" -name "*.sh" -exec chmod 755 {} \\;

# Cron jobs
cat > /etc/cron.d/backup-system <<CRONTAB
0 2 * * *  root \${INSTALL_DIR}/backup_master.sh >> \${LOG_DIR}/cron.log 2>&1
0 3 * * 0  root \${INSTALL_DIR}/tests/test_restore.sh >> \${LOG_DIR}/cron.log 2>&1
CRONTAB

# Dry-run test
bash "\${INSTALL_DIR}/backup_master.sh" --dry-run --verbose`
  }
];
