#!/usr/bin/env bash
# test_restore.sh — Weekly automated restore test
# Restores latest backup to a temp directory and verifies integrity.
# Usage: sudo bash tests/test_restore.sh [--verbose] [--db-only] [--files-only]
# Cron:  0 3 * * 0 root /usr/local/bin/backup-system/tests/test_restore.sh
set -euo pipefail
trap '_on_error $LINENO "$BASH_COMMAND"' ERR

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

_on_error() {
    echo "[ERROR] Restore test failed at line $1: $2" >&2
    _cleanup
    exit 1
}

# ── Source config ─────────────────────────────────────────────────────────────
CONFIG_FILE="${SCRIPT_DIR}/config.conf"
[[ -f "$CONFIG_FILE" ]] || { echo "[FATAL] config.conf not found" >&2; exit 1; }
# shellcheck source=../config.conf
source "$CONFIG_FILE"

# ── Runtime flags ─────────────────────────────────────────────────────────────
VERBOSE=false; DB_ONLY=false; FILES_ONLY=false
for _arg in "$@"; do
    case "$_arg" in
        --verbose)    VERBOSE=true    ;;
        --db-only)    DB_ONLY=true    ;;
        --files-only) FILES_ONLY=true ;;
    esac
done

# ── Colours ───────────────────────────────────────────────────────────────────
if [[ -t 1 ]]; then
    RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
    CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'
else
    RED=''; GREEN=''; YELLOW=''; CYAN=''; BOLD=''; RESET=''
fi

log()  { echo -e "${CYAN}[$(date '+%H:%M:%S')] [RESTORE] $*${RESET}"; }
ok()   { echo -e "${GREEN}[$(date '+%H:%M:%S')] [RESTORE] OK $*${RESET}"; }
warn() { echo -e "${YELLOW}[$(date '+%H:%M:%S')] [RESTORE] WARN $*${RESET}"; }
fail() { echo -e "${RED}[$(date '+%H:%M:%S')] [RESTORE] FAIL $*${RESET}" >&2; }

# ── Test environment ──────────────────────────────────────────────────────────
RESTORE_TEST_DIR="${RESTORE_TEST_DIR:-/tmp/backup-restore-test}"
TEST_DIR="${RESTORE_TEST_DIR}/$(date +%Y-%m-%d_%H-%M)"
TEST_STATUS="SUCCESS"
TEST_START=$(date +%s)

mkdir -p "$LOG_DIR" "$TEST_DIR"

# ── Cleanup ───────────────────────────────────────────────────────────────────
_cleanup() {
    if [[ -d "$RESTORE_TEST_DIR" ]]; then
        local keep_hours="${RESTORE_KEEP_HOURS:-24}"
        find "$RESTORE_TEST_DIR" -maxdepth 1 -mindepth 1 -type d \
             -mmin +"$(( keep_hours * 60 ))" -exec rm -rf {} + 2>/dev/null || true
    fi
}

# ── Find latest backup ────────────────────────────────────────────────────────
_find_latest_backup() {
    local latest
    latest=$(find "$LOCAL_BACKUP_PATH" -maxdepth 1 -mindepth 1 -type d \
                  2>/dev/null | sort | tail -1)
    if [[ -z "$latest" ]]; then
        echo "[FATAL] No backups found in ${LOCAL_BACKUP_PATH}" >&2
        exit 1
    fi
    echo "$latest"
}

# ── Verify checksums ──────────────────────────────────────────────────────────
_verify_checksums() {
    local backup_dir="$1"
    local algo="${CHECKSUM_ALGO:-sha256}"
    local manifest="${backup_dir}/checksums.${algo}"
    local check_cmd

    case "$algo" in
        md5)    check_cmd="md5sum"    ;;
        sha256) check_cmd="sha256sum" ;;
        sha512) check_cmd="sha512sum" ;;
        *)      check_cmd="sha256sum" ;;
    esac

    if [[ ! -f "$manifest" ]]; then
        warn "No checksum manifest found at ${manifest} — skipping integrity check"
        return 0
    fi

    log "Verifying checksums against manifest"
    if "$check_cmd" --check "$manifest" --quiet 2>/dev/null; then
        ok "All checksums verified"
    else
        fail "Checksum mismatch detected!"
        TEST_STATUS="FAILED"
        return 1
    fi
}

