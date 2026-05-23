#!/usr/bin/env bash
# backup_database.sh — Database backup module (MySQL / PostgreSQL / MongoDB)
# Defines run_backup_database(backup_dir); sourced by backup_master.sh.
# Standalone: ./modules/backup_database.sh /backup/2026-05-20_02-00
set -euo pipefail

run_backup_database() {
    local backup_dir="${1:?backup_dir required}"

    if [[ -z "${DB_TYPE:-}" ]]; then
        local _cfg
        _cfg="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/config.conf"
        [[ -f "$_cfg" ]] || { echo "[ERROR] config.conf not found" >&2; return 1; }
        # shellcheck source=../config.conf
        source "$_cfg"
    fi

    local db_dir="${backup_dir}/databases"
    mkdir -p "$db_dir"

    case "${DB_TYPE,,}" in
        mysql)    _backup_mysql    "$db_dir" ;;
        postgres) _backup_postgres "$db_dir" ;;
        mongodb)  _backup_mongodb  "$db_dir" ;;
        *)
            echo "[ERROR] Unknown DB_TYPE '${DB_TYPE}'. Use: mysql | postgres | mongodb" >&2
            return 1 ;;
    esac
}

# ── MySQL backup ──────────────────────────────────────────────────────────────
_backup_mysql() {
    local db_dir="$1"
    command -v mysqldump &>/dev/null || { echo "[ERROR] mysqldump not found" >&2; return 1; }

    local ts; ts=$(date +%Y-%m-%d_%H%M)
    local failed=0

    # Expand "ALL" to every non-system database
    local db_list
    if [[ "${DB_NAMES:-}" == "ALL" ]]; then
        db_list=$(mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" \
                    -p"${DB_PASS}" --batch --skip-column-names \
                    -e "SHOW DATABASES;" 2>/dev/null \
                    | grep -Ev '^(information_schema|performance_schema|sys|mysql)$')
    else
        db_list="${DB_NAMES}"
    fi

    for db in $db_list; do
        local out="${db_dir}/mysql_${db}_${ts}.sql.gz"
        echo "[INFO] [DATABASE] Dumping MySQL database: ${db}"

        if mysqldump \
            -h "$DB_HOST" -P "$DB_PORT" \
            -u "$DB_USER" -p"${DB_PASS}" \
            --single-transaction \
            --routines \
            --triggers \
            --events \
            --set-gtid-purged=OFF \
            ${DB_EXTRA_OPTS:-} \
            "$db" 2>/dev/null \
            | nice -n "${NICE_LEVEL:-10}" gzip -"${COMPRESSION_LEVEL:-6}" > "$out"; then
            local size; size=$(du -sh "$out" 2>/dev/null | awk '{print $1}')
            echo "[OK] [DATABASE] MySQL ${db} → $(basename "$out") (${size})"
        else
            echo "[ERROR] [DATABASE] mysqldump failed for database: ${db}" >&2
            failed=$((failed + 1))
        fi
    done

    [[ $failed -eq 0 ]] || return 1
}

# ── PostgreSQL backup ─────────────────────────────────────────────────────────
_backup_postgres() {
    local db_dir="$1"
    command -v pg_dump &>/dev/null || { echo "[ERROR] pg_dump not found" >&2; return 1; }

    local ts; ts=$(date +%Y-%m-%d_%H%M)
    local failed=0

    export PGPASSWORD="${DB_PASS:-}"

    # Expand "ALL" using psql
    local db_list
    if [[ "${DB_NAMES:-}" == "ALL" ]]; then
        db_list=$(psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" \
                    -t -c "SELECT datname FROM pg_database WHERE datistemplate=false;" \
                    2>/dev/null | tr -d ' ' | grep -v '^$')
    else
        db_list="${DB_NAMES}"
    fi

    for db in $db_list; do
        local out="${db_dir}/postgres_${db}_${ts}.sql.gz"
        echo "[INFO] [DATABASE] Dumping PostgreSQL database: ${db}"

        if pg_dump \
            -h "$DB_HOST" -p "$DB_PORT" \
            -U "$DB_USER" \
            --format=plain \
            --no-owner \
            --no-acl \
            ${DB_EXTRA_OPTS:-} \
            "$db" 2>/dev/null \
            | nice -n "${NICE_LEVEL:-10}" gzip -"${COMPRESSION_LEVEL:-6}" > "$out"; then
            local size; size=$(du -sh "$out" 2>/dev/null | awk '{print $1}')
            echo "[OK] [DATABASE] PostgreSQL ${db} → $(basename "$out") (${size})"
        else
            echo "[ERROR] [DATABASE] pg_dump failed for database: ${db}" >&2
            failed=$((failed + 1))
        fi
    done

    unset PGPASSWORD
    [[ $failed -eq 0 ]] || return 1
}

# ── MongoDB backup ────────────────────────────────────────────────────────────
_backup_mongodb() {
    local db_dir="$1"
    command -v mongodump &>/dev/null || { echo "[ERROR] mongodump not found" >&2; return 1; }

    local ts; ts=$(date +%Y-%m-%d_%H%M)
    local failed=0

    if [[ "${DB_NAMES:-}" == "ALL" ]]; then
        local out_dir="${db_dir}/mongodb_all_${ts}"
        echo "[INFO] [DATABASE] Dumping all MongoDB databases"

        if mongodump \
            --host "${DB_HOST}:${DB_PORT}" \
            --username "$DB_USER" \
            --password "${DB_PASS}" \
            --out "$out_dir" \
            ${DB_EXTRA_OPTS:-} \
            2>/dev/null; then
            local archive="${out_dir}.tar.gz"
            nice -n "${NICE_LEVEL:-10}" tar -czf "$archive" -C "$(dirname "$out_dir")" \
                 "$(basename "$out_dir")" 2>/dev/null
            rm -rf "$out_dir"
            local size; size=$(du -sh "$archive" 2>/dev/null | awk '{print $1}')
            echo "[OK] [DATABASE] MongoDB all → $(basename "$archive") (${size})"
        else
            echo "[ERROR] [DATABASE] mongodump failed" >&2
            failed=$((failed + 1))
        fi
    else
        for db in ${DB_NAMES:-}; do
            local out_dir="${db_dir}/mongodb_${db}_${ts}"
            echo "[INFO] [DATABASE] Dumping MongoDB database: ${db}"

            if mongodump \
                --host "${DB_HOST}:${DB_PORT}" \
                --username "$DB_USER" \
                --password "${DB_PASS}" \
                --db "$db" \
                --out "$out_dir" \
                ${DB_EXTRA_OPTS:-} \
                2>/dev/null; then
                local archive="${out_dir}.tar.gz"
                nice -n "${NICE_LEVEL:-10}" tar -czf "$archive" -C "$(dirname "$out_dir")" \
                     "$(basename "$out_dir")" 2>/dev/null
                rm -rf "$out_dir"
                local size; size=$(du -sh "$archive" 2>/dev/null | awk '{print $1}')
                echo "[OK] [DATABASE] MongoDB ${db} → $(basename "$archive") (${size})"
            else
                echo "[ERROR] [DATABASE] mongodump failed for: ${db}" >&2
                failed=$((failed + 1))
            fi
        done
    fi

    [[ $failed -eq 0 ]] || return 1
}

# ── Standalone execution ──────────────────────────────────────────────────────
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    _cfg="$(cd "$(dirname "$0")/.." && pwd)/config.conf"
    [[ -f "$_cfg" ]] && source "$_cfg"
    BACKUP_DIR="${1:-/tmp/backup-test-$(date +%s)}"
    mkdir -p "$BACKUP_DIR"
    echo "[INFO] Standalone database backup to: ${BACKUP_DIR}"
    run_backup_database "$BACKUP_DIR"
fi
