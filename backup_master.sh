#!/usr/bin/env bash
# backup_master.sh — Automated Backup & Recovery System  Orchestrator v1.0.0
# Runs all backup modules in sequence, generates manifest, sends notification.
# Usage: ./backup_master.sh [--dry-run] [--verbose] [--skip-db] [--skip-files]
# Cron:  0 2 * * * /usr/local/bin/backup-system/backup_master.sh
set -euo pipefail
trap '_on_error $LINENO "$BASH_COMMAND"' ERR

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── Error handler ─────────────────────────────────────────────────────────────
_on_error() {
    local line="$1" cmd="$2"
    local msg="Fatal error at line ${line}: ${cmd}"
    # log() may not yet be defined if error occurs during early initialisation
    if declare -f log &>/dev/null; then
        log "ERROR" "MASTER" "$msg"
    else
        echo "[ERROR] [MASTER] ${msg}" >&2
    fi
    BACKUP_STATUS="FAILED"
    FAILED_MODULES+=("MASTER")
    # _finalize → send_notify may also be undefined at this point
    if declare -f _finalize &>/dev/null; then
        _finalize
    fi
    exit 1
}

# ── Source configuration ──────────────────────────────────────────────────────
CONFIG_FILE="${SCRIPT_DIR}/config.conf"
[[ -f "$CONFIG_FILE" ]] || { echo "[FATAL] config.conf not found at ${CONFIG_FILE}" >&2; exit 1; }
# shellcheck source=config.conf
source "$CONFIG_FILE"

# ── Source modules ────────────────────────────────────────────────────────────
for _mod in backup_database backup_files backup_configs encrypt_backup \
            upload_remote cleanup_old verify_backup notify; do
    _path="${SCRIPT_DIR}/modules/${_mod}.sh"
    [[ -f "$_path" ]] || { echo "[FATAL] Module missing: ${_path}" >&2; exit 1; }
    # shellcheck disable=SC1090
    source "$_path"
done

# ── Runtime flags ─────────────────────────────────────────────────────────────
DRY_RUN=false; VERBOSE=false; SKIP_DB=false; SKIP_FILES=false; SKIP_ENCRYPT=false

for _arg in "$@"; do
    case "$_arg" in
        --dry-run)      DRY_RUN=true       ;;
        --verbose)      VERBOSE=true       ;;
        --skip-db)      SKIP_DB=true       ;;
        --skip-files)   SKIP_FILES=true    ;;
        --skip-encrypt) SKIP_ENCRYPT=true  ;;
    esac
done

# ── Colours (terminal only) ───────────────────────────────────────────────────
if [[ -t 1 ]]; then
    RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
    CYAN='\033[0;36m'; AMBER='\033[0;33m'; BOLD='\033[1m'; RESET='\033[0m'
else
    RED=''; GREEN=''; YELLOW=''; CYAN=''; AMBER=''; BOLD=''; RESET=''
fi

# ── Initialise directories ────────────────────────────────────────────────────
mkdir -p "$LOG_DIR" "$MANIFEST_DIR"

# ── Logging ───────────────────────────────────────────────────────────────────
HOSTNAME_DISPLAY="${HOSTNAME_OVERRIDE:-$(hostname -s 2>/dev/null || echo unknown)}"
BACKUP_START=$(date +%s)

log() {
    local level="$1" module="$2" msg="$3"
    local ts entry
    ts=$(date '+%Y-%m-%d %H:%M:%S')
    entry="[${ts}] [${module}] [${level}] ${msg}"
    echo "$entry" >> "$LOG_FILE"
    if [[ -t 1 ]] || $VERBOSE; then
        case "$level" in
            OK)    echo -e "${GREEN}${entry}${RESET}" ;;
            ERROR) echo -e "${RED}${BOLD}${entry}${RESET}" ;;
            WARN)  echo -e "${YELLOW}${entry}${RESET}" ;;
            INFO)  echo -e "${CYAN}${entry}${RESET}" ;;
            STEP)  echo -e "${AMBER}${BOLD}${entry}${RESET}" ;;
            *)     echo "$entry" ;;
        esac
    fi
}

# ── Concurrency lock ──────────────────────────────────────────────────────────
_acquire_lock() {
    if [[ -f "$LOCK_FILE" ]]; then
        local pid
        pid=$(cat "$LOCK_FILE" 2>/dev/null || echo 0)
        if kill -0 "$pid" 2>/dev/null; then
            echo "[FATAL] Backup already running (PID ${pid}). Lock: ${LOCK_FILE}" >&2
            exit 1
        fi
        log "WARN" "MASTER" "Stale lock file found (PID ${pid} dead). Overwriting."
    fi
    echo $$ > "$LOCK_FILE"
    trap '_release_lock; _on_error $LINENO "$BASH_COMMAND"' ERR
    trap '_release_lock' EXIT
}

