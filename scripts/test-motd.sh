#!/bin/bash
# Exercise the deployed renderer without requiring a Proxmox host or a VM.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C

# shellcheck source=templates/motd.sh
# shellcheck disable=SC1091
source templates/motd.sh
read_os() { printf 'debian\tDebian 13 (trixie)\n'; }
hostname() { printf 'helium\n'; }
nproc() { printf '4\n'; }
locale() { printf '%s\n' "$test_charmap"; }
memory_readings() { printf '%s\n' "$test_memory"; }
df() { printf '1K-blocks Used Use%%\n52428800 49807360 95%%\n'; }
ip() {
    case "$*" in
        '-4 route show default') printf 'default dev eth0 proto static\n' ;;
        '-6 route show default') printf 'default via fe80::1 dev eth1\n' ;;
        '-o -4 addr show dev eth0 scope global') printf '2: eth0 inet 192.0.2.10/24 scope global eth0\n' ;;
        '-o -6 addr show dev eth1 scope global') printf '3: eth1 inet6 2001:db8:1234:5678:9abc:def0:1234:5678/%s scope global\n' "$test_ipv6_prefix" ;;
        *) return 1 ;;
    esac
}

test_charmap=UTF-8
test_memory='8388608 1048576 12 0 0 0'
test_ipv6_prefix=64
banner=$(main)
grep -qx 'ANDOTTA | Debian 13 (trixie)' <<< "$banner"
grep -Eq '^RAM +█▏░░░░░░░░ +12% +1/8 GiB$' <<< "$banner"
grep -Eq '^Swap +off$' <<< "$banner"
grep -Eq '^Disk / +█████████▌ +95% +47.5/50 GiB +HIGH$' <<< "$banner"
grep -Eq '^IPv4 +192\.0\.2\.10$' <<< "$banner"
grep -Eq '^IPv6 +2001:db8:1234:5678:9abc:def0:1234:5678/64$' <<< "$banner"
[[ $banner != *$'\e'* && $banner != *@@* ]]

test_ipv6_prefix=80
banner=$(main)
grep -Eq '^IPv6 +2001:db8:1234:5678:9abc:def0:1234:5678/80$' <<< "$banner"

pveversion() { printf 'pve-manager/9.3.1/4cbab754a7da645d (running kernel: 7.0.14-30-pve)\n'; }
test_charmap=ANSI_X3.4-1968
test_memory='8388608 1048576 12 2097152 0 0'
test_ipv6_prefix=128
banner=$(main)
grep -qx 'ANDOTTA | Proxmox VE 9.3.1' <<< "$banner"
grep -Eq '^Swap +-{10} +0% +0/2 GiB$' <<< "$banner"
grep -Eq '^Disk / +#{10} +95% +47.5/50 GiB +HIGH$' <<< "$banner"
grep -Eq '^IPv6 +2001:db8:1234:5678:9abc:def0:1234:5678/128$' <<< "$banner"
[[ $banner != *'running kernel'* && $banner != *░* ]]

printf 'MOTD checks passed for Proxmox and Debian.\n'
