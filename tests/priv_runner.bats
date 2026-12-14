#!/usr/bin/env bats
# The Space Clean privileged runner (lib/priv/spaceclean-priv) runs as root
# without a password, so what it refuses is the security boundary. These cases
# drive its policy as an ordinary user inside a fixture root that stands for /.

load helpers/common

setup_file() {
    mole_test_setup_project_root
}

setup() {
    RUNNER="$PROJECT_ROOT/lib/priv/spaceclean-priv"
    ROOT="$(cd -P "$BATS_TEST_TMPDIR" && pwd)/root"
    mkdir -p "$ROOT/Library/Caches/com.example.app" "$ROOT/System/Library/Core" \
        "$ROOT/Users/me/Library/Caches/foo" "$ROOT/Users/me/Documents" \
        "$ROOT/Users/other/Library/Caches/bar" "$ROOT/private/etc" \
        "$ROOT/Library/Application Support/SpaceClean" "$ROOT/Applications/Demo.app" \
        "$ROOT/Library/LaunchDaemons" "$ROOT/Library/MoleTrashStaging/item.Ab12Cd" "$ROOT/usr/bin" \
        "$ROOT/private/var/db/diagnostics/Persist" "$ROOT/private/var/db/dslocal/nodes" \
        "$ROOT/private/var/root/.ssh" "$ROOT/private/var/log" "$ROOT/Library/Preferences/SystemConfiguration" \
        "$ROOT/Library/Logs/DiagnosticReports" "$ROOT/Library/Keychains" "$ROOT/usr/local/bin"
    touch "$ROOT/Library/Caches/com.example.app/blob" "$ROOT/private/etc/hosts" \
        "$ROOT/private/var/db/.AppleSetupDone" "$ROOT/private/var/db/diagnostics/Persist/a.tracev3" \
        "$ROOT/private/var/log/system.log.0.gz" "$ROOT/Library/Preferences/com.apple.alf.plist" \
        "$ROOT/Library/Logs/DiagnosticReports/x.ips" "$ROOT/usr/local/bin/spaceclean"
    # The runner acts only below directories nobody but root can change; in
    # the fixture that is the mode bits (ownership is the test user's).
    chmod -R go-w "$ROOT"
    export SPACECLEAN_PRIV_TEST_ROOT="$ROOT" SUDO_USER=me SUDO_UID=501 SUDO_GID=20
}

priv_check() {
    "$RUNNER" --check "$@" 2> /dev/null
}

@test "runner allows removing an app cache and an app bundle" {
    run priv_check rm -rf "$ROOT/Library/Caches/com.example.app"
    [ "$status" -eq 0 ]
    run priv_check /bin/rm -rf "$ROOT/Applications/Demo.app"
    [ "$status" -eq 0 ]
}

@test "runner allows the system folders Space Clean cleans" {
    local p
    for p in "$ROOT/private/var/db/diagnostics/Persist/a.tracev3" "$ROOT/private/var/log/system.log.0.gz" \
        "$ROOT/Library/Logs/DiagnosticReports/x.ips" "$ROOT/usr/local/bin/spaceclean"; do
        run priv_check rm -f "$p"
        [ "$status" -eq 0 ] || {
            echo "refused: $p ($status)"
            return 1
        }
    done
}

@test "runner refuses every path outside its allowlist" {
    local p
    for p in "$ROOT/private/var/db/.AppleSetupDone" "$ROOT/private/var/db/dslocal/nodes" \
        "$ROOT/private/var/root/.ssh" "$ROOT/Library/Preferences/com.apple.alf.plist" \
        "$ROOT/Library/Preferences/SystemConfiguration" "$ROOT/Library/Keychains/System.keychain" \
        "$ROOT/Users/me/Library/Caches/foo" "$ROOT/private/var/db/diagnostics" "$ROOT/usr/local/bin"; do
        run priv_check rm -rf "$p"
        [ "$status" -eq 3 ] || {
            echo "not refused: $p ($status)"
            return 1
        }
    done
}

@test "runner refuses a removal below a directory the user can change" {
    chmod 775 "$ROOT/Library/Caches/com.example.app"
    run priv_check rm -f "$ROOT/Library/Caches/com.example.app/blob"
    [ "$status" -eq 3 ]
    run "$RUNNER" --run rm -f "$ROOT/Library/Caches/com.example.app/blob"
    [ "$status" -eq 3 ]
    [ -f "$ROOT/Library/Caches/com.example.app/blob" ]
    run priv_check /bin/mv "$ROOT/Library/Caches/com.example.app/blob" "$ROOT/Library/MoleTrashStaging/item.Ab12Cd/blob"
    [ "$status" -eq 3 ]
    chmod 777 "$ROOT/Library"
    run priv_check rm -rf "$ROOT/Library/Logs/DiagnosticReports/x.ips"
    [ "$status" -eq 3 ]
}

