#!/usr/bin/env bash
# upload_remote.sh — Remote storage upload module (SSH/rsync, S3, FTP)
# Defines run_upload_remote(backup_dir); sourced by backup_master.sh.
# Standalone: ./modules/upload_remote.sh /backup/2026-05-20_02-00
set -euo pipefail

run_upload_remote() {
    local backup_dir="${1:?backup_dir required}"

    if [[ -z "${REMOTE_TYPE:-}" ]]; then
        local _cfg
        _cfg="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/config.conf"
        [[ -f "$_cfg" ]] || { echo "[ERROR] config.conf not found" >&2; return 1; }
        # shellcheck source=../config.conf
        source "$_cfg"
    fi

    case "${REMOTE_TYPE,,}" in
        ssh)  _upload_ssh  "$backup_dir" ;;
        s3)   _upload_s3   "$backup_dir" ;;
        ftp)  _upload_ftp  "$backup_dir" ;;
        *)
            echo "[ERROR] [UPLOAD] Unknown REMOTE_TYPE '${REMOTE_TYPE}'. Use: ssh | s3 | ftp" >&2
            return 1 ;;
    esac
}

# ── SSH/rsync upload ──────────────────────────────────────────────────────────
_upload_ssh() {
    local backup_dir="$1"
    command -v rsync &>/dev/null || { echo "[ERROR] [UPLOAD] rsync not found" >&2; return 1; }

    local remote_dest="${REMOTE_USER}@${REMOTE_HOST}:${REMOTE_PATH}/"
    local start_time; start_time=$(date +%s)

    local ssh_args=(-e "ssh -p ${REMOTE_PORT:-22} -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=30")
    [[ -n "${REMOTE_KEY:-}" && -f "${REMOTE_KEY}" ]] && \
        ssh_args=(-e "ssh -p ${REMOTE_PORT:-22} -i ${REMOTE_KEY} -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=30")

    echo "[INFO] [UPLOAD] rsync → ${REMOTE_HOST}:${REMOTE_PATH}/"

    # Ensure remote directory exists
    ssh -p "${REMOTE_PORT:-22}" ${REMOTE_KEY:+-i "$REMOTE_KEY"} \
        -o BatchMode=yes -o ConnectTimeout=30 \
        "${REMOTE_USER}@${REMOTE_HOST}" \
        "mkdir -p '${REMOTE_PATH}/$(basename "$backup_dir")'" 2>/dev/null || {
        echo "[WARN] [UPLOAD] Could not pre-create remote dir — rsync will attempt anyway"
    }

    if rsync \
        -az \
        --progress \
        --stats \
        --checksum \
        "${ssh_args[@]}" \
        "$backup_dir/" \
        "${remote_dest}$(basename "$backup_dir")/" \
        2>/dev/null; then
        local elapsed=$(( $(date +%s) - start_time ))
        local size; size=$(du -sh "$backup_dir" 2>/dev/null | awk '{print $1}')
        echo "[OK] [UPLOAD] rsync complete — ${size} transferred in ${elapsed}s"
    else
        echo "[ERROR] [UPLOAD] rsync failed to ${REMOTE_HOST}" >&2
        return 1
    fi
}

# ── AWS S3 upload ─────────────────────────────────────────────────────────────
_upload_s3() {
    local backup_dir="$1"
    command -v aws &>/dev/null || { echo "[ERROR] [UPLOAD] aws CLI not found (install awscli)" >&2; return 1; }

    local s3_dest="s3://${S3_BUCKET}/${S3_PREFIX:-backups}/$(basename "$backup_dir")/"
    local start_time; start_time=$(date +%s)

    echo "[INFO] [UPLOAD] S3 sync → ${s3_dest}"

    local aws_args=(
        s3 sync "$backup_dir/" "$s3_dest"
        --storage-class "${S3_STORAGE_CLASS:-STANDARD_IA}"
        --region "${S3_REGION:-us-east-1}"
        --only-show-errors
    )

    if aws "${aws_args[@]}" 2>/dev/null; then
        local elapsed=$(( $(date +%s) - start_time ))
        local size; size=$(du -sh "$backup_dir" 2>/dev/null | awk '{print $1}')
        echo "[OK] [UPLOAD] S3 sync complete — ${size} in ${elapsed}s → ${s3_dest}"
    else
        echo "[ERROR] [UPLOAD] aws s3 sync failed to ${S3_BUCKET}" >&2
        return 1
    fi
}

# ── FTP upload ────────────────────────────────────────────────────────────────
_upload_ftp() {
    local backup_dir="$1"
    command -v curl &>/dev/null || { echo "[ERROR] [UPLOAD] curl not found" >&2; return 1; }

    local failed=0
    local remote_base="ftp://${REMOTE_HOST}${REMOTE_PATH}/$(basename "$backup_dir")/"

    echo "[INFO] [UPLOAD] FTP upload → ${remote_base}"

    while IFS= read -r -d '' file; do
        local fname; fname=$(basename "$file")
        if curl -s --ftp-create-dirs \
            --user "${REMOTE_USER}:${REMOTE_PASS:-}" \
            -T "$file" \
            "${remote_base}${fname}" 2>/dev/null; then
            echo "[OK] [UPLOAD] FTP: ${fname} uploaded"
        else
            echo "[ERROR] [UPLOAD] FTP failed for: ${fname}" >&2
            failed=$((failed + 1))
        fi
    done < <(find "$backup_dir" -type f -print0 2>/dev/null)

    [[ $failed -eq 0 ]] || return 1
}

# ── Standalone execution ──────────────────────────────────────────────────────
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    _cfg="$(cd "$(dirname "$0")/.." && pwd)/config.conf"
    [[ -f "$_cfg" ]] && source "$_cfg"
    BACKUP_DIR="${1:?Usage: $0 <backup_dir>}"
    echo "[INFO] Standalone upload for: ${BACKUP_DIR}"
    run_upload_remote "$BACKUP_DIR"
fi