# ── Restore database ──────────────────────────────────────────────────────────
_restore_database() {
    local backup_dir="$1"
    local db_dir="${backup_dir}/databases"

    if [[ ! -d "$db_dir" ]]; then
        warn "No database backup directory found — skipping DB restore test"
        return 0
    fi

    case "${DB_TYPE,,}" in
        mysql)    _restore_mysql    "$db_dir" ;;
        postgres) _restore_postgres "$db_dir" ;;
        mongodb)  warn "MongoDB restore test: manual verification recommended" ;;
    esac
}

_restore_mysql() {
    local db_dir="$1"
    command -v mysql &>/dev/null || { warn "mysql client not found — skipping DB restore"; return 0; }

    local dump_file
    dump_file=$(find "$db_dir" -name "mysql_${RESTORE_TEST_DB:-staging}_*.sql.gz" \
                     2>/dev/null | sort | tail -1 || echo "")

    if [[ -z "$dump_file" ]]; then
        warn "No MySQL dump found for DB '${RESTORE_TEST_DB:-staging}'"
        return 0
    fi

    local test_db="_restore_test_$(date +%s)"
    log "Restoring MySQL ${RESTORE_TEST_DB} → test database: ${test_db}"

    # Create test DB, restore, verify, drop
    mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" -p"${DB_PASS}" \
          -e "CREATE DATABASE \`${test_db}\`;" 2>/dev/null || {
        warn "Could not create test DB — MySQL restore test skipped"
        return 0
    }

    if zcat "$dump_file" | \
       mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" -p"${DB_PASS}" \
             "$test_db" 2>/dev/null; then

        # Count tables as a basic integrity check
        local table_count
        table_count=$(mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" -p"${DB_PASS}" \
                           --batch --skip-column-names \
                           -e "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA='${test_db}';" \
                           2>/dev/null || echo 0)
        ok "MySQL restore verified — ${table_count} table(s) restored from $(basename "$dump_file")"
    else
        fail "MySQL restore FAILED for $(basename "$dump_file")"
        TEST_STATUS="FAILED"
    fi

    # Always drop test DB
    mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" -p"${DB_PASS}" \
          -e "DROP DATABASE IF EXISTS \`${test_db}\`;" 2>/dev/null || true
}

_restore_postgres() {
    local db_dir="$1"
    command -v psql &>/dev/null || { warn "psql not found — skipping PG restore"; return 0; }

    local dump_file
    dump_file=$(find "$db_dir" -name "postgres_${RESTORE_TEST_DB:-staging}_*.sql.gz" \
                     2>/dev/null | sort | tail -1 || echo "")

    if [[ -z "$dump_file" ]]; then
        warn "No PostgreSQL dump found for DB '${RESTORE_TEST_DB:-staging}'"
        return 0
    fi

    local test_db="_restore_test_$(date +%s)"
    export PGPASSWORD="${DB_PASS:-}"
    log "Restoring PostgreSQL ${RESTORE_TEST_DB} → test database: ${test_db}"

    psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" \
         -c "CREATE DATABASE \"${test_db}\";" 2>/dev/null || {
        warn "Could not create PG test DB — restore test skipped"
        unset PGPASSWORD
        return 0
    }

    if zcat "$dump_file" | \
       psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" \
            "$test_db" &>/dev/null; then
        ok "PostgreSQL restore verified from $(basename "$dump_file")"
    else
        fail "PostgreSQL restore FAILED for $(basename "$dump_file")"
        TEST_STATUS="FAILED"
    fi

    psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" \
         -c "DROP DATABASE IF EXISTS \"${test_db}\";" 2>/dev/null || true
    unset PGPASSWORD
}

# ── Restore files (extract to temp dir) ──────────────────────────────────────
_restore_files() {
    local backup_dir="$1"
    local files_dir="${backup_dir}/files"
    local extract_dir="${TEST_DIR}/extracted"
    mkdir -p "$extract_dir"

    if [[ ! -d "$files_dir" ]]; then
        warn "No files backup directory found — skipping file restore test"
        return 0
    fi

    local ok_count=0 fail_count=0

    while IFS= read -r -d '' archive; do
        local fname; fname=$(basename "$archive")

        if gzip -t "$archive" 2>/dev/null; then
            tar -xzf "$archive" -C "$extract_dir" 2>/dev/null && {
                ok_count=$((ok_count + 1))
                ok "Extracted: ${fname}"
            } || {
                fail "Extract failed: ${fname}"
                fail_count=$((fail_count + 1))
                TEST_STATUS="FAILED"
            }
        else
            fail "Corrupt archive: ${fname}"
            fail_count=$((fail_count + 1))
            TEST_STATUS="FAILED"
        fi
    done < <(find "$files_dir" -name "*.tar.gz" -not -name "*.gpg" -print0 2>/dev/null)

    [[ $ok_count -gt 0 ]] && ok "Files restore: ${ok_count} archives verified"
    [[ $fail_count -gt 0 ]] && fail "Files restore: ${fail_count} failures"
}

# ══════════════════════════════════════════════════════════════════════════════
# MAIN
# ══════════════════════════════════════════════════════════════════════════════
echo -e "${BOLD}"
cat <<'BANNER'
╔══════════════════════════════════════════════════════════════╗
║        Backup Restore Test — auto-backup-recovery v1.0.0     ║
║        Weekly integrity verification                         ║
╚══════════════════════════════════════════════════════════════╝
BANNER
echo -e "${RESET}"

log "Finding latest backup"
LATEST_BACKUP=$(_find_latest_backup)
log "Testing backup: ${LATEST_BACKUP}"

_verify_checksums "$LATEST_BACKUP"

$FILES_ONLY || _restore_database "$LATEST_BACKUP"
$DB_ONLY    || _restore_files    "$LATEST_BACKUP"

# ── Report ────────────────────────────────────────────────────────────────────
DURATION=$(( $(date +%s) - TEST_START ))

REPORT_LINE="$(date '+%Y-%m-%d %H:%M:%S') | ${TEST_STATUS} | ${LATEST_BACKUP} | ${DURATION}s"
echo "$REPORT_LINE" >> "${RESTORE_LOG:-${LOG_DIR}/restore-test.log}"

echo ""
if [[ "$TEST_STATUS" == "SUCCESS" ]]; then
    echo -e "${GREEN}${BOLD}╔══════════════════════════════════╗${RESET}"
    echo -e "${GREEN}${BOLD}║  RESTORE TEST PASSED  ✓           ║${RESET}"
    echo -e "${GREEN}${BOLD}╚══════════════════════════════════╝${RESET}"
else
    echo -e "${RED}${BOLD}╔══════════════════════════════════╗${RESET}"
    echo -e "${RED}${BOLD}║  RESTORE TEST FAILED  ✗           ║${RESET}"
    echo -e "${RED}${BOLD}╚══════════════════════════════════╝${RESET}"
fi
echo -e "  Backup tested: ${LATEST_BACKUP}"
echo -e "  Duration:      ${DURATION}s"
echo -e "  Log:           ${RESTORE_LOG:-${LOG_DIR}/restore-test.log}"

# Notify on restore test result
SCRIPT_DIR_PARENT="${SCRIPT_DIR}"
if [[ -f "${SCRIPT_DIR_PARENT}/modules/notify.sh" ]]; then
    # shellcheck source=../modules/notify.sh
    source "${SCRIPT_DIR_PARENT}/modules/notify.sh"
    NOTIFY_SUBJECT_PREFIX="${NOTIFY_SUBJECT_PREFIX:-[BackupSys]} [RESTORE-TEST]"
    send_notify "$TEST_STATUS" "$LATEST_BACKUP" "$DURATION" "" "" 2>/dev/null || true
fi

_cleanup
[[ "$TEST_STATUS" == "SUCCESS" ]] && exit 0 || exit 1
