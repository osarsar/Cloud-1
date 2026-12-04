#!/usr/bin/env bash
# Local test lab: fresh Ubuntu 22.04 VMs (qemu/KVM) that look like a cloud instance
# (SSH daemon + Python, nothing else). Used to test the playbook for free.
#
#   lab/lab.sh up [N]     start N VMs (default 1), creating them if needed
#   lab/lab.sh down       stop all VMs (disks kept)
#   lab/lab.sh destroy    stop and delete all VMs (base image kept)
#   lab/lab.sh status     list VMs
#   lab/lab.sh ssh [n]    SSH into VM n (default 1)
#
# VM n listens on 127.0.0.1: SSH 220n, HTTP 808n, HTTPS 844n (see inventory/lab.yml).
set -euo pipefail

LAB_DIR="${LAB_DIR:-/goinfre/$USER/cloud1-lab}"
IMG_URL="https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-amd64.img"
BASE="$LAB_DIR/jammy.img"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/id_rsa.pub}"
VM_RAM="${VM_RAM:-1536}"
VM_CPUS="${VM_CPUS:-2}"
VM_DISK="${VM_DISK:-10G}"

die() { echo "lab: $*" >&2; exit 1; }

vm_running() { [[ -f "$LAB_DIR/vm$1/pid" ]] && kill -0 "$(cat "$LAB_DIR/vm$1/pid")" 2>/dev/null; }

ensure_base() {
    mkdir -p "$LAB_DIR"
    [[ -f "$BASE" ]] || { echo "Downloading Ubuntu 22.04 cloud image..."; curl -fSL -o "$BASE.part" "$IMG_URL" && mv "$BASE.part" "$BASE"; }
}

create_vm() {
    local n=$1 d="$LAB_DIR/vm$1"
    [[ -f "$d/disk.qcow2" ]] && return 0
    [[ -f "$SSH_KEY" ]] || die "no SSH public key at $SSH_KEY (set SSH_KEY=...)"
    mkdir -p "$d/seed"
    # Copy-on-write disk on top of the shared base image.
    qemu-img create -q -f qcow2 -F qcow2 -b "$BASE" "$d/disk.qcow2" "$VM_DISK"
    # cloud-init: default "ubuntu" user with our key, like a cloud provider does.
    cat > "$d/seed/user-data" <<EOF
#cloud-config
hostname: cloud1-lab$n
ssh_pwauth: false
users:
  - name: ubuntu
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    ssh_authorized_keys:
      - $(cat "$SSH_KEY")
EOF
    printf 'instance-id: cloud1-lab%s\nlocal-hostname: cloud1-lab%s\n' "$n" "$n" > "$d/seed/meta-data"
    xorriso -as mkisofs -quiet -output "$d/seed.iso" -volid cidata -joliet -rock \
        "$d/seed/user-data" "$d/seed/meta-data" 2>/dev/null
}

start_vm() {
    local n=$1 d="$LAB_DIR/vm$1"
    if vm_running "$n"; then echo "vm$n already running"; return 0; fi
    qemu-system-x86_64 -enable-kvm -cpu host -m "$VM_RAM" -smp "$VM_CPUS" \
        -drive "file=$d/disk.qcow2,if=virtio" \
        -drive "file=$d/seed.iso,if=virtio,format=raw,readonly=on" \
        -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:220$n-:22,hostfwd=tcp:127.0.0.1:808$n-:80,hostfwd=tcp:127.0.0.1:844$n-:443" \
        -device virtio-net-pci,netdev=n0 \
        -display none -serial "file:$d/console.log" \
        -pidfile "$d/pid" -daemonize
    echo "vm$n started (ssh 127.0.0.1:220$n, http :808$n, https :844$n)"
}

wait_ssh() {
    local n=$1
    printf 'waiting for vm%s SSH' "$n"
    for _ in $(seq 1 90); do
        if ssh -q -o BatchMode=yes -o ConnectTimeout=3 -o StrictHostKeyChecking=no \
               -o UserKnownHostsFile=/dev/null -p "220$n" ubuntu@127.0.0.1 \
               'cloud-init status --wait >/dev/null 2>&1; true' 2>/dev/null; then
            echo " ok"; return 0
        fi
        printf '.'; sleep 2
    done
    echo; die "vm$n did not come up (see $LAB_DIR/vm$n/console.log)"
}

stop_vm() {
    local n=$1
    vm_running "$n" || return 0
    kill "$(cat "$LAB_DIR/vm$n/pid")" && echo "vm$n stopped"
    rm -f "$LAB_DIR/vm$n/pid"
}

all_vms() { ls -d "$LAB_DIR"/vm* 2>/dev/null | sed 's/.*vm//' | sort -n; }

cmd="${1:-status}"
case "$cmd" in
    up)
        count="${2:-1}"; [[ "$count" =~ ^[1-9]$ ]] || die "N must be 1-9"
        ensure_base
        for n in $(seq 1 "$count"); do create_vm "$n"; start_vm "$n"; done
        for n in $(seq 1 "$count"); do wait_ssh "$n"; done ;;
    down)    for n in $(all_vms); do stop_vm "$n"; done ;;
    destroy) for n in $(all_vms); do stop_vm "$n"; rm -rf "$LAB_DIR/vm$n"; done; echo "VMs deleted" ;;
    status)
        for n in $(all_vms); do
            if vm_running "$n"; then echo "vm$n running  ssh :220$n  https://localhost:844$n"; else echo "vm$n stopped"; fi
        done ;;
    ssh)
        n="${2:-1}"
        exec ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
            -p "220$n" ubuntu@127.0.0.1 ;;
    *) die "usage: $0 up [N] | down | destroy | status | ssh [n]" ;;
esac