_release_lock() {
    [[ -f "$LOCK_FILE" ]] && rm -f "$LOCK_FILE"
}

# ── Timeout watchdog ──────────────────────────────────────────────────────────
_start_watchdog() {
    (
        sleep "${MAX_BACKUP_DURATION:-7200}"
        echo "[FATAL] Backup exceeded max duration ${MAX_BACKUP_DURATION}s. Killing PID $$." >&2
        kill $$ 2>/dev/null
    ) &
    WATCHDOG_PID=$!
}

WATCHDOG_PID=""

_stop_watchdog() {
    [[ -n "${WATCHDOG_PID:-}" ]] && kill "$WATCHDOG_PID" 2>/dev/null || true
}

# ── Config validation ─────────────────────────────────────────────────────────
_validate_config() {
    local errors=0
    log "STEP" "CONFIG" "Validating configuration"

    [[ -d "$LOCAL_BACKUP_PATH" ]] || {
        log "WARN" "CONFIG" "LOCAL_BACKUP_PATH ${LOCAL_BACKUP_PATH} does not exist — will create"
    }

    if $ENCRYPT_ENABLED && [[ -z "$GPG_KEY_ID" ]]; then
        log "ERROR" "CONFIG" "ENCRYPT_ENABLED=true but GPG_KEY_ID is empty"
        errors=$((errors + 1))
    fi

    if $REMOTE_ENABLED && [[ "$REMOTE_TYPE" == "ssh" ]]; then
        if [[ ! -f "$REMOTE_KEY" ]]; then
            log "WARN" "CONFIG" "REMOTE_KEY ${REMOTE_KEY} not found — will try SSH agent"
        fi
    fi

    if [[ "$DB_ENABLED" == "true" ]]; then
        case "$DB_TYPE" in
            mysql)    command -v mysqldump &>/dev/null   || log "WARN" "CONFIG" "mysqldump not found" ;;
            postgres) command -v pg_dump   &>/dev/null   || log "WARN" "CONFIG" "pg_dump not found"   ;;
            mongodb)  command -v mongodump &>/dev/null   || log "WARN" "CONFIG" "mongodump not found" ;;
            *) log "ERROR" "CONFIG" "Unknown DB_TYPE '${DB_TYPE}' — must be mysql|postgres|mongodb"
               errors=$((errors + 1)) ;;
        esac
    fi

    [[ $errors -eq 0 ]] || { log "ERROR" "CONFIG" "${errors} config error(s) — aborting"; exit 2; }
    log "OK" "CONFIG" "Configuration valid"
}

# ── Create timestamped backup directory ───────────────────────────────────────
BACKUP_TS=$(date +%Y-%m-%d_%H-%M)
BACKUP_DIR="${LOCAL_BACKUP_PATH}/${BACKUP_TS}"

_create_backup_dir() {
    log "STEP" "MASTER" "Creating backup directory: ${BACKUP_DIR}"
    $DRY_RUN || mkdir -p "$BACKUP_DIR"
    log "OK" "MASTER" "Backup directory ready"
}

# ── Module runner: captures exit code, never aborts whole run ─────────────────
MODULE_RESULTS=()
FAILED_MODULES=()
BACKUP_STATUS="SUCCESS"

run_module() {
    local name="$1" fn="$2"
    shift 2
    log "STEP" "$name" "Starting module"
    local rc=0
    if $DRY_RUN; then
        log "INFO" "$name" "[DRY-RUN] skipped actual execution"
    else
        "$fn" "$@" || rc=$?
    fi
    if [[ $rc -eq 0 ]]; then
        MODULE_RESULTS+=("${name}:OK")
        log "OK" "$name" "Module completed successfully"
    else
        MODULE_RESULTS+=("${name}:FAILED(rc=${rc})")
        FAILED_MODULES+=("$name")
        BACKUP_STATUS="FAILED"
        log "ERROR" "$name" "Module failed with exit code ${rc}"
    fi
    return 0
}

