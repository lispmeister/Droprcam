#!/bin/sh
set -eu
hook=$1
dir=$(dirname "$0")

# Keep the verified sibling hook byte-for-byte when it already handles the
# stock firmware's gadget switch and retries after bootstrap.
if ! grep -Fq 'rmmod g_file_storage' "$hook" ||
   ! grep -Fq 'ifconfig usb0 192.168.75.2 netmask 255.255.255.0 up' "$hook" ||
   ! grep -Eq 'if ! (ifconfig usb0|ip -4 addr show dev usb0)' "$hook"; then
    cat "$dir/camera-usb0.sh"
    printf '\n'
fi
cat "$hook"
