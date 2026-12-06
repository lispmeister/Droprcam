#!/bin/bash
set -euo pipefail
export LC_ALL=C

if [[ ${1:-} == --auto && $(nmcli -t -f RUNNING general status 2>/dev/null) != running ]]; then
    echo "Skipping the host USB profile because NetworkManager is unavailable."
    exit 0
fi

profile=dropcam-usb0
address=192.168.75.1/24
camera=192.168.75.2

nm_write() {
    if (( EUID == 0 )); then
        nmcli "$@"
    else
        sudo nmcli "$@"
    fi
}

# On a repeat build, a correctly configured and active profile needs no privilege.
connections=$(nmcli -t -f NAME,UUID connection show)
uuid=$(awk -F: -v name="$profile" '$1 == name {print $2}' <<< "$connections")
settings=(connection.autoconnect yes connection.autoconnect-priority 50
          ipv4.method manual ipv4.addresses "$address" ipv4.gateway ""
          ipv4.never-default yes ipv6.method link-local ipv6.never-default yes)
changed=false
if [[ -z $uuid ]]; then
    nm_write connection add type ethernet ifname usb0 con-name "$profile" "${settings[@]}"
    uuid=$(nmcli -g connection.uuid connection show id "$profile")
else
    if [[ $uuid == *$'\n'* || $(nmcli -g connection.type connection show uuid "$uuid") != 802-3-ethernet ]]; then
        echo "Expected a single Ethernet profile named $profile." >&2
        exit 1
    fi
    fields=connection.interface-name,connection.autoconnect,connection.autoconnect-priority,ipv4.method,ipv4.addresses,ipv4.gateway,ipv4.never-default,ipv6.method,ipv6.never-default
    current=$(nmcli -g "$fields" connection show uuid "$uuid")
    expected=$(printf '%s\n' usb0 yes 50 manual "$address" "" yes link-local yes)
    if [[ $current != "$expected" ]]; then
        nm_write connection modify uuid "$uuid" connection.interface-name usb0 "${settings[@]}"
        changed=true
    fi
fi

if [[ ! -e /sys/class/net/usb0 ]] || [[ $(nmcli -g WIRED-PROPERTIES.CARRIER device show usb0) != on ]]; then
    echo "Saved $profile. NetworkManager will activate it when usb0 has carrier."
    exit 0
fi

usb_route() {
    ip -4 -o route get "$camera" | grep -E ' dev usb0 .*src 192\.168\.75\.1( |$)'
}

if [[ $changed == true || $(nmcli -g GENERAL.CON-UUID device show usb0) != "$uuid" ]] || ! usb_route >/dev/null; then
    nm_write connection up uuid "$uuid" ifname usb0
fi
if ! usb_route; then
    echo "Expected a route to $camera on usb0 from 192.168.75.1." >&2
    exit 1
fi
