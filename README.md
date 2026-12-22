# Backup Automation Scripts

This project contains scripts to automate file backups from a local NAS to a local HDD (using `rsync`). It also includes automated status notifications via Zulip.

## Scripts Overview

* `rsync_backup_local.sh`: Updates the local mirror of the NAS and saves previous versions of deleted or replaced files in a separate directory for each run.
* `rsync_backup_offsite.sh`: Mirrors the primary backup drive (HDD 01) to a secondary drive (HDD 02) for offsite storage. Unmounts the drive automatically upon completion.
* `notify_zulip.sh`: A helper script used by the backup scripts to send success or failure notifications to a Zulip stream.

## Prerequisites

Ensure the following tools are installed on your system:

* `rsync`
* `curl` (for notifications)
* `mountpoint` (usually part of sysvinit-utils or util-linux)

## Setup

### 1. Configure the Environment

The scripts rely on a `.env` file for configuration. Create this file in the same directory as the scripts.

1. Create a file named `.env`:

    ```bash
    touch .env
    ```

2. Add the following content, adjusting the paths and credentials for your environment:

    ```dotenv
    # --- Source Configuration ---
    # Keep the trailing slash so partial backups resolve the correct source path.
    SOURCE_PATH="/mnt/nas/"

    # Space-separated list of subdirectories inside SOURCE_PATH that MUST be mounted.
    # Include every mounted share used by the full and partial jobs.
    REQUIRED_MOUNTS_LIST="disco_iu_new folder2 folder3"

    # --- Local Backup Configuration (Rsync) ---
    # A mount point to check before running rsync (extra safety to prevent writing to root partition)
    LOCAL_MOUNT_POINT="/mnt/HDD_Backup"

    # Destination for the current backup mirror
    RSYNC_DEST="/mnt/HDD_Backup/backup"

    # Where to store files that are deleted/changed from the source
    RSYNC_DELETED_BASE_DIR="/mnt/HDD_Backup/deleted"

    # Local log file location
    RSYNC_LOG_FILE="/mnt/HDD_Backup/logs/backup_rsync.log"

    # --- Backup Offsite (Semanal) ---
    OFFSITE_MOUNT_POINT="/mnt/HDD_20TB_02"
    OFFSITE_LOG_FILE="/mnt/HDD_20TB_01/logs/backup_offsite.log"

    # --- Notification Configuration (Zulip) ---
    ZULIP_URL="https://your-domain.zulipchat.com/api/v1/messages"
    ZULIP_BOT_EMAIL="your-bot-email@zulipchat.com"
    ZULIP_BOT_API_KEY="your-bot-api-key"
    ZULIP_STREAM="backups"
    ZULIP_TOPIC="status"
    ```

### 2. Make Scripts Executable

Run the following command in the script directory to ensure they can be executed:

```bash
chmod +x *.sh
```

## Mount checks

A full run checks every share in `REQUIRED_MOUNTS_LIST`. A partial run checks only the listed share matching the requested folder or its parent. For example, the check for `disco_iu_new` targets `/mnt/nas/disco_iu_new`. The base directory `/mnt/nas` can be a local directory.

List every mounted share that a job uses. An unlisted share gets no mount check. Both modes also check `LOCAL_MOUNT_POINT` when configured. If a checked mount is missing, the script stops before running `rsync`.

## Finding previous versions

The current mirror lives in `RSYNC_DEST`. When `rsync` deletes or replaces a file in the mirror, it saves the previous copy under `RSYNC_DELETED_BASE_DIR/YYYY-MM-DD_HH-MM-SS/`. Full and partial runs preserve the same path relative to the NAS root.

For example, the following paths show the current file and two previous versions from separate runs.

```text
backup/disco_iu_new/docs/report.pdf
deleted/2026-12-22_00-00-02/disco_iu_new/docs/report.pdf
deleted/2026-12-22_13-00-01/disco_iu_new/docs/report.pdf
```

Each dated directory contains only files removed or replaced during that run. It can be empty. To recover a version, locate the run that removed or replaced the file and copy it to a separate location for review. The log records the archive path under `Lixeira`.

Using a dated directory keeps the original filename intact. The old 17-byte suffix could push names longer than 238 bytes past the 255-byte ext4 limit. Existing archives with suffixed filenames stay in place. No changes to the existing `.env` or cron entries are needed.

If `RSYNC_DELETED_BASE_DIR` is unset or empty, the script uses `_ELIMINADOS/YYYY-MM-DD_HH-MM-SS/` inside the selected destination. The script stops before syncing if it cannot create the archive directory or if that run directory already exists.

## Usage

You can run the script manually or schedule it via `cron`.

### Manual Run

Run a full backup or select a single share.