@test "runner refuses system, structural, other users' and its own paths" {
    local p
    for p in "$ROOT/System/Library/Core" "$ROOT/Library/Caches" "$ROOT/Library" \
        "$ROOT/Users/other/Library/Caches/bar" "$ROOT/Users/me/Documents" \
        "$ROOT/Users/me/Library" "$ROOT/private/etc/hosts" "$ROOT/usr/bin/true" \
        "$ROOT/Library/Application Support/SpaceClean" "$ROOT/Library/MoleTrashStaging" \
        "$ROOT/Applications/Utilities" "$ROOT/Library/Caches/../Keychains"; do
        run priv_check rm -rf "$p"
        [ "$status" -eq 3 ] || {
            echo "not refused: $p ($status)"
            return 1
        }
    done
}

@test "runner refuses a removal reached through a linked ancestor" {
    ln -s "$ROOT/System" "$ROOT/Users/me/Library/Caches/sys"
    run priv_check rm -rf "$ROOT/Users/me/Library/Caches/sys/Library"
    [ "$status" -eq 3 ]
}

@test "runner --run removes from inside the resolved parent" {
    run "$RUNNER" --run rm -rf "$ROOT/Library/Caches/com.example.app"
    [ "$status" -eq 0 ]
    [ ! -e "$ROOT/Library/Caches/com.example.app" ]
    [ -d "$ROOT/Library/Caches" ]
    run "$RUNNER" --run rm -f "$ROOT/private/etc/hosts"
    [ "$status" -eq 3 ]
    [ -f "$ROOT/private/etc/hosts" ]
}

@test "runner refuses commands Space Clean does not run as root" {
    run priv_check cp "$ROOT/private/etc/hosts" "$ROOT/Library/x"
    [ "$status" -eq 3 ]
    run priv_check /bin/sh -c "id"
    [ "$status" -eq 3 ]
    run priv_check tee "$ROOT/private/etc/sudoers.d/x"
    [ "$status" -eq 3 ]
    run priv_check chmod 4755 "$ROOT/Library/MoleTrashStaging/item.Ab12Cd"
    [ "$status" -eq 3 ]
    run priv_check chown 0:0 "$ROOT/Users/me/Library/Caches/foo"
    [ "$status" -eq 3 ]
    run priv_check launchctl load "$ROOT/Library/LaunchDaemons/x.plist"
    [ "$status" -eq 3 ]
    run priv_check /usr/libexec/PlistBuddy -c "Set :Program /bin/sh" "$ROOT/Library/LaunchDaemons/x.plist"
    [ "$status" -eq 3 ]
    run priv_check /usr/libexec/PlistBuddy -c "Print" "$ROOT/private/etc/hosts" "$ROOT/Library/LaunchDaemons/x.plist"
    [ "$status" -eq 3 ]
    run priv_check /usr/libexec/PlistBuddy -c "Print :Program" "$ROOT/Library/LaunchDaemons/x.plist"
    [ "$status" -eq 0 ]
    run priv_check dscacheutil -q user
    [ "$status" -eq 3 ]
    run priv_check pkill -9 -x loginwindow
    [ "$status" -eq 3 ]
    run priv_check pkill -x Demo
    [ "$status" -eq 3 ]
    run priv_check /bin/launchctl kill SIGHUP system/com.crowdstrike.falcond
    [ "$status" -eq 3 ]
    run priv_check /bin/launchctl kill SIGKILL system/com.apple.mDNSResponder
    [ "$status" -eq 3 ]
    run priv_check rm -rf --no-preserve-root /
    [ "$status" -eq 3 ]
}

@test "runner accepts the fixed maintenance commands word for word" {
    run priv_check dscacheutil -flushcache
    [ "$status" -eq 0 ]
    run priv_check route -n flush
    [ "$status" -eq 0 ]
    run priv_check diskutil resetUserPermissions / 501
    [ "$status" -eq 0 ]
    run priv_check diskutil resetUserPermissions / 0
    [ "$status" -eq 3 ]
    run priv_check /bin/launchctl kill SIGHUP system/com.apple.mDNSResponder
    [ "$status" -eq 0 ]
    run priv_check /usr/libexec/PlistBuddy -c "Print :Program" "$ROOT/Library/LaunchDaemons/x.plist"
    [ "$status" -eq 0 ]
}

