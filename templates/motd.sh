#!/bin/bash
# Shared post-login banner for Proxmox and guest VMs. All readings are local.

motd_colors() {
    accent='' purple='' cyan='' dim='' warning='' reset=''
    local colors
    if [[ -t 1 && -z ${NO_COLOR:-} && ${TERM:-dumb} != dumb ]]; then
        colors=$(tput colors 2>/dev/null) || return 0
        if [[ $colors =~ ^[0-9]+$ ]] && (( colors >= 8 )); then
            case $os_id in
                proxmox|ubuntu|almalinux) accent=$'\e[33m' ;;
                debian)                  accent=$'\e[31m' ;;
                fedora|arch)             accent=$'\e[36m' ;;
                rocky)                   accent=$'\e[32m' ;;
            esac
            purple=$'\e[35m' cyan=$'\e[36m' dim=$'\e[2m' warning=$'\e[1;33m' reset=$'\e[0m'
            if (( colors >= 256 )); then
                case $os_id in
                    proxmox|ubuntu) accent=$'\e[38;5;215m' ;;
                    debian)         accent=$'\e[38;5;1m' ;; # Same red slot as the username in the prompt.
                    fedora)         accent=$'\e[38;5;111m' ;;
                    rocky)          accent=$'\e[38;5;121m' ;;
                    almalinux)      accent=$'\e[38;5;222m' ;;
                    arch)           accent=$'\e[38;5;117m' ;;
                esac
                purple=$'\e[38;5;183m'
            fi
        fi
    fi
}

read_os() (
    if [[ -r /etc/os-release ]]; then
        # shellcheck source=/etc/os-release
        . /etc/os-release
    fi
    local name=${PRETTY_NAME:-${NAME:-Linux}}
    case ${ID:-} in
        debian) name=${name/Debian GNU\/Linux/Debian} ;;
        fedora) if [[ -n ${VERSION_ID:-} ]]; then name="Fedora $VERSION_ID"; fi ;;
    esac
    printf '%s\t%s\n' "${ID:-linux}" "$name"
)

primary_cidr() {
    local family=$1 interface
    local -a device=()
    command -v ip >/dev/null 2>&1 || return 0
    interface=$(ip "-$family" route show default 2>/dev/null | awk '
        { for (i=1; i<NF; i++) if ($i=="dev") { print $(i+1); exit } }')
    [[ -n $interface ]] && device=(dev "$interface")
    ip -o "-$family" addr show "${device[@]}" scope global 2>/dev/null | awk '
        !/ tentative | dadfailed / { print $4; exit }'
}

memory_readings() {
    # Use available RAM, so reclaimable cache does not look like used memory.
    awk '
        $1=="MemTotal:"     { total=$2 }
        $1=="MemAvailable:" { available=$2; have_available=1 }
        $1=="MemFree:"      { free=$2 }
        $1=="SwapTotal:"     { swap=$2; have_swap=1 }
        $1=="SwapFree:"      { swap_free=$2 }
        END {
            if (total>0) printf "%.0f %.0f %.0f ", total, total-(have_available ? available : free), (total-(have_available ? available : free))*100/total
            else printf "- - - "
            if (swap>0) printf "%.0f %.0f %.0f\n", swap, swap-swap_free, (swap-swap_free)*100/swap
            else if (have_swap) print "0 0 0"
            else print "- - -"
        }' /proc/meminfo 2>/dev/null
}

usage_amount() {
    LC_ALL=C awk -v used="$1" -v total="$2" 'BEGIN {
        # Select one unit for the pair; retain tiny nonzero readings.
        scale=1024; unit="MiB"
        if (total>=1073741824) { scale=1073741824; unit="TiB" }
        else if (total>=1048576) { scale=1048576; unit="GiB" }
        if (used>0 && used/scale<0.05) {
            if (used>=1048576) printf "%g GiB", sprintf("%.1f", used/1048576)+0
            else if (used>=1024) printf "%g MiB", sprintf("%.1f", used/1024)+0
            else printf "%.0f KiB", used
            printf " / %g %s", total/scale, unit
        } else {
            # Round to one decimal, then omit trailing .0.
            printf "%g/%g %s", sprintf("%.1f", used/scale)+0, sprintf("%.1f", total/scale)+0, unit
        }
    }'
}

format_uptime() {
    local seconds=$1 text=
    seconds=${seconds%%.*}
    [[ $seconds =~ ^[0-9]+$ ]] || return 0
    (( seconds >= 86400 )) && text="$((seconds / 86400))d "
    (( seconds >= 3600 )) && text+="$((seconds / 3600 % 24))h "
    printf '%s%dm' "$text" "$((seconds / 60 % 60))"
}

motd_row() {
    printf '%s%-10s%s %s\n' "$dim" "$1" "$reset" "$2"
}

