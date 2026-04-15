#!/bin/bash
# Backup script that mounts NFS shares, runs restic backup, and sends Gotify notifications on failure or success
# Designed to be run on a VM as a TrueNAS cron job with no user interaction, and to power off the VM when done
# Full logs are available in /tmp/backup-script.log
# Expected to be run as root or with sufficient permissions to mount NFS shares
# Environment variables and backup-all.sh files should be placed in /opt/backup/ and contain the necessary variables for Tailscale and Gotify, as well as any restic repository configuration

# Exit on error (-e), undefined variables (-u), and pipeline failures (-o pipefail)
set -euo pipefail

NFS_SERVER="nfs.pawked.com"
BACKUP_MESSAGE=""

# Log a message with a timestamp
log() {
    printf '%s %s\n' "$(date +'%Y-%m-%d %H:%M:%S')" "$*"
}

# Send a Gotify notification with the current BACKUP_MESSAGE
notify() {
    if [ -z "$BACKUP_MESSAGE" ]; then
        BACKUP_MESSAGE="Script failed unexpectedly"
    fi
    log "notify: sending Gotify notification"
    if curl -s -X POST "$GOTIFY_URL/message?token=$GOTIFY_TOKEN" \
        -F "title=Restic Backup" \
        -F "message=$BACKUP_MESSAGE" \
        -F "priority=5"; then
        log "notify: Gotify notification sent"
    else
        log "WARNING: failed to send Gotify notification"
    fi
}

# Unmounts all NFS shares and removes mount points
cleanup() {
    log "cleanup: unmounting all NFS shares"
    umount -a -t nfs4

    log "cleanup: verifying all NFS shares are unmounted"
    if findmnt | grep -q /mnt; then
        log "ERROR: mounts still detected under /mnt, aborting cleanup to avoid data loss"
        BACKUP_MESSAGE="$BACKUP_MESSAGE - WARNING: cleanup failed, manual intervention required"
    else
        log "cleanup: removing mount points"
        rm -rf /mnt/*
    fi
}

# Runs on unexpected exit only. Cleans up and notifies
trap_handler() {
    cleanup
    notify
}

# Mounts an array of NFS shares read-only, passed in as arguments
mount_shares() {
    local -n mounts=$1
    log "mount_shares: mounting NFS shares"
    for mount_point in "${mounts[@]}"; do
        log "mount_shares: mounting $mount_point"
        mount -m -o ro "${NFS_SERVER}:${mount_point}" "$mount_point"
    done
}

# Runs restic backup and forget, sets BACKUP_MESSAGE based on outcome
backup() {
    local label="$1"

    log "backup: clearing stale restic locks"
    restic unlock

    log "backup: starting restic backup ($label)"
    timeout --kill-after=60s 2h restic backup /mnt
    local backup_status=${PIPESTATUS[0]}
    log "backup: finished with exit code $backup_status ($label)"

    if [ $backup_status -eq 124 ]; then # timeout exit code
        BACKUP_MESSAGE="$BACKUP_MESSAGE"$'\n'"$label: timed out after 2 hours"
        # Not sending return 1 because the next backup might still succeed, so we can possibly get a message with 1 time out and 1 success
        # return 1
    elif [ $backup_status -eq 0 ]; then # backup succeeded
        # Apply retention policy and prune unreferenced data from the repository
        restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune
        BACKUP_MESSAGE="$BACKUP_MESSAGE"$'\n'"$label: completed successfully"
    else # backup failed with some other error
        BACKUP_MESSAGE="$BACKUP_MESSAGE"$'\n'"$label: failed with exit code $backup_status"
        return 1
    fi
}

######-----BEGIN MAIN SCRIPT-----######
# Redirect all output to a log file while still printing to console
exec > >(tee /tmp/backup-script.log) 2>&1

# Ensure cleanup runs on any exit
trap trap_handler EXIT

# ---- Tailscale ----
# Load Tailscale auth key
source /opt/backup/tailscale.env
log "Loaded tailscale environment"

log "Bringing Tailscale up using auth key"
tailscale up --authkey="$TAILSCALE_AUTH_KEY"

log "Waiting for Tailscale to get a 100.x address"
until tailscale ip -4 2>/dev/null | grep -q "^100\."; do
    sleep 2
done
log "Tailscale is ready: $(tailscale ip -4)"

# ---- Repo 1: data backup ----

source /opt/backup/data-backup.env
log "Loaded data-backup environment"
DATA_MOUNTS=(
    /mnt/tank/data
)

mount_shares DATA_MOUNTS
backup "data"
cleanup

# ---- Repo 2: media backup ----
source /opt/backup/media-backup.env
log "Loaded media-backup environment"

MEDIA_MOUNTS=(
    /mnt/tank/media
)

mount_shares MEDIA_MOUNTS
backup "media"
cleanup

# send final notification with results of all backup attempts
notify

# everything succeeded: disable the trap and poweroff
trap - EXIT
shutdown -h now
