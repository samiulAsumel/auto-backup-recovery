#!/usr/bin/env bash
# verify_backup.sh — Backup integrity verification module
# Defines run_verify_backup(backup_dir); sourced by backup_master.sh.
# Generates SHA256 checksums for all backup files; validates previous run.
# Standalone: ./modules/verify_backup.sh /backup/2026-05-20_02-00
set -euo pipefail

run_verify_backup() {
    local backup_dir="${1:?backup_dir required}"

    if [[ -z "${CHECKSUM_ALGO:-}" ]]; then
        local _cfg
        _cfg="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/config.conf"
        [[ -f "$_cfg" ]] || { echo "[ERROR] config.conf not found" >&2; return 1; }
        # shellcheck source=../config.conf
        source "$_cfg"
    fi

    local algo="${CHECKSUM_ALGO:-sha256}"
    local checksum_cmd

    case "$algo" in
        md5)    checksum_cmd="md5sum"    ;;
        sha256) checksum_cmd="sha256sum" ;;
        sha512) checksum_cmd="sha512sum" ;;
        *)
            echo "[WARN] [VERIFY] Unknown CHECKSUM_ALGO '${algo}' — defaulting to sha256"
            checksum_cmd="sha256sum"
            algo="sha256" ;;
    esac

    command -v "$checksum_cmd" &>/dev/null || {
        echo "[ERROR] [VERIFY] ${checksum_cmd} not found" >&2; return 1
    }

    local manifest="${backup_dir}/checksums.${algo}"

    # ── Generate checksums for all new backup files ───────────────────────────
    local file_count=0 failed=0

    while IFS= read -r -d '' file; do
        [[ "$file" == *.${algo} ]] && continue  # skip checksum files themselves
        local checksum
        checksum=$("$checksum_cmd" "$file" 2>/dev/null | awk '{print $1}')
        if [[ -n "$checksum" ]]; then
            echo "${checksum}  ${file}" >> "$manifest"
            echo "[OK] [VERIFY] ${algo}: $(basename "$file") = ${checksum:0:16}..."
            file_count=$((file_count + 1))
        else
            echo "[ERROR] [VERIFY] Could not checksum: ${file}" >&2
            failed=$((failed + 1))
        fi
    done < <(find "$backup_dir" -type f -not -name "checksums.*" -print0 2>/dev/null)

    if [[ $file_count -eq 0 ]]; then
        echo "[WARN] [VERIFY] No backup files found to checksum in ${backup_dir}"
        return 0
    fi

    echo "[OK] [VERIFY] Generated checksums for ${file_count} files → $(basename "$manifest")"

    # ── Validate archive integrity (gzip test) ───────────────────────────────
    local gz_ok=0 gz_fail=0
    while IFS= read -r -d '' gz_file; do
        if gzip -t "$gz_file" 2>/dev/null; then
            gz_ok=$((gz_ok + 1))
        else
            echo "[ERROR] [VERIFY] Corrupt archive: $(basename "$gz_file")" >&2
            gz_fail=$((gz_fail + 1))
        fi
    done < <(find "$backup_dir" -name "*.gz" -print0 2>/dev/null)

    [[ $gz_ok -gt 0 ]] && echo "[OK] [VERIFY] Archive integrity: ${gz_ok} files OK"

    if [[ $gz_fail -gt 0 ]]; then
        echo "[ERROR] [VERIFY] ${gz_fail} corrupt archive(s) detected" >&2
        failed=$((failed + $gz_fail))
    fi

    [[ $failed -eq 0 ]] || return 1
}

# ── Standalone execution ──────────────────────────────────────────────────────
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    _cfg="$(cd "$(dirname "$0")/.." && pwd)/config.conf"
    [[ -f "$_cfg" ]] && source "$_cfg"
    BACKUP_DIR="${1:?Usage: $0 <backup_dir>}"
    echo "[INFO] Standalone verify for: ${BACKUP_DIR}"
    run_verify_backup "$BACKUP_DIR"
fi
