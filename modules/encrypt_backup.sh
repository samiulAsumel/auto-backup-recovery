#!/usr/bin/env bash
# encrypt_backup.sh — GPG encryption module
# Defines run_encrypt_backup(backup_dir); sourced by backup_master.sh.
# Encrypts all .gz/.tar.gz files with GPG; deletes originals after verification.
# Standalone: ./modules/encrypt_backup.sh /backup/2026-05-20_02-00
set -euo pipefail

run_encrypt_backup() {
    local backup_dir="${1:?backup_dir required}"

    if [[ -z "${GPG_KEY_ID:-}" ]]; then
        local _cfg
        _cfg="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/config.conf"
        [[ -f "$_cfg" ]] || { echo "[ERROR] config.conf not found" >&2; return 1; }
        # shellcheck source=../config.conf
        source "$_cfg"
    fi

    command -v gpg &>/dev/null || { echo "[ERROR] [ENCRYPT] gpg not found" >&2; return 1; }

    # Validate GPG key exists in keyring
    if ! gpg --list-keys "$GPG_KEY_ID" &>/dev/null; then
        echo "[ERROR] [ENCRYPT] GPG key not found in keyring: ${GPG_KEY_ID}" >&2
        echo "[INFO]  [ENCRYPT] Import key with: gpg --import <keyfile>" >&2
        return 1
    fi

    local encrypted=0 failed=0

    while IFS= read -r -d '' src; do
        local dst="${src}.gpg"
        echo "[INFO] [ENCRYPT] Encrypting: $(basename "$src")"

        local gpg_args=(
            --batch
            --yes
            --trust-model always
            --recipient "$GPG_KEY_ID"
            --output "$dst"
            --encrypt "$src"
        )

        # Optional symmetric passphrase in addition to key
        if [[ -n "${GPG_PASSPHRASE:-}" ]]; then
            gpg_args=(
                --batch
                --yes
                --trust-model always
                --passphrase "$GPG_PASSPHRASE"
                --recipient "$GPG_KEY_ID"
                --output "$dst"
                --encrypt "$src"
            )
        fi

        if gpg "${gpg_args[@]}" 2>/dev/null; then
            # Verify encrypted file exists and has size > 0
            if [[ -s "$dst" ]]; then
                local size; size=$(du -sh "$dst" 2>/dev/null | awk '{print $1}')
                echo "[OK] [ENCRYPT] $(basename "$src") → $(basename "$dst") (${size})"
                encrypted=$((encrypted + 1))

                # Delete original only after confirmed encryption
                if [[ "${DELETE_AFTER_ENCRYPT:-true}" == "true" ]]; then
                    rm -f "$src"
                    echo "[INFO] [ENCRYPT] Original deleted: $(basename "$src")"
                fi
            else
                echo "[ERROR] [ENCRYPT] Encrypted file empty or missing: ${dst}" >&2
                [[ -f "$dst" ]] && rm -f "$dst"
                failed=$((failed + 1))
            fi
        else
            echo "[ERROR] [ENCRYPT] GPG encryption failed for: $(basename "$src")" >&2
            [[ -f "$dst" ]] && rm -f "$dst"
            failed=$((failed + 1))
        fi
    done < <(find "$backup_dir" \( -name "*.tar.gz" -o -name "*.sql.gz" -o -name "*.gz" \) \
                -not -name "*.gpg" -print0 2>/dev/null)

    if [[ $encrypted -eq 0 && $failed -eq 0 ]]; then
        echo "[INFO] [ENCRYPT] No files found to encrypt in ${backup_dir}"
        return 0
    fi

    echo "[OK] [ENCRYPT] Encrypted: ${encrypted} file(s)"
    [[ $failed -gt 0 ]] && { echo "[ERROR] [ENCRYPT] Failed: ${failed} file(s)" >&2; return 1; }
    return 0
}

# ── Standalone execution ──────────────────────────────────────────────────────
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    _cfg="$(cd "$(dirname "$0")/.." && pwd)/config.conf"
    [[ -f "$_cfg" ]] && source "$_cfg"
    BACKUP_DIR="${1:?Usage: $0 <backup_dir>}"
    echo "[INFO] Standalone encrypt for: ${BACKUP_DIR}"
    run_encrypt_backup "$BACKUP_DIR"
fi
