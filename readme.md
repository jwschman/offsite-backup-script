# Offsite Backup Script for TrueNAS and Restic

Backup script that mounts NFS shares, connects to tailscale and runs restic backup and prune commands

Designed to be run on a VM as a TrueNAS cron job with no user interaction, and to power off the VM when done

Full logs are available in `/tmp/backup-script.log` on the VM, and Gotify notifications are sent for success or failure

Expected to be run as root or with sufficient permissions to mount NFS shares

## Usage

`backup-all.sh` and environment variables files should be placed in `/opt/backup/` and contain the necessary variables for Tailscale and Gotify, as well as any restic repository configuration

`truenas-script.sh` should be placed on the TrueNAS server and contain the necessary variables for the VM ID, IP address, and backup user

> To get the ID of the VM run `midclt call vm.query | jq '.[] | {id: .id, name: .name}'` from inside TrueNAS
