# Automated Backup & Recovery System

> Production-grade automated backup for RHEL 9, Rocky Linux, and Ubuntu Server.
> Daily database dumps, file archives, GPG encryption, remote storage, and weekly restore testing — with zero manual work.

---

## Pain → Solution → ROI

| Pain | Solution |
|---|---|
| No backup = one disaster from total data loss | Daily automated backup of databases + files + configs |
| Manual backup = forgotten backup | Cron-driven, runs at 02:00 every night, never missed |
| Backup exists but restore never tested | Weekly restore test every Sunday — real verified recovery |
| Database backup takes 30 min manually | Zero manual work after initial 60-second install |
| "Did someone run the backup last night?" | HTML email every morning: status, size, duration |

**ROI:** A single data loss event costs **$10,000–$1,000,000+**. This system replaces $100–500/month backup software and eliminates the human error of manual processes.

---

## Quick Start

```bash
# 1. Clone
git clone https://github.com/samiulAsumel/auto-backup-recovery.git
cd auto-backup-recovery

# 2. Configure
nano config.conf    # Set DB_PASS, NOTIFY_EMAIL, BACKUP_DIRS

# 3. Install (as root)
sudo bash install.sh

# 4. Test manually
sudo bash /usr/local/bin/backup-system/backup_master.sh --dry-run --verbose
```

---

## System Architecture

```
Every day at 02:00:
┌─────────────────────────────────────────────────────────────────────┐
│  backup_master.sh  (orchestrator)                                   │
│                                                                     │
│  01 Acquire lock → 02 Create /backup/YYYY-MM-DD_HH-MM/             │
│  03 Dump databases (MySQL/PostgreSQL/MongoDB)                       │
│  04 Archive BACKUP_DIRS (tar.gz + excludes)                         │
│  05 Backup /etc configs                                             │
│  06 SHA256 checksums + gzip -t integrity                            │
│  07 GPG encrypt (if ENCRYPT_ENABLED=true)                           │
│  08 Upload remote (rsync SSH / aws s3 sync / FTP)                   │
│  09 Delete backups > KEEP_LOCAL_DAYS                                │
│  10 Send HTML email report                                          │
└─────────────────────────────────────────────────────────────────────┘

Every Sunday at 03:00:
┌─────────────────────────────────────────────────────────────────────┐
│  test_restore.sh  (weekly verification)                             │
│                                                                     │
│  01 Find latest backup                                              │
│  02 Verify SHA256 checksums                                         │
│  03 Restore test DB to _restore_test_XXXXXX                         │
│  04 Count restored tables (integrity check)                         │
│  05 Drop test DB + extract file archives                            │
│  06 Email: RESTORE TEST PASSED / FAILED                             │
└─────────────────────────────────────────────────────────────────────┘
```

---

## File Structure

```
auto-backup-recovery/
├── config.conf                    # All settings (edit this first)
├── backup_master.sh               # Main orchestrator
├── modules/
│   ├── backup_database.sh         # MySQL / PostgreSQL / MongoDB
│   ├── backup_files.sh            # Directory archiving
│   ├── backup_configs.sh          # /etc config backup
│   ├── encrypt_backup.sh          # GPG encryption
│   ├── upload_remote.sh           # SSH / S3 / FTP upload
│   ├── cleanup_old.sh             # Retention policy
│   ├── verify_backup.sh           # SHA256 + gzip integrity
│   └── notify.sh                  # Email / Slack notification
├── tests/
│   └── test_restore.sh            # Weekly restore verification
├── install.sh                     # One-command installer
└── README.md
```

---

## Configuration

Edit `/etc/backup-system/config.conf` (installed location) or `config.conf` in the repo.

### Minimum required settings

```bash
# Which database engine
DB_TYPE="mysql"          # mysql | postgres | mongodb
DB_HOST="localhost"
DB_USER="backup_user"
DB_PASS="your_password"
DB_NAMES="production"    # space-separated, or "ALL"

# What directories to back up
BACKUP_DIRS="/var/www /home/app"

# Where to send the morning report
NOTIFY_EMAIL="admin@company.com"
```

### Enable remote storage (SSH)

```bash
REMOTE_ENABLED=true
REMOTE_TYPE="ssh"
REMOTE_HOST="backup-server.example.com"
REMOTE_USER="backup"
REMOTE_PATH="/remote-backup"
REMOTE_KEY="/root/.ssh/backup_rsa"
KEEP_REMOTE_DAYS=30
```

### Enable remote storage (S3)

```bash
REMOTE_ENABLED=true
REMOTE_TYPE="s3"
S3_BUCKET="my-backup-bucket"
S3_REGION="us-east-1"
S3_STORAGE_CLASS="STANDARD_IA"
# Requires: aws configure or IAM role
```