@test "runner find is read-only: stat through -exec, never -delete" {
    run priv_check find "$ROOT/Library/Caches" -type f -exec /usr/bin/stat -f %z {} +
    [ "$status" -eq 0 ]
    run priv_check find "$ROOT/Library/Caches" -exec /bin/sh -c "id" \;
    [ "$status" -eq 3 ]
    run priv_check find -L "$ROOT/Library/Caches/com.example.app" -delete
    [ "$status" -eq 3 ]
    run priv_check find "$ROOT/Library/Caches/com.example.app" -name "*.tmp" -delete
    [ "$status" -eq 3 ]
    run priv_check find "$ROOT/private/etc" -delete
    [ "$status" -eq 3 ]
    run priv_check find "$ROOT/Library/Caches" -exec /usr/bin/stat -f %z -delete \;
    [ "$status" -eq 0 ]
}

@test "runner moves only removable items into a Trash staging directory" {
    run priv_check /bin/mv "$ROOT/Library/Caches/com.example.app" "$ROOT/Library/MoleTrashStaging/item.Ab12Cd/item"
    [ "$status" -eq 0 ]
    run priv_check /bin/mv "$ROOT/Library/Caches/com.example.app" "$ROOT/Library/LaunchDaemons/evil.plist"
    [ "$status" -eq 3 ]
    run priv_check /bin/mv "$ROOT/private/etc/hosts" "$ROOT/Library/MoleTrashStaging/item.Ab12Cd/hosts"
    [ "$status" -eq 3 ]
    run priv_check /usr/sbin/chown -Rhx 501:20 "$ROOT/Library/MoleTrashStaging/item.Ab12Cd/item"
    [ "$status" -eq 0 ]
    run priv_check /usr/sbin/chown -Rhx 0:0 "$ROOT/Library/MoleTrashStaging/item.Ab12Cd"
    [ "$status" -eq 3 ]
    run priv_check /usr/sbin/chown 502:20 "$ROOT/Library/MoleTrashStaging/item.Ab12Cd"
    [ "$status" -eq 3 ]
}

@test "runner hands over only the staged item and its root-owned item directory" {
    local item="$ROOT/Library/MoleTrashStaging/item.Ab12Cd"
    mkdir "$item/item"
    run priv_check /usr/sbin/chown -Rhx 501:20 "$item/item"
    [ "$status" -eq 0 ]
    run priv_check /usr/sbin/chown 501:20 "$item"
    [ "$status" -eq 0 ]
    # A link in the item directory would hand its target to the user.
    ln -s "$ROOT/private/etc/hosts" "$item/hosts"
    run priv_check /usr/sbin/chown 501:20 "$item/hosts"
    [ "$status" -eq 3 ]
    run priv_check /usr/sbin/chown -Rhx 501:20 "$item/hosts"
    [ "$status" -eq 3 ]
    run priv_check /usr/sbin/chown 501:20 "$item/item"
    [ "$status" -eq 3 ]
    # Through a linked ancestor, or once the item directory is the user's.
    ln -s "$item" "$ROOT/Library/Caches/stage-link"
    run priv_check /usr/sbin/chown -Rhx 501:20 "$ROOT/Library/Caches/stage-link/item"
    [ "$status" -eq 3 ]
    chmod 777 "$item"
    run priv_check /usr/sbin/chown -Rhx 501:20 "$item/item"
    [ "$status" -eq 3 ]
    run priv_check /usr/sbin/chown 501:20 "$item"
    [ "$status" -eq 3 ]
    run priv_check /usr/sbin/chown 501:20 "$item" "$item"
    [ "$status" -eq 3 ]
}

@test "runner batch worker gets only regular files on physical paths" {
    local worker cache="$ROOT/Library/Caches/com.example.app"
    worker=$(python3 - "$PROJECT_ROOT/lib/core/file_ops.sh" << 'PY'
import sys
text = open(sys.argv[1], encoding="utf-8").read()
start = text.index("-n xargs -0 /bin/sh -c '") + len("-n xargs -0 /bin/sh -c '")
sys.stdout.write(text[start:text.index("' sh \"$STAT_BSD\"", start)])
PY
    )
    mkdir "$cache/sub"
    ln -s "$cache" "$ROOT/Library/Caches/link-dir"
    ln -s "$cache/blob" "$cache/blob-link"
    # shellcheck disable=SC2016 # expanded by the inner bash, from its arguments
    run env SPACECLEAN_PRIV_TEST_BATCH_PRINT=1 bash -c '
        printf "1:2:3:%s\0" "$1/blob" "$2/blob" "$1/blob-link" "$1/sub" "$3" |
            "$4" --run xargs -0 /bin/sh -c "$5" sh stat -mtime 0
    ' sh "$cache" "$ROOT/Library/Caches/link-dir" "$ROOT/private/etc/hosts" "$RUNNER" "$worker"
    [ "$status" -eq 0 ]
    [ "$output" = "1:2:3:$cache/blob" ]
}

