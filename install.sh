#!/usr/bin/env bash
# install.sh — One-command setup for Automated Backup & Recovery System v1.0.0
# Installs scripts, configures cron jobs, creates directories.
# Usage: sudo bash install.sh [--uninstall] [--dry-run]
set -euo pipefail
trap 'echo -e "\n[ERROR] Installation failed at line ${LINENO}. Check output above." >&2; exit 1' ERR

# ── Colours ───────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; AMBER='\033[0;33m'; BOLD='\033[1m'; RESET='\033[0m'

log()  { echo -e "${CYAN}[$(date '+%H:%M:%S')]  INFO ${RESET} $*"; }
ok()   { echo -e "${GREEN}[$(date '+%H:%M:%S')]   OK  ${RESET} $*"; }
warn() { echo -e "${YELLOW}[$(date '+%H:%M:%S')]  WARN ${RESET} $*"; }
die()  { echo -e "${RED}[$(date '+%H:%M:%S')]  FAIL ${RESET} $*" >&2; exit 1; }
step() { echo -e "\n${BOLD}${AMBER}══════ $* ══════${RESET}"; }

# ── Paths ─────────────────────────────────────────────────────────────────────
INSTALL_DIR="/usr/local/bin/backup-system"
CONFIG_DIR="/etc/backup-system"
LOG_DIR="/var/log/backup-system"
BACKUP_ROOT="/backup"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

DRY_RUN=false
for _arg in "$@"; do
    case "$_arg" in --dry-run) DRY_RUN=true ;; esac
done

$DRY_RUN && {
    echo -e "${YELLOW}${BOLD}[DRY-RUN] No changes will be made${RESET}\n"
}

# ── Root check ────────────────────────────────────────────────────────────────
[[ $EUID -eq 0 ]] || die "Must be run as root: sudo bash install.sh"

# ── Source config to pick up user-defined schedule and paths ──────────────────
if [[ -f "${SRC_DIR}/config.conf" ]]; then
    # shellcheck source=config.conf
    source "${SRC_DIR}/config.conf"
else
    warn "config.conf not found at ${SRC_DIR}/config.conf — using built-in defaults"
fi

# ── Uninstall mode ────────────────────────────────────────────────────────────
if [[ "${1:-}" == "--uninstall" ]]; then
    step "UNINSTALLING Automated Backup & Recovery System"
    rm -f "/etc/cron.d/backup-system"          && ok "Cron jobs removed"
    rm -rf "$INSTALL_DIR"                       && ok "Scripts removed: ${INSTALL_DIR}"
    rm -rf "$CONFIG_DIR"                        && ok "Config removed: ${CONFIG_DIR}"
    warn "Backup data preserved at ${BACKUP_ROOT}. Remove manually if desired."
    warn "Logs preserved at ${LOG_DIR}. Remove manually with: rm -rf ${LOG_DIR}"
    echo -e "\n${GREEN}${BOLD}Uninstall complete.${RESET}"
    exit 0
fi

# ── Banner ────────────────────────────────────────────────────────────────────
echo -e "${BOLD}${AMBER}"
cat <<'BANNER'
╔══════════════════════════════════════════════════════════════════╗
║     Automated Backup & Recovery System  —  Installer  v1.0.0    ║
║     RHEL 9 / Rocky Linux / CentOS Stream / Ubuntu Server        ║
╚══════════════════════════════════════════════════════════════════╝
BANNER
echo -e "${RESET}"

# ── Dependency check ──────────────────────────────────────────────────────────
step "Checking dependencies"

MISSING=()
for cmd in tar gzip nice find awk grep date; do
    if command -v "$cmd" &>/dev/null; then
        ok "Found: $cmd"
    else
        MISSING+=("$cmd")
        warn "Missing (required): $cmd"
    fi
done

# Optional — warn but don't abort
for cmd in gpg rsync curl aws mailx sendmail; do
    if command -v "$cmd" &>/dev/null; then
        ok "Found: $cmd (optional)"
    else
        warn "Not found: $cmd — some features will be disabled"
    fi
done

# Database clients
DB_OK=false
for cmd in mysqldump pg_dump mongodump; do
    command -v "$cmd" &>/dev/null && { ok "Found: $cmd"; DB_OK=true; } || true
done
$DB_OK || warn "No database dump tool found (mysqldump/pg_dump/mongodump) — DB backups disabled"

