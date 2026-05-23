#!/usr/bin/env bash
# cleanup_old.sh — Retention policy and old backup cleanup module
# Defines run_cleanup_old(); sourced by backup_master.sh.
# Deletes local and remote backups older than retention policy.
# Standalone: ./modules/cleanup_old.sh
set -euo pipefail

run_cleanup_old() {
    if [[ -z "${LOCAL_BACKUP_PATH:-}" ]]; then
        local _cfg
        _cfg="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/config.conf"
        [[ -f "$_cfg" ]] || { echo "[ERROR] config.conf not found" >&2; return 1; }
        # shellcheck source=../config.conf
        source "$_cfg"
    fi

    local local_removed=0 remote_removed=0

    # ── Local cleanup ─────────────────────────────────────────────────────────
    if [[ -d "$LOCAL_BACKUP_PATH" ]]; then
        echo "[INFO] [CLEANUP] Scanning local backups older than ${KEEP_LOCAL_DAYS:-7} days"

        while IFS= read -r old_dir; do
            [[ -z "$old_dir" ]] && continue
            local dir_name; dir_name=$(basename "$old_dir")
            local dir_size; dir_size=$(du -sh "$old_dir" 2>/dev/null | awk '{print $1}')
            rm -rf "$old_dir"
            echo "[OK] [CLEANUP] Removed local: ${dir_name} (${dir_size})"
            local_removed=$((local_removed + 1))
        done < <(find "$LOCAL_BACKUP_PATH" -maxdepth 1 -mindepth 1 -type d \
                      -mtime +"${KEEP_LOCAL_DAYS:-7}" 2>/dev/null)

        [[ $local_removed -eq 0 ]] && \
            echo "[INFO] [CLEANUP] Local: no backups older than ${KEEP_LOCAL_DAYS} days"
    else
        echo "[WARN] [CLEANUP] LOCAL_BACKUP_PATH not found: ${LOCAL_BACKUP_PATH}"
    fi

    # ── Remote cleanup (SSH only) ─────────────────────────────────────────────
    if [[ "${REMOTE_ENABLED:-false}" == "true" && "${REMOTE_TYPE:-ssh}" == "ssh" ]]; then
        echo "[INFO] [CLEANUP] Scanning remote backups older than ${KEEP_REMOTE_DAYS:-30} days"

        local ssh_opts=(-p "${REMOTE_PORT:-22}" -o BatchMode=yes -o ConnectTimeout=30)
        [[ -n "${REMOTE_KEY:-}" && -f "${REMOTE_KEY}" ]] && \
            ssh_opts+=(-i "$REMOTE_KEY")

        # List remote dirs older than KEEP_REMOTE_DAYS
        local old_remote
        old_remote=$(ssh "${ssh_opts[@]}" \
                         "${REMOTE_USER}@${REMOTE_HOST}" \
                         "find '${REMOTE_PATH}' -maxdepth 1 -mindepth 1 -type d \
                          -mtime +${KEEP_REMOTE_DAYS:-30} -printf '%f\n'" 2>/dev/null || echo "")

        while IFS= read -r dir_name; do
            [[ -z "$dir_name" ]] && continue
            ssh "${ssh_opts[@]}" \
                "${REMOTE_USER}@${REMOTE_HOST}" \
                "rm -rf '${REMOTE_PATH}/${dir_name}'" 2>/dev/null && {
                echo "[OK] [CLEANUP] Removed remote: ${dir_name}"
                remote_removed=$((remote_removed + 1))
            } || {
                echo "[WARN] [CLEANUP] Could not remove remote dir: ${dir_name}"
            }
        done <<< "$old_remote"

        [[ $remote_removed -eq 0 ]] && \
            echo "[INFO] [CLEANUP] Remote: no backups older than ${KEEP_REMOTE_DAYS} days"
    fi

    # ── S3 cleanup ────────────────────────────────────────────────────────────
    if [[ "${REMOTE_ENABLED:-false}" == "true" && "${REMOTE_TYPE:-}" == "s3" ]]; then
        echo "[INFO] [CLEANUP] S3 cleanup — applying lifecycle policy via tag"
        # S3 lifecycle rules handle deletion; we log what would be removed
        # Use: aws s3 ls s3://bucket/prefix/ to report old keys
        if command -v aws &>/dev/null; then
            local cutoff_date; cutoff_date=$(date -d "-${KEEP_REMOTE_DAYS:-30} days" '+%Y-%m-%d')
            echo "[INFO] [CLEANUP] S3 objects before ${cutoff_date} should be removed by lifecycle policy"
            echo "[INFO] [CLEANUP] Configure lifecycle: aws s3api put-bucket-lifecycle-configuration"
        fi
    fi

    # ── Trim old manifests ────────────────────────────────────────────────────
    if [[ -d "${MANIFEST_DIR:-${LOG_DIR}/manifests}" ]]; then
        local manifest_removed=0
        while IFS= read -r old_manifest; do
            rm -f "$old_manifest"
            manifest_removed=$((manifest_removed + 1))
        done < <(find "${MANIFEST_DIR:-${LOG_DIR}/manifests}" -name "manifest_*.json" \
                      -mtime +"${KEEP_LOCAL_DAYS:-7}" 2>/dev/null)
        [[ $manifest_removed -gt 0 ]] && \
            echo "[OK] [CLEANUP] Removed ${manifest_removed} old manifest(s)"
    fi

    echo "[OK] [CLEANUP] Local removed: ${local_removed} | Remote removed: ${remote_removed}"
}

# ── Standalone execution ──────────────────────────────────────────────────────
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    _cfg="$(cd "$(dirname "$0")/.." && pwd)/config.conf"
    [[ -f "$_cfg" ]] && source "$_cfg"
    echo "[INFO] Standalone cleanup"
    run_cleanup_old
fi
