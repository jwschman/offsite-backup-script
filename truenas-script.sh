#!/bin/bash
VM_ID=your-vm-id-here
VM_IP=your-vm-ip-here
BACKUP_USER=your-backup-user-here

VM_STATE=$(midclt call vm.status $VM_ID | jq -r '.state')

if [ "$VM_STATE" != "RUNNING" ]; then
    midclt call vm.start $VM_ID
fi

until ssh -o ConnectTimeout=5 -o StrictHostKeyChecking=no $BACKUP_USER@$VM_IP "echo ready" 2>/dev/null; do
    sleep 10
done

ssh $BACKUP_USER@$VM_IP "sudo tmux new-session -d -s backup -- sudo /opt/backup/backup-all.sh"