### Enable GPG encryption

```bash
ENCRYPT_ENABLED=true
GPG_KEY_ID="backup@company.com"   # must exist in keyring
DELETE_AFTER_ENCRYPT=true

# Import your public key first:
# gpg --import backup-public.key
```

---

## Database Details

### MySQL

```bash
mysqldump \
  --single-transaction \   # InnoDB consistent snapshot
  --routines \             # stored procedures
  --triggers \             # triggers
  --events \               # scheduled events
  --set-gtid-purged=OFF \  # replica-safe
  production | gzip > backup.sql.gz
```

### PostgreSQL

```bash
PGPASSWORD="$DB_PASS" pg_dump \
  --format=plain \         # plain SQL
  --no-owner \             # portable across environments
  --no-acl \               # no privilege statements
  production | gzip > backup.sql.gz
```

### MongoDB

```bash
mongodump --host localhost:27017 \
  --username backup_user \
  --db production \
  --out /tmp/dump/
tar -czf mongodb_production.tar.gz /tmp/dump/
```

---

## Restore Procedures

### MySQL

```bash
zcat /backup/2026-05-22_02-00/databases/mysql_production_*.sql.gz \
  | mysql -u root -p production
```

### PostgreSQL

```bash
PGPASSWORD='pass' zcat /backup/.../postgres_production_*.sql.gz \
  | psql -U postgres production
```

### Files

```bash
tar -xzf /backup/.../files/var_www_*.tar.gz -C /restore-staging/
```

### GPG-encrypted backup

```bash
gpg --decrypt /backup/.../mysql_production_*.sql.gz.gpg \
  | zcat | mysql -u root -p production
```

---

## Manual Operations

```bash
# Run backup manually
sudo bash /usr/local/bin/backup-system/backup_master.sh --verbose

# Dry run (no files written)
sudo bash /usr/local/bin/backup-system/backup_master.sh --dry-run --verbose

# Skip database backup
sudo bash /usr/local/bin/backup-system/backup_master.sh --skip-db

# Run restore test
sudo bash /usr/local/bin/backup-system/tests/test_restore.sh --verbose

# Run individual module
sudo bash /usr/local/bin/backup-system/modules/backup_database.sh /backup/test/

# View live log
tail -f /var/log/backup-system/backup.log

# View manifests
ls /var/log/backup-system/manifests/

# Manual cleanup (delete old backups now)
sudo bash /usr/local/bin/backup-system/modules/cleanup_old.sh

# Uninstall
sudo bash install.sh --uninstall
```

---

## Cron Schedule

The installer creates `/etc/cron.d/backup-system`:

```cron
# Daily backup — 02:00 AM
0 2 * * *  root  /usr/local/bin/backup-system/backup_master.sh >> /var/log/backup-system/cron.log 2>&1

# Weekly restore test — Sunday 03:00 AM
0 3 * * 0  root  /usr/local/bin/backup-system/tests/test_restore.sh >> /var/log/backup-system/cron.log 2>&1
```

---

## Dependencies

| Tool | Purpose | Required |
|---|---|---|
| `tar`, `gzip` | File compression | Yes |
| `mysqldump` | MySQL backup | If DB_TYPE=mysql |
| `pg_dump` | PostgreSQL backup | If DB_TYPE=postgres |
| `mongodump` | MongoDB backup | If DB_TYPE=mongodb |
| `gpg` | Encryption | If ENCRYPT_ENABLED=true |
| `rsync` | SSH remote upload | If REMOTE_TYPE=ssh |
| `aws` CLI | S3 upload | If REMOTE_TYPE=s3 |
| `mailx` / `sendmail` | Email notification | For email alerts |
| `curl` | Slack webhook / FTP | For Slack/FTP |

Install on RHEL 9 / Rocky Linux:
```bash
dnf install -y tar gzip rsync gnupg2 mailx mysql-community-client postgresql
```

---

## Security Notes

- `config.conf` is installed with mode `640` (root:root) — DB passwords not world-readable
- GPG encryption uses recipient public key — private key never touches the backup server
- SSH upload uses key-based auth (`-o BatchMode=yes`) — no password in scripts
- Lock file prevents concurrent runs that could corrupt partial backups
- Test DB (`_restore_test_XXXX`) is always dropped after the restore test

---

## Target OS

- RHEL 9 / Rocky Linux 9 / AlmaLinux 9
- CentOS Stream 9
- Ubuntu Server 22.04 / 24.04
- Debian 12

---

## License

MIT — free for commercial and personal use.

---

*Built by [Samiul Alam](https://github.com/samiulAsumel) · Part of the Linux Job-Ready DevOps Portfolio Series*

## Author

Designed & developed by [samiulAsumel](https://github.com/samiulAsumel) · Built with Claude Code
