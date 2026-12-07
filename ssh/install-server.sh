#!/bin/sh
# Run as root on the camera. The installer verifies the payload before invoking this.
set -eu
umask 077
server=/usr/local/bin/dropbearmulti
hostkey=/mnt/dropcam/dropbear_ed25519_host_key
auth=/root/.ssh/authorized_keys

case "$1" in
prepare)
    stage=$2
    "$stage/dropbearmulti" dropbear -V
    mkdir -p /usr/local/bin /root/.ssh
    chown 0:0 /root/.ssh
    chmod 700 /root/.ssh
    exec 9>/root/.ssh/.droprcam-install.lock
    flock -x 9
    scratch=$(mktemp -d /usr/local/bin/.droprcam-ssh.XXXXXX)
    keydir=$(mktemp -d /mnt/dropcam/.droprcam-key.XXXXXX)
    authdir=$(mktemp -d /root/.ssh/.install.XXXXXX)
    trap 'rm -rf "$scratch" "$keydir" "$authdir"' EXIT
    if ! cmp -s "$stage/dropbearmulti" "$server"; then
        cp "$stage/dropbearmulti" "$scratch/dropbearmulti"
        chmod 755 "$scratch/dropbearmulti"
        mv -f "$scratch/dropbearmulti" "$server"
    fi
    if [ ! -e "$hostkey" ]; then
        "$server" dropbearkey -t ed25519 -f "$keydir/key" >/dev/null
        ln "$keydir/key" "$hostkey" || test -f "$hostkey"
    fi
    chown 0:0 "$hostkey"
    chmod 600 "$hostkey"
    "$server" dropbearkey -y -f "$hostkey" | grep '^ssh-ed25519 '
    touch "$auth"
    chown 0:0 "$auth"
    chmod 600 "$auth"
    # Preserve restrictions on keys already present, and ignore differences in comments.
    read -r kind blob rest < "$stage/operator.pub"
    case "$kind" in ssh-ed25519|ssh-rsa) ;; *) exit 1 ;; esac
    test -n "$blob"
    if ! awk -v kind="$kind" -v blob="$blob" '
        /^[[:space:]]*#/ { next }
        { for (i=1; i<NF; i++) if ($i==kind && $(i+1)==blob) found=1 }
        END { exit !found }' "$auth"; then
        cat "$auth" > "$authdir/authorized_keys"
        printf '\n%s %s\n' "$kind" "$blob" >> "$authdir/authorized_keys"
        mv -f "$authdir/authorized_keys" "$auth"
    fi
    ;;
retire)
    # Keep both firmware command names usable, with no copy of either old executable.
    for path in /sbin/dropbear /bin/dropbearkey; do
        if [ "$(readlink "$path" || :)" != "$server" ]; then
            links=$(mktemp -d "${path%/*}/.droprcam-link.XXXXXX")
            ln -s "$server" "$links/new"
            mv -f "$links/new" "$path"
            rmdir "$links"
        fi
    done
    ;;
*) exit 2 ;;
esac