```bash
./rsync_backup_local.sh
./rsync_backup_local.sh disco_iu_new
```

### Cron examples

#### Full backup with an extra partial run

The midnight job covers every share. The 13:00 job updates only `disco_iu_new`. Allow enough time for the first job to finish before the second starts.

```cron
0 0 * * * /home/iu/scripts/backup/rsync_backup_local.sh
0 13 * * * /home/iu/scripts/backup/rsync_backup_local.sh disco_iu_new
```

#### Alternative schedule by folder

Run separate backup jobs for each folder. Use this approach when you need **granular control** or **isolated failure handling**.

**Advantages:**

* If one folder fails, others continue normally
* Separate logs and notifications per folder
* Easier to identify and retry failed folders
* Can prioritize critical folders

**Disadvantages:**

* Slower total execution (21× rsync initialization overhead)
* More complex crontab configuration
* More notification messages

**Schedule below is optimized by folder size** (larger folders get bigger time windows):

```text
# --- Individual Folder Backups (Local) ---
# Cronograma ajustado por tamanho: "Small" (10-15m), "Medium" (20-30m), "Large" (45m), "Massive" (2h-4h)
# Caminhos definidos para: /home/iu/scripts/backup/

# joc (248M)
0 0 * * * /home/iu/scripts/backup/rsync_backup_local.sh joc

# pfg (5.1G)
5 0 * * * /home/iu/scripts/backup/rsync_backup_local.sh pfg

# disco_iu_new (2.9T) - Janela de 4h
15 0 * * * /home/iu/scripts/backup/rsync_backup_local.sh disco_iu_new

# backup (1.4T) - Janela de 2.5h
15 4 * * * /home/iu/scripts/backup/rsync_backup_local.sh backup

# pedrooliv (58G)
45 6 * * * /home/iu/scripts/backup/rsync_backup_local.sh pedrooliv

# ifthen (139G)
5 7 * * * /home/iu/scripts/backup/rsync_backup_local.sh ifthen

# public (169G)
35 7 * * * /home/iu/scripts/backup/rsync_backup_local.sh public

# disco_iu_xxx (7.7G)
10 8 * * * /home/iu/scripts/backup/rsync_backup_local.sh disco_iu_xxx

# ams (229G)
20 8 * * * /home/iu/scripts/backup/rsync_backup_local.sh ams

# crg (48G)
5 9 * * * /home/iu/scripts/backup/rsync_backup_local.sh crg

# gestao_documental (7.6G)
20 9 * * * /home/iu/scripts/backup/rsync_backup_local.sh gestao_documental

# fdv (192G)
30 9 * * * /home/iu/scripts/backup/rsync_backup_local.sh fdv

# anabelarebelo (38G)
10 10 * * * /home/iu/scripts/backup/rsync_backup_local.sh anabelarebelo

# disco_iu (1.2T) - Janela de 2.5h
25 10 * * * /home/iu/scripts/backup/rsync_backup_local.sh disco_iu

# jfp (55G)
0 13 * * * /home/iu/scripts/backup/rsync_backup_local.sh jfp

# software (48G)
20 13 * * * /home/iu/scripts/backup/rsync_backup_local.sh software

# adb (204G)
35 13 * * * /home/iu/scripts/backup/rsync_backup_local.sh adb

# danip (27G)
20 14 * * * /home/iu/scripts/backup/rsync_backup_local.sh danip

# portal (917G) - Janela de 1.5h
35 14 * * * /home/iu/scripts/backup/rsync_backup_local.sh portal

# sns (49G)
5 16 * * * /home/iu/scripts/backup/rsync_backup_local.sh sns

# acessos (4K)
20 16 * * * /home/iu/scripts/backup/rsync_backup_local.sh acessos

# --- Offsite Mirror (Weekly - Saturday Night) ---
# Mirrors HDD 01 to HDD 02, then unmounts HDD 02 for physical removal.
# Ensure HDD 02 is mounted before Saturday 22:00.
0 22 * * 6 /home/adb/Development/003_ImagemUrbana/scripts/backup/rsync_backup_offsite.sh
```

## Logs and notifications

Each local run adds a timestamp to the filename configured in `RSYNC_LOG_FILE`. Partial runs also add the selected folder name, for example `backup_rsync_2026-12-22_13-00-01_disco_iu_new.log`.

The local log includes the rsync activity log and standard error. If a run ends with code 23, look earlier in the log for the affected path and the underlying error, such as `File name too long (36)`. The script returns the rsync exit code after sending notifications. A failed mount check or archive directory setup returns 1 before rsync starts.

The offsite script uses `OFFSITE_LOG_FILE`. Configure Zulip in `.env` and keep `notify_zulip.sh` executable to receive notifications.