motd_usage() {
    local label=$1 percent=$2 used=$3 total=$4
    local width=10 filled index track='' fill='' level=$purple note='' amount
    local fill_char='#' track_char='-' units partial=''
    local fractions=( '' '▏' '▎' '▍' '▌' '▋' '▊' '▉' )
    if ! [[ $percent =~ ^[0-9]+$ && $used =~ ^[0-9]+$ && $total =~ ^[0-9]+$ ]] || (( total == 0 )); then
        motd_row "$label" 'N/A'
        return
    fi
    amount=$(usage_amount "$used" "$total")
    if (( percent >= 90 )); then
        level=$warning note='  HIGH'
    fi
    if [[ $utf8 == true ]]; then
        fill_char='█' track_char='░'
        units=$((percent * width * 8 / 100))
        (( units > width * 8 )) && units=$((width * 8))
        (( percent > 0 && units == 0 )) && units=1
        filled=$((units / 8))
        partial=${fractions[units % 8]}
    else
        filled=$(( (percent * width + 99) / 100 ))
        (( filled > width )) && filled=$width
    fi
    for ((index=0; index<filled; index++)); do fill+="$fill_char"; done
    if [[ -n $partial ]]; then
        fill+="$partial"
        filled=$((filled + 1))
    fi
    for ((index=filled; index<width; index++)); do track+="$track_char"; done
    printf '%s%-10s%s %s%s%s%s%s %3d%%  %s%s%s%s\n' \
        "$dim" "$label" "$reset" "$level" "$fill" "$dim" "$track" "$reset" \
        "$percent" "$dim" "$amount" "$reset" "${note:+$warning$note$reset}"
}

main() {
    local os_id os_name pve_version hostname uptime_seconds uptime load cores core_label
    local ram_total ram_used ram_percent swap_total swap_used swap_percent disk_total disk_used disk_percent
    local ipv4 ipv6 utf8=false
    local accent purple cyan dim warning reset setup_status
    local docs_url="@@BRAND_DOCS_URL@@" support_url="@@BRAND_SUPPORT_URL@@"

    IFS=$'\t' read -r os_id os_name < <(read_os)
    if command -v pveversion >/dev/null 2>&1; then
        pve_version=$(pveversion 2>/dev/null)
        if [[ $pve_version =~ ^pve-manager/([^/[:space:]]+) ]]; then
            os_id=proxmox os_name="Proxmox VE ${BASH_REMATCH[1]}"
        fi
    fi
    motd_colors
    case $(locale charmap 2>/dev/null) in UTF-8|UTF8) utf8=true ;; esac

    hostname=$(hostname -s 2>/dev/null) || hostname=$(uname -n 2>/dev/null)
    if [[ -r /proc/uptime ]]; then read -r uptime_seconds _ < /proc/uptime; fi
    uptime=$(format_uptime "${uptime_seconds:-}")
    if [[ -r /proc/loadavg ]]; then read -r load _ < /proc/loadavg; fi
    cores=$(nproc 2>/dev/null)
    core_label=cores
    [[ $cores == 1 ]] && core_label=core

    read -r ram_total ram_used ram_percent swap_total swap_used swap_percent < <(LC_ALL=C memory_readings)
    read -r disk_total disk_used disk_percent < <(LC_ALL=C df -k --output=size,used,pcent / 2>/dev/null | awk 'NR==2 { sub(/%$/, "", $3); print $1,$2,$3 }')
    ipv4=$(primary_cidr 4)
    ipv4=${ipv4%/*}
    ipv6=$(primary_cidr 6)

    printf '\n%sANDOTTA%s | %s%s%s\n' "$purple" "$reset" "$accent" "$os_name" "$reset"
    printf '%s%s%s | %sUptime%s %s\n\n' "$cyan" "${hostname:-N/A}" "$reset" "$dim" "$reset" "${uptime:-N/A}"
    if [[ -n $load && -n $cores ]]; then
        motd_row 'Load (1m)' "$load ($cores $core_label)"
    else
        motd_row 'Load (1m)' "${load:-N/A}"
    fi
    motd_usage RAM "$ram_percent" "$ram_used" "$ram_total"
    if [[ $swap_total == 0 ]]; then
        motd_row Swap 'off'
    else
        motd_usage Swap "$swap_percent" "$swap_used" "$swap_total"
    fi
    motd_usage 'Disk /' "$disk_percent" "$disk_used" "$disk_total"
    printf '\n'
    motd_row IPv4 "${ipv4:-N/A}"
    motd_row IPv6 "${ipv6:-N/A}"

    if [[ $os_id == proxmox && -e /var/log/first-boot-custom.log ]]; then
        if [[ -r /var/lib/first-boot-custom.status ]]; then
            read -r setup_status _ < /var/lib/first-boot-custom.status
            if [[ $setup_status != OK ]]; then
                printf '\n%sSetup needs attention%s: /var/log/first-boot-custom.log\n' "$warning" "$reset"
            fi
        else
            printf '\n%sSetup has not finished%s: /var/log/first-boot-custom.log\n' "$warning" "$reset"
        fi
    fi

    [[ $docs_url == @@*@@ ]] && docs_url=
    [[ $support_url == @@*@@ ]] && support_url=
    if [[ -n $docs_url || -n $support_url ]]; then
        printf '\n'
        [[ -n $docs_url ]] && motd_row Docs "$docs_url"
        [[ -n $support_url ]] && motd_row Support "$support_url"
    fi
    printf '\n'
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main
fi
