#!/usr/bin/env bash
# backup_configs.sh — System configuration backup module
# Defines run_backup_configs(backup_dir); sourced by backup_master.sh.
# Backs up /etc subdirs and specific config files as a single archive.
# Standalone: ./modules/backup_configs.sh /backup/2026-05-20_02-00
set -euo pipefail

run_backup_configs() {
    local backup_dir="${1:?backup_dir required}"

    if [[ -z "${CONFIG_DIRS:-}" ]]; then
        local _cfg
        _cfg="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/config.conf"
        [[ -f "$_cfg" ]] || { echo "[ERROR] config.conf not found" >&2; return 1; }
        # shellcheck source=../config.conf
        source "$_cfg"
    fi

    local cfg_dir="${backup_dir}/configs"
    mkdir -p "$cfg_dir"

    local ts; ts=$(date +%Y-%m-%d_%H%M)
    local out="${cfg_dir}/system_configs_${ts}.tar.gz"

    # Build the list of existing paths
    local existing_paths=()
    for path in $CONFIG_DIRS; do
        if [[ -e "$path" ]]; then
            existing_paths+=("$path")
        else
            echo "[WARN] [CONFIGS] Config path not found, skipping: ${path}"
        fi
    done

    if [[ ${#existing_paths[@]} -eq 0 ]]; then
        echo "[WARN] [CONFIGS] No config paths found — skipping config backup"
        return 0
    fi

    echo "[INFO] [CONFIGS] Archiving ${#existing_paths[@]} config path(s)"

    if nice -n "${NICE_LEVEL:-10}" tar \
        --warning=no-file-changed \
        --ignore-failed-read \
        -czf "$out" \
        "${existing_paths[@]}" 2>/dev/null; then
        local size; size=$(du -sh "$out" 2>/dev/null | awk '{print $1}')
        echo "[OK] [CONFIGS] System configs → $(basename "$out") (${size})"
        echo "[INFO] [CONFIGS] Archived paths: ${existing_paths[*]}"
    else
        local rc=$?
        if [[ $rc -eq 1 ]]; then
            echo "[WARN] [CONFIGS] Archived with warnings (some files may be restricted)"
        else
            echo "[ERROR] [CONFIGS] tar failed (rc=${rc})" >&2
            return 1
        fi
    fi
}

# ── Standalone execution ──────────────────────────────────────────────────────
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    _cfg="$(cd "$(dirname "$0")/.." && pwd)/config.conf"
    [[ -f "$_cfg" ]] && source "$_cfg"
    BACKUP_DIR="${1:-/tmp/backup-test-$(date +%s)}"
    mkdir -p "$BACKUP_DIR"
    echo "[INFO] Standalone config backup to: ${BACKUP_DIR}"
    run_backup_configs "$BACKUP_DIR"
fi