@test "runner asks the user before removing another program's files" {
    mkdir -p "$ROOT/Library/Application Support/Demo/data" "$ROOT/Applications/Other.app"
    chmod -R go-w "$ROOT"
    # Declined: nothing is removed.
    run env SPACECLEAN_PRIV_TEST_CONFIRM=no "$RUNNER" --run rm -rf "$ROOT/Applications/Demo.app"
    [ "$status" -eq 88 ]
    [ -d "$ROOT/Applications/Demo.app" ]
    # No dialog possible: nothing is removed, and the shim asks for the password.
    run env SPACECLEAN_PRIV_TEST_CONFIRM=unavailable "$RUNNER" --run rm -rf "$ROOT/Library/Application Support/Demo/data"
    [ "$status" -eq 89 ]
    [ -d "$ROOT/Library/Application Support/Demo/data" ]
    run env SPACECLEAN_PRIV_TEST_CONFIRM=no "$RUNNER" --run /bin/mv "$ROOT/Applications/Other.app" \
        "$ROOT/Library/MoleTrashStaging/item.Ab12Cd/item"
    [ "$status" -eq 88 ]
    [ -d "$ROOT/Applications/Other.app" ]
    # Approved: removed, and the same item does not ask again right away.
    run env SPACECLEAN_PRIV_TEST_CONFIRM=yes "$RUNNER" --run rm -rf "$ROOT/Library/Application Support/Demo/data"
    [ "$status" -eq 0 ]
    [ ! -e "$ROOT/Library/Application Support/Demo/data" ]
    run env SPACECLEAN_PRIV_TEST_CONFIRM=no "$RUNNER" --run rm -rf "$ROOT/Library/Application Support/Demo"
    [ "$status" -eq 0 ]
    [ ! -e "$ROOT/Library/Application Support/Demo" ]
    run env SPACECLEAN_PRIV_TEST_CONFIRM=no "$RUNNER" --run rm -rf "$ROOT/Applications/Demo.app"
    [ "$status" -eq 88 ]
    # Caches, logs and the system's own folders are routine and never ask.
    run env SPACECLEAN_PRIV_TEST_CONFIRM=no "$RUNNER" --run rm -f "$ROOT/Library/Logs/DiagnosticReports/x.ips" \
        "$ROOT/private/var/log/system.log.0.gz"
    [ "$status" -eq 0 ]
    [ ! -e "$ROOT/Library/Logs/DiagnosticReports/x.ips" ]
    # --check never asks, so the shim can still decide where a command goes.
    run env SPACECLEAN_PRIV_TEST_CONFIRM=no "$RUNNER" --check rm -rf "$ROOT/Applications/Demo.app"
    [ "$status" -eq 0 ]
}

@test "sudo shim asks for the password when the runner could not show its dialog" {
    local log="$BATS_TEST_TMPDIR/sudo.log"
    local fake_sudo="$BATS_TEST_TMPDIR/fake-sudo"
    local fake_runner="$BATS_TEST_TMPDIR/fake-runner"
    cat > "$fake_sudo" << EOF
#!/bin/bash
printf 'sudo %s\n' "\$*" >> "$log"
[[ "\${1:-}" == "-n" ]] && shift
[[ "\${1:-}" == "$fake_runner" ]] && exec "\$@"
exit 0
EOF
    cat > "$fake_runner" << EOF
#!/bin/bash
printf 'runner %s\n' "\$*" >> "$log"
[[ "\$1" == "--run" && "\$4" == "/Applications/A.app" ]] && exit 89
[[ "\$1" == "--run" && "\$4" == "/Applications/B.app" ]] && exit 88
exit 0
EOF
    chmod +x "$fake_sudo" "$fake_runner"
    run env MOLE_TEST_MODE=1 SPACECLEAN_PRIV_TEST_RUNNER="$fake_runner" SPACECLEAN_PRIV_TEST_SUDO="$fake_sudo" \
        "$PROJECT_ROOT/lib/priv/shim/sudo" rm -rf /Applications/A.app
    [ "$status" -eq 0 ]
    grep -qx "sudo rm -rf /Applications/A.app" "$log"
    : > "$log"
    run env MOLE_TEST_MODE=1 SPACECLEAN_PRIV_TEST_RUNNER="$fake_runner" SPACECLEAN_PRIV_TEST_SUDO="$fake_sudo" \
        "$PROJECT_ROOT/lib/priv/shim/sudo" rm -rf /Applications/B.app
    [ "$status" -eq 88 ]
    run grep -cx "sudo rm -rf /Applications/B.app" "$log"
    [ "$output" = "0" ]
}

