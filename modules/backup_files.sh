#!/usr/bin/env bash
# backup_files.sh — Directory and file backup module
# Defines run_backup_files(backup_dir); sourced by backup_master.sh.
# Standalone: ./modules/backup_files.sh /backup/2026-05-20_02-00
set -euo pipefail

run_backup_files() {
    local backup_dir="${1:?backup_dir required}"

    if [[ -z "${BACKUP_DIRS:-}" ]]; then
        local _cfg
        _cfg="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/config.conf"
        [[ -f "$_cfg" ]] || { echo "[ERROR] config.conf not found" >&2; return 1; }
        # shellcheck source=../config.conf
        source "$_cfg"
    fi

    local files_dir="${backup_dir}/files"
    mkdir -p "$files_dir"

    local ts; ts=$(date +%Y-%m-%d_%H%M)
    local failed=0

    # Build exclude flags from EXCLUDE_PATTERNS
    local exclude_args=()
    for pattern in ${EXCLUDE_PATTERNS:-*.tmp *.log *.pid}; do
        exclude_args+=(--exclude="$pattern")
    done

    for src_dir in $BACKUP_DIRS; do
        if [[ ! -e "$src_dir" ]]; then
            echo "[WARN] [FILES] Source not found, skipping: ${src_dir}" >&2
            continue
        fi

        # Flatten path: /var/www → var_www
        local safe_name; safe_name=$(echo "$src_dir" | sed 's|^/||; s|/|_|g')
        local out="${files_dir}/${safe_name}_${ts}.tar.gz"

        echo "[INFO] [FILES] Archiving: ${src_dir}"

        if nice -n "${NICE_LEVEL:-10}" tar \
            "${exclude_args[@]}" \
            --warning=no-file-changed \
            -czf "$out" \
            "$src_dir" 2>/dev/null; then
            local size; size=$(du -sh "$out" 2>/dev/null | awk '{print $1}')
            echo "[OK] [FILES] ${src_dir} → $(basename "$out") (${size})"
        else
            local rc=$?
            # tar exits 1 on "file changed during read" — treat as warning, not failure
            if [[ $rc -eq 1 ]]; then
                echo "[WARN] [FILES] ${src_dir} archived with warnings (files may have changed)"
            else
                echo "[ERROR] [FILES] tar failed (rc=${rc}) for: ${src_dir}" >&2
                failed=$((failed + 1))
            fi
        fi
    done

    [[ $failed -eq 0 ]] || return 1
}

# ── Standalone execution ──────────────────────────────────────────────────────
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    _cfg="$(cd "$(dirname "$0")/.." && pwd)/config.conf"
    [[ -f "$_cfg" ]] && source "$_cfg"
    BACKUP_DIR="${1:-/tmp/backup-test-$(date +%s)}"
    mkdir -p "$BACKUP_DIR"
    echo "[INFO] Standalone files backup to: ${BACKUP_DIR}"
    run_backup_files "$BACKUP_DIR"
fi
