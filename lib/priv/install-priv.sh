#!/bin/bash
# Installs the Space Clean privileged runner and the sudoers rule that lets one
# user run it, and only it, without a password. Runs as root, once: the app
# starts it through the macOS administrator prompt, or run it in Terminal:
#
#   sudo /bin/bash lib/priv/install-priv.sh "$(id -un)" lib/priv/spaceclean-priv
#   sudo /bin/bash lib/priv/install-priv.sh --uninstall
#
# The runner can also remove itself, without a password:
#   sudo "/Library/Application Support/SpaceClean/spaceclean-priv" --uninstall
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 022

runner_dir="/Library/Application Support/SpaceClean"
runner="$runner_dir/spaceclean-priv"
sudoers_file=/etc/sudoers.d/spaceclean-priv
legacy_file=/etc/sudoers.d/spaceclean

fail() {
    printf 'install-priv: %s\n' "$*" >&2
    exit 1
}

[[ $EUID -eq 0 ]] || fail "run as root (sudo)"

if [[ "${1:-}" == "--uninstall" ]]; then
    rm -f -- "$sudoers_file"         # SAFE: exact file this script installs
    rm -f -- "$runner" "$runner.new" # SAFE: exact files this script installs
    rmdir -- "$runner_dir" 2> /dev/null || true
    echo "ok"
    exit 0
fi

user_name="${1:-}"
source_file="${2:-}"

[[ "$user_name" =~ ^[A-Za-z_][A-Za-z0-9_.-]*$ ]] || fail "invalid user name"
user_uid=$(id -u "$user_name" 2> /dev/null) || fail "unknown user $user_name"
[[ "$user_uid" != "0" ]] || fail "refusing root"
[[ -f "$source_file" && ! -L "$source_file" ]] || fail "runner source missing"
head -n 3 "$source_file" | grep -q 'Space Clean privileged runner' || fail "not the Space Clean runner"
/bin/bash -n "$source_file" || fail "runner does not parse"

# The runner folder and every folder above it must be root's and not writable
# by anyone else, or the user could replace the runner sudo trusts.
[[ -L "$runner_dir" ]] && fail "$runner_dir is a link"
mkdir -p "$runner_dir"
chown root:wheel "$runner_dir"
chmod 755 "$runner_dir"
probe="$runner_dir"
while [[ "$probe" != "/" ]]; do
    [[ -L "$probe" ]] && fail "$probe is a link"
    owner=$(/usr/bin/stat -f%u "$probe")
    mode=$(/usr/bin/stat -f%Lp "$probe")
    [[ "$owner" == "0" ]] || fail "$probe is not owned by root"
    (((8#$mode & 022) == 0)) || fail "$probe is writable by others"
    probe=$(dirname "$probe")
done

# Copy first, then check the copy: what sudo will run is the root-owned file,
# not the source the user could still change.
install -o root -g wheel -m 0755 "$source_file" "$runner.new"
head -n 3 "$runner.new" | grep -q 'Space Clean privileged runner' || {
    rm -f -- "$runner.new" # SAFE: exact temp copy created above
    fail "copied runner is not the Space Clean runner"
}
mv -f "$runner.new" "$runner"

tmp=$(mktemp /private/tmp/spaceclean-sudoers.XXXXXX)
trap 'rm -f "$tmp"' EXIT # SAFE: temp file this script created
cat > "$tmp" << EOF
# Space Clean: $user_name may run the Space Clean privileged runner, and nothing
# else, without a password. The runner refuses anything Space Clean does not do.
# Remove with: sudo "$runner" --uninstall
Cmnd_Alias SPACECLEAN_PRIV = /Library/Application\\ Support/SpaceClean/spaceclean-priv
Defaults!SPACECLEAN_PRIV env_reset, !setenv
$user_name ALL=(root) NOPASSWD: SPACECLEAN_PRIV
EOF
visudo -cf "$tmp" > /dev/null || fail "sudoers rule did not validate"
install -o root -g wheel -m 0440 "$tmp" "$sudoers_file"

# The earlier "authenticate once until restart" rule let every app of this
# user use sudo after one password; this one replaces it.
if [[ -f "$legacy_file" ]] && grep -q 'Space-Clean: one sudo authentication lasts until restart' "$legacy_file"; then
    rm -f "$legacy_file" # SAFE: exact file the removed app/sudo_until_reboot.sh installed
fi

visudo -c > /dev/null || {
    rm -f "$sudoers_file" # SAFE: exact file this script installed
    fail "sudoers did not validate after install; rule removed"
}
echo "ok"
