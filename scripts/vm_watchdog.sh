#!/usr/bin/env bash
#
# vm_watchdog.sh — restart Proxmox VDI VMs that stopped answering on Tailscale.
#
# Runs on the Proxmox host every 5 minutes via systemd (vm_watchdog.timer).
# For every running VM it pings the VM's Tailscale IP. If the VM fails several
# pings in a row, the script force-stops it and starts it again.
#
# Output goes to stdout, so systemd stores it in the journal:
#   journalctl -u vm_watchdog.service

set -uo pipefail

# Minimum VM uptime (seconds) before the watchdog may touch it.
# Gives Windows time to boot and Tailscale time to connect.
MIN_UPTIME=300

# How many failed pings in a row count as "VM is dead".
PING_ATTEMPTS=3
PING_TIMEOUT="10s"
PING_PAUSE=5

# VMID -> Tailscale IP. Example values (Tailscale uses 100.64.0.0/10).
declare -A VMS=(
    [101]="100.64.0.101"
    [102]="100.64.0.102"
    [103]="100.64.0.103"
    # ...
    [130]="100.64.0.130"
)

log() {
    echo "$(date '+%F %T') $*"
}

vm_is_alive() {
    local ip="$1"
    local i
    for ((i = 1; i <= PING_ATTEMPTS; i++)); do
        if tailscale ping -c 1 --timeout "$PING_TIMEOUT" "$ip" > /dev/null 2>&1; then
            return 0
        fi
        sleep "$PING_PAUSE"
    done
    return 1
}

for VM in "${!VMS[@]}"; do
    IP="${VMS[$VM]}"

    # 1. Only check VMs that Proxmox reports as running.
    STATUS=$(qm status "$VM" 2>/dev/null | awk '{print $2}')
    if [[ "$STATUS" != "running" ]]; then
        continue
    fi

    # 2. Skip VMs that started recently: read the QEMU process uptime
    #    from the kernel instead of trusting the guest.
    PID=$(cat "/run/qemu-server/${VM}.pid" 2>/dev/null || true)
    if [[ -n "$PID" ]]; then
        UPTIME=$(ps -o etimes= -p "$PID" 2>/dev/null | tr -d ' ')
        if [[ -n "$UPTIME" && "$UPTIME" -lt "$MIN_UPTIME" ]]; then
            continue
        fi
    fi

    # 3. Ping over Tailscale (native ping, works through NAT/DERP).
    if ! vm_is_alive "$IP"; then
        log "VM $VM ($IP) did not answer $PING_ATTEMPTS Tailscale pings, hard stop"
        qm stop "$VM"
        sleep 5
        log "VM $VM ($IP) starting"
        qm start "$VM"
    fi
done
