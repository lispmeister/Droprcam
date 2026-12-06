#!/bin/sh
# Run at installation on the camera. Preserve the rest of the firmware bootstrap.
set -eu
bootstrap=${1:-/usr/bin/bootstrap.sh}
target="\"\$(sed -n 's/^SYSLOG_SERVER=//p' /etc/droprcam-servers.conf)\""
tmp=$(mktemp "$bootstrap.XXXXXX")
trap 'rm -f "$tmp"' EXIT
cp -p "$bootstrap" "$tmp"
awk -v target="$target" '
    $1 ~ /^(\/usr)?(\/s?bin\/)?syslogd$/ {
        count++
        if (!index($0, target)) {
            # Only edit a simple syslogd invocation. Preserve other flags and comments.
            comment = ""
            if (match($0, /[[:space:]]+#/)) {
                comment = substr($0, RSTART)
                $0 = substr($0, 1, RSTART-1)
            }
            if ($0 ~ /[;&|`$<>\\"]/ || index($0, sprintf("%c", 39))) exit 1
            gsub(/[[:space:]]+-R[[:space:]]+[^[:space:]]+/, "")
            if ($0 !~ /[[:space:]]-L([[:space:]]|$)/) $0 = $0 " -L"
            if ($0 !~ /[[:space:]]-C[0-9]*([[:space:]]|$)/) $0 = $0 " -C128"
            $0 = $0 " -R " target comment
        }
    }
    {print}
    END {if (count != 1) exit 1}
' "$bootstrap" > "$tmp" || { echo "Unrecognized syslogd startup in $bootstrap" >&2; exit 1; }
sh -n "$tmp"
if ! cmp -s "$tmp" "$bootstrap"; then
    if [ ! -e "$bootstrap.pre-droprcam-syslog" ]; then
        cp -p "$bootstrap" "$bootstrap.pre-droprcam-syslog"
    fi
    mv -f "$tmp" "$bootstrap"
fi