[[ ${#MISSING[@]} -gt 0 ]] && die "Required commands missing: ${MISSING[*]}. Install them first."

# ── Create directories ────────────────────────────────────────────────────────
step "Creating directories"

for dir in \
    "$INSTALL_DIR" \
    "$INSTALL_DIR/modules" \
    "$INSTALL_DIR/tests" \
    "$CONFIG_DIR" \
    "$LOG_DIR" \
    "${LOG_DIR}/manifests" \
    "$BACKUP_ROOT"; do
    if $DRY_RUN; then
        log "[DRY-RUN] Would create: $dir"
    else
        mkdir -p "$dir"
        ok "Created: $dir"
    fi
done

# ── Install config ────────────────────────────────────────────────────────────
step "Installing configuration"

if [[ -f "${CONFIG_DIR}/config.conf" ]]; then
    warn "Existing config found — backing up to config.conf.bak.$(date +%s)"
    $DRY_RUN || cp "${CONFIG_DIR}/config.conf" "${CONFIG_DIR}/config.conf.bak.$(date +%s)"
fi

if $DRY_RUN; then
    log "[DRY-RUN] Would install: ${SRC_DIR}/config.conf → ${CONFIG_DIR}/config.conf"
else
    cp "${SRC_DIR}/config.conf" "${CONFIG_DIR}/config.conf"
    chmod 640 "${CONFIG_DIR}/config.conf"
    ln -sf "${CONFIG_DIR}/config.conf" "${INSTALL_DIR}/config.conf"
    ok "Config installed: ${CONFIG_DIR}/config.conf (mode 640)"
fi

# ── Install scripts ───────────────────────────────────────────────────────────
step "Installing scripts"

if $DRY_RUN; then
    log "[DRY-RUN] Would install backup_master.sh and all modules"
else
    cp "${SRC_DIR}/backup_master.sh" "${INSTALL_DIR}/"

    for mod in backup_database backup_files backup_configs \
               encrypt_backup upload_remote cleanup_old \
               verify_backup notify; do
        cp "${SRC_DIR}/modules/${mod}.sh" "${INSTALL_DIR}/modules/"
    done

    cp "${SRC_DIR}/tests/test_restore.sh" "${INSTALL_DIR}/tests/"

    find "$INSTALL_DIR" -name "*.sh" -exec chmod 755 {} \;
    ok "All scripts installed (chmod 755)"
fi

# ── Set up cron jobs ──────────────────────────────────────────────────────────
step "Setting up cron jobs"

CRON_BACKUP="${BACKUP_CRON:-0 2 * * *} root ${INSTALL_DIR}/backup_master.sh >> ${LOG_DIR}/cron.log 2>&1"
CRON_RESTORE="${RESTORE_TEST_CRON:-0 3 * * 0} root ${INSTALL_DIR}/tests/test_restore.sh >> ${LOG_DIR}/cron.log 2>&1"
CRON_FILE="/etc/cron.d/backup-system"

if $DRY_RUN; then
    log "[DRY-RUN] Would install cron at: ${CRON_FILE}"
    echo "  Daily backup:  ${BACKUP_CRON:-0 2 * * *}"
    echo "  Restore test:  ${RESTORE_TEST_CRON:-0 3 * * 0}"
else
    cat > "$CRON_FILE" <<CRONTAB
# Automated Backup & Recovery System — auto-generated by install.sh
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin

${CRON_BACKUP}
${CRON_RESTORE}
CRONTAB
    chmod 644 "$CRON_FILE"
    ok "Cron installed: ${CRON_FILE}"
    ok "  Daily backup:  ${BACKUP_CRON:-0 2 * * *}"
    ok "  Restore test:  ${RESTORE_TEST_CRON:-0 3 * * 0} (weekly, Sunday 03:00)"
fi

# ── Dry-run test ──────────────────────────────────────────────────────────────
step "Running initial backup test (dry-run)"

# Source config for dry run (use source dir config, not installed one)
if $DRY_RUN; then
    log "[DRY-RUN] Would run: backup_master.sh --dry-run --verbose"
else
    if bash "${INSTALL_DIR}/backup_master.sh" --dry-run --verbose; then
        ok "Dry-run backup test passed"
    else
        warn "Dry-run returned non-zero — check config then run manually"
        warn "  sudo bash ${INSTALL_DIR}/backup_master.sh --verbose"
    fi
fi

# ── Post-install summary ──────────────────────────────────────────────────────
echo -e "\n${GREEN}${BOLD}╔══════════════════════════════════════════════════════════════════╗${RESET}"
echo -e "${GREEN}${BOLD}║         Installation complete!                                   ║${RESET}"
echo -e "${GREEN}${BOLD}╚══════════════════════════════════════════════════════════════════╝${RESET}"

cat <<INFO

  Config:         ${CONFIG_DIR}/config.conf
  Scripts:        ${INSTALL_DIR}/
  Backup storage: ${BACKUP_ROOT}/
  Logs:           ${LOG_DIR}/backup.log
  Manifests:      ${LOG_DIR}/manifests/

  NEXT STEPS:
  ─────────────────────────────────────────────────────────────
  1. Edit config:    nano ${CONFIG_DIR}/config.conf
     Set: DB_PASS, NOTIFY_EMAIL, BACKUP_DIRS, REMOTE_* settings

  2. Test backup:    sudo bash ${INSTALL_DIR}/backup_master.sh --verbose

  3. Test restore:   sudo bash ${INSTALL_DIR}/tests/test_restore.sh --verbose

  4. View logs:      tail -f ${LOG_DIR}/backup.log

  5. Manual cleanup: sudo bash ${INSTALL_DIR}/modules/cleanup_old.sh

  6. Uninstall:      sudo bash ${SRC_DIR}/install.sh --uninstall
  ─────────────────────────────────────────────────────────────

INFO