@test "runner batch worker hash matches the worker in file_ops.sh" {
    local expected actual
    expected=$(python3 "$PROJECT_ROOT/scripts/priv_batch_sha.py")
    actual=$(sed -n 's/^BATCH_SCRIPT_SHA256=//p' "$RUNNER")
    [ -n "$expected" ]
    [ "$expected" = "$actual" ]
}

@test "app hashes of the runner and installer match the files" {
    local swift="$PROJECT_ROOT/app/Sources/SpaceClean/Engine/PrivFiles.swift" runner installer
    runner=$(shasum -a 256 "$PROJECT_ROOT/lib/priv/spaceclean-priv" | cut -c1-64)
    installer=$(shasum -a 256 "$PROJECT_ROOT/lib/priv/install-priv.sh" | cut -c1-64)
    grep -q "runnerSHA256 = \"$runner\"" "$swift" || {
        echo "run scripts/priv_file_sha.sh"
        return 1
    }
    grep -q "installerSHA256 = \"$installer\"" "$swift"
}

@test "runner refuses an unknown batch worker script" {
    run priv_check xargs -0 /bin/sh -c 'rm -rf "$@"' sh /usr/bin/stat -mtime 0
    [ "$status" -eq 3 ]
}

@test "sudo shim hands accepted commands to the runner and the rest to sudo" {
    local log="$BATS_TEST_TMPDIR/sudo.log"
    local fake_sudo="$BATS_TEST_TMPDIR/fake-sudo"
    local fake_runner="$BATS_TEST_TMPDIR/fake-runner"
    cat > "$fake_sudo" << EOF
#!/bin/bash
printf 'sudo %s\n' "\$*" >> "$log"
[[ "\${1:-}" == "-n" ]] && shift
[[ "\${1:-}" == "$fake_runner" ]] && exec "\$@"
exit 0
EOF
    cat > "$fake_runner" << EOF
#!/bin/bash
printf 'runner %s\n' "\$*" >> "$log"
[[ "\$1" == "--check" && "\$2" == "cp" ]] && exit 3
exit 0
EOF
    chmod +x "$fake_sudo" "$fake_runner"

    run env MOLE_TEST_MODE=1 SPACECLEAN_PRIV_TEST_RUNNER="$fake_runner" SPACECLEAN_PRIV_TEST_SUDO="$fake_sudo" \
        "$PROJECT_ROOT/lib/priv/shim/sudo" -n rm -rf /Library/Caches/x
    [ "$status" -eq 0 ]
    grep -qx "runner --run rm -rf /Library/Caches/x" "$log"

    : > "$log"
    run env MOLE_TEST_MODE=1 SPACECLEAN_PRIV_TEST_RUNNER="$fake_runner" SPACECLEAN_PRIV_TEST_SUDO="$fake_sudo" \
        "$PROJECT_ROOT/lib/priv/shim/sudo" cp a b
    [ "$status" -eq 0 ]
    grep -qx "sudo cp a b" "$log"
    run grep -c "^runner --run" "$log"
    [ "$output" = "0" ]

    : > "$log"
    run env MOLE_TEST_MODE=1 SPACECLEAN_PRIV_TEST_RUNNER="$fake_runner" SPACECLEAN_PRIV_TEST_SUDO="$fake_sudo" \
        "$PROJECT_ROOT/lib/priv/shim/sudo" -n true
    [ "$status" -eq 0 ]
    grep -qx "runner --ping" "$log"
}

@test "sudo.sh puts the shim first on PATH only when the runner is available" {
    run env MOLE_TEST_MODE=1 PATH="/usr/bin:/bin" /bin/bash -c "source '$PROJECT_ROOT/lib/core/sudo.sh'; printf '%s' \"\$PATH\""
    [ "$output" = "/usr/bin:/bin" ]
    run env MOLE_TEST_MODE=1 SPACECLEAN_PRIV_TEST_RUNNER=/bin/true PATH="/usr/bin:/bin" \
        /bin/bash -c "source '$PROJECT_ROOT/lib/core/sudo.sh'; printf '%s' \"\$PATH\""
    [ "$output" = "$PROJECT_ROOT/lib/priv/shim:/usr/bin:/bin" ]
}