# ── Generate JSON manifest ────────────────────────────────────────────────────
_generate_manifest() {
    local manifest_file="${MANIFEST_DIR}/manifest_${BACKUP_TS}.json"
    local end_ts duration_secs file_count total_size

    end_ts=$(date '+%Y-%m-%d %H:%M:%S')
    duration_secs=$(( $(date +%s) - BACKUP_START ))
    file_count=0; total_size=0

    if [[ -d "$BACKUP_DIR" ]]; then
        file_count=$(find "$BACKUP_DIR" -type f 2>/dev/null | wc -l)
        total_size=$(du -sb "$BACKUP_DIR" 2>/dev/null | awk '{print $1}' || echo 0)
    fi

    local modules_json=""
    for entry in "${MODULE_RESULTS[@]}"; do
        local mod="${entry%%:*}" status="${entry#*:}"
        modules_json+="    {\"module\": \"${mod}\", \"status\": \"${status}\"},"$'\n'
    done
    modules_json="${modules_json%,$'\n'}"

    $DRY_RUN || cat > "$manifest_file" <<JSON
{
  "backup_system": "auto-backup-recovery v${VERSION}",
  "hostname": "${HOSTNAME_DISPLAY}",
  "backup_id": "${BACKUP_TS}",
  "backup_dir": "${BACKUP_DIR}",
  "started": "$(date -d "@${BACKUP_START}" '+%Y-%m-%d %H:%M:%S')",
  "finished": "${end_ts}",
  "duration_seconds": ${duration_secs},
  "status": "${BACKUP_STATUS}",
  "file_count": ${file_count},
  "total_bytes": ${total_size},
  "encrypted": ${ENCRYPT_ENABLED},
  "remote_uploaded": ${REMOTE_ENABLED},
  "modules": [
${modules_json}
  ]
}
JSON

    log "OK" "MANIFEST" "Manifest written: ${manifest_file}"
    echo "$manifest_file"
}

# ── Finalize: manifest + notification ────────────────────────────────────────
_finalize() {
    _stop_watchdog
    local manifest_file
    manifest_file=$(_generate_manifest)
    local duration=$(( $(date +%s) - BACKUP_START ))
    if declare -f send_notify &>/dev/null; then
        $DRY_RUN || send_notify "$BACKUP_STATUS" "$BACKUP_DIR" "$duration" \
                                "${FAILED_MODULES[*]:-}" "$manifest_file"
    else
        echo "[WARN] [MASTER] send_notify not available — notification skipped" >&2
    fi
}

# ══════════════════════════════════════════════════════════════════════════════
# MAIN
# ══════════════════════════════════════════════════════════════════════════════

$DRY_RUN && {
    echo -e "${YELLOW}${BOLD}"
    echo "╔════════════════════════════════════════════════════╗"
    echo "║  DRY-RUN — no files written, no remote transfers  ║"
    echo "╚════════════════════════════════════════════════════╝"
    echo -e "${RESET}"
}

echo -e "${BOLD}"
cat <<'BANNER'
╔══════════════════════════════════════════════════════════════╗
║        Automated Backup & Recovery System  v1.0.0            ║
║        RHEL 9 / Rocky Linux / Ubuntu Server                  ║
╚══════════════════════════════════════════════════════════════╝
BANNER
echo -e "${RESET}"

_acquire_lock
_start_watchdog
_validate_config
_create_backup_dir

log "INFO" "MASTER" "=== Backup started on ${HOSTNAME_DISPLAY} (${BACKUP_TS}) ==="

# ── Step 1: Database backup ───────────────────────────────────────────────────
if [[ "${DB_ENABLED:-true}" == "true" ]] && ! $SKIP_DB; then
    run_module "DATABASE" run_backup_database "$BACKUP_DIR"
else
    log "INFO" "DATABASE" "Skipped (DB_ENABLED=false or --skip-db)"
fi

# ── Step 2: Files backup ──────────────────────────────────────────────────────
if [[ "${FILES_ENABLED:-true}" == "true" ]] && ! $SKIP_FILES; then
    run_module "FILES" run_backup_files "$BACKUP_DIR"
else
    log "INFO" "FILES" "Skipped (FILES_ENABLED=false or --skip-files)"
fi

# ── Step 3: Config backup ─────────────────────────────────────────────────────
if [[ "${CONFIGS_ENABLED:-true}" == "true" ]]; then
    run_module "CONFIGS" run_backup_configs "$BACKUP_DIR"
fi

# ── Step 4: Verify checksums ──────────────────────────────────────────────────
run_module "VERIFY" run_verify_backup "$BACKUP_DIR"

# ── Step 5: Encrypt ───────────────────────────────────────────────────────────
if [[ "${ENCRYPT_ENABLED:-false}" == "true" ]] && ! $SKIP_ENCRYPT; then
    run_module "ENCRYPT" run_encrypt_backup "$BACKUP_DIR"
else
    log "INFO" "ENCRYPT" "Skipped (ENCRYPT_ENABLED=false)"
fi

# ── Step 6: Upload to remote ──────────────────────────────────────────────────
if [[ "${REMOTE_ENABLED:-false}" == "true" ]]; then
    run_module "UPLOAD" run_upload_remote "$BACKUP_DIR"
else
    log "INFO" "UPLOAD" "Skipped (REMOTE_ENABLED=false)"
fi

# ── Step 7: Cleanup old backups ───────────────────────────────────────────────
run_module "CLEANUP" run_cleanup_old

# ── Summary ───────────────────────────────────────────────────────────────────
log "INFO" "MASTER" "=== Backup completed: ${BACKUP_STATUS} — ${#MODULE_RESULTS[@]} modules ==="

_finalize

[[ "$BACKUP_STATUS" == "SUCCESS" ]] && exit 0 || exit 1
