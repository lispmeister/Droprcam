#!/bin/bash
# Run as root so installer ownership checks use the same IDs as the camera.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
[[ $EUID == 0 ]] || { echo "Run this test with sudo" >&2; exit 1; }
libs=()
if [[ -d /lib64 ]]; then libs+=(--ro-bind /lib64 /lib64); fi
bwrap --unshare-all --die-with-parent --ro-bind /usr /usr \
    --ro-bind /lib /lib "${libs[@]}" --symlink usr/bin /bin --symlink usr/sbin /sbin \
    --ro-bind /etc/alternatives /etc/alternatives --dev /dev --proc /proc --tmpfs /tmp --tmpfs /root --tmpfs /usr/local/bin \
    --dir /mnt/dropcam --ro-bind-data 3 /install.sh \
    /bin/sh -eu 3<"$repo/ssh/install-server.sh" <<'CAMERA'
mkdir /tmp/stage
cd /tmp/stage
# Debian splits the two native applets. Use its real key generator in the sandbox.
cat > dropbearmulti <<'APPLET'
#!/bin/sh
applet=$1
shift
case "$applet" in
    dropbear) exec /usr/sbin/dropbear "$@" ;;
    dropbearkey) exec /usr/bin/dropbearkey "$@" ;;
    *) exit 1 ;;
esac
APPLET
chmod 755 dropbearmulti
# dropbearkey can generate operator fixtures without a system user database.
make_key() {
    dropbearkey -t ed25519 -f "$1" >/dev/null
    dropbearkey -y -f "$1" | awk '/^ssh-ed25519 / { print $1, $2 }' > "$1.pub"
}
make_key first
make_key second
cp first.pub operator.pub
sh /install.sh prepare /tmp/stage
auth=/root/.ssh/authorized_keys
host=/mnt/dropcam/dropbear_ed25519_host_key
grep -Fx "$(cat first.pub)" "$auth"
dropbearkey -y -f "$host" | grep '^ssh-ed25519 '
cp "$host" /tmp/original-host-key

# Reinstall with a new operator while preserving the original operator's options.
printf 'no-port-forwarding %s first operator\n' "$(cat first.pub)" > "$auth"
cp second.pub operator.pub
chmod 755 /root/.ssh
chmod 644 "$auth" "$host"
sh /install.sh prepare /tmp/stage
grep -Fx "no-port-forwarding $(cat first.pub) first operator" "$auth"
test "$(grep -Fxc "$(cat second.pub)" "$auth")" = 1
cp "$auth" /tmp/expected
cp first.pub operator.pub
sh /install.sh prepare /tmp/stage
cmp /tmp/expected "$auth"
cmp /tmp/original-host-key "$host"
test "$(stat -c '%u:%g %a' /root/.ssh)" = '0:0 700'
for f in "$auth" "$host"; do test "$(stat -c '%u:%g %a' "$f")" = '0:0 600'; done
echo "SSH provisioning and repeat installation passed"
CAMERA
