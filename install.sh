#!/bin/sh
# Install the latest stable public CLI without a Rust toolchain or sudo.
# Keep installation inside main: an incomplete curl | sh must not run it.
main() {
    set -eu
    umask 077

    fail() { printf 'UPeg install: %s\n' "$*" >&2; exit 1; }
    # The CLI invokes its bundled copy with the tag it has already checked.
    update_executable=''
    case "${1:-}:$#" in
        :0) ;;
        --self-update:4)
            tag="$2"
            update_executable="$3"
            update_version="$4"
            if [ -z "$update_executable" ] || [ -z "$update_version" ]; then
                fail 'Missing running CLI identity.'
            fi
            ;;
        *) fail 'This installer takes no options.' ;;
    esac
    for tool in curl tar uname id find awk grep mktemp chmod mv rm mkdir; do
        command -v "$tool" >/dev/null 2>&1 || fail "Required command is missing: $tool"
    done
    if command -v sha256sum >/dev/null 2>&1; then
        checksum() { sha256sum "$1" | awk '{print $1}'; }
    elif command -v shasum >/dev/null 2>&1; then
        checksum() { shasum -a 256 "$1" | awk '{print $1}'; }
    else
        fail 'SHA-256 verification needs sha256sum or shasum.'
    fi

    platform="$(uname -s)/$(uname -m)"
    if [ "$platform" = Darwin/x86_64 ] && command -v sysctl >/dev/null 2>&1; then
        translated="$(sysctl -n sysctl.proc_translated 2>/dev/null)" || translated=0
        if [ "$translated" = 1 ]; then
            platform=Darwin/arm64
        fi
    fi
    case "$platform" in
        Darwin/arm64|Darwin/aarch64) target=aarch64-apple-darwin ;;
        Linux/x86_64|Linux/amd64) target=x86_64-unknown-linux-gnu ;;
        Linux/aarch64|Linux/arm64) target=aarch64-unknown-linux-gnu ;;
        Darwin/*) fail 'The CLI archive supports Apple Silicon Macs; use the macOS app for Intel Macs: https://github.com/5pecia1/UPeg/releases/latest' ;;
        *) fail "Unsupported platform: $platform. Supported: Apple Silicon macOS, Linux x86_64 and Linux ARM64. Download manually from https://github.com/5pecia1/UPeg/releases/latest" ;;
    esac
    case "${HOME:-}" in /*) ;; *) fail 'An absolute HOME directory is required.' ;; esac
    [ -d "$HOME" ] || fail 'HOME must be an existing directory.'

    bindir="$HOME/.local/bin"
    if [ -z "$update_executable" ]; then
        mkdir -p "$bindir" || fail "Cannot create $bindir; no sudo is needed."
    elif [ ! -d "$bindir" ]; then
        fail "The running CLI is not installed at $bindir/upeg."
    fi
    # Resolve intentional parent/home symlinks; stage beside the final file.
    bindir="$(CDPATH='' cd "$bindir" && pwd -P)" || fail 'Cannot resolve the installation directory.'
    destination="$bindir/upeg"
    user_id="$(id -u)"
    check_destination() {
        managed_link=''
        if [ -L "$destination" ]; then
            # Only replace a link to a release directory created by this installer.
            linked="$(readlink "$destination")" || fail "Cannot read $destination."
            printf '%s\n' "$linked" | LC_ALL=C grep -Eq '^\.upeg-cli\.[a-zA-Z0-9]+/upeg$' \
                || fail "Preserving $destination: the symlink is not managed by this installer."
            release_dir="$bindir/${linked%/*}"
            if [ "$(find "$release_dir" -prune -type d -user "$user_id" -print)" != "$release_dir" ] \
                || [ "$(find "$bindir/$linked" -prune -type f -links 1 -user "$user_id" -print)" != "$bindir/$linked" ]; then
                fail "Preserving $destination: its target is not owned by this user."
            fi
            managed_link="$linked"
            return
        fi
        if [ -e "$destination" ] && [ ! -f "$destination" ]; then
            fail "Preserving $destination: it is not a regular file."
        fi
        if [ -f "$destination" ]; then
            owned="$(find "$destination" -type f -links 1 -user "$user_id" -print)"
            if [ "$owned" != "$destination" ] || [ ! -w "$destination" ]; then
                fail "Preserving $destination: it is not an unshared, writable file owned by this user."
            fi
        fi
    }
    check_running_cli() {
        if [ -n "$update_executable" ]; then
            # Never create a second installation or replace an inactive one.
            # Both supported systems' /bin/sh provide the same-file check.
            # shellcheck disable=SC3013
            [ "$destination" -ef "$update_executable" ] \
                || fail "The running CLI does not match the active installation at $destination."
            installed_version="$("$destination" --version)" \
                || fail 'Cannot read the installed CLI version.'
            [ "$installed_version" = "upeg $update_version" ] \
                || fail 'The installed CLI changed; run self-update again using the active CLI.'
        fi
    }
    check_destination
    check_running_cli
    work="$(mktemp -d "$bindir/.upeg-install.XXXXXX")" || fail 'Cannot create a temporary installation directory.'
    locked=''
    lock="$bindir/.upeg-install.lock"
    cleanup() {
        if [ -n "$locked" ]; then
            rmdir "$lock" || :
        fi
        rm -rf "$work"
    }
    lock_destination() {
        # Serialize the final identity check and pointer swap across installs.
        command -v rmdir >/dev/null 2>&1 || fail 'Required command is missing: rmdir'
        mkdir "$lock" 2>/dev/null || fail "Another install is publishing. Retry once it finishes. If it was interrupted, remove the empty directory $lock."
        locked=1
        check_destination
        check_running_cli
    }
    trap cleanup 0
    trap 'exit 1' 1 2 15

    repository=https://github.com/5pecia1/UPeg
    # Resolve latest once. Every following request uses this exact release.
    if [ -z "$update_executable" ]; then
        release_url="$(curl -q --head --fail --location --silent --show-error \
            --proto '=https' --proto-redir '=https' --retry 3 \
            --connect-timeout 15 --max-time 180 --output /dev/null \
            --write-out '%{url_effective}' "$repository/releases/latest")" \
            || fail 'Cannot resolve the latest public release; the existing CLI was kept.'
        case "$release_url" in "$repository/releases/tag/"*) ;; *) fail 'Unexpected latest-release URL; the existing CLI was kept.' ;; esac
        tag="${release_url#"$repository/releases/tag/"}"
    fi
    printf '%s\n' "$tag" | LC_ALL=C grep -Eq '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(\+[0-9A-Za-z]+([.-][0-9A-Za-z]+)*)?$' \
        || fail 'The latest release has no supported stable version tag; the existing CLI was kept.'
    archive="upeg-$tag-$target.tar.gz"
    base_url="$repository/releases/download/$tag"
    for file in "$archive" "$archive.sha256"; do
        curl -q --fail --location --silent --show-error \
            --proto '=https' --proto-redir '=https' --retry 3 \
            --connect-timeout 15 --max-time 180 --output "$work/$file" "$base_url/$file" \
            || fail 'A release download failed; the existing CLI was kept.'
    done
    expected="$(LC_ALL=C awk -v name="$archive" '
        NR == 1 && length($1) == 64 && $1 !~ /[^0-9a-f]/ && $0 == $1 "  " name { hash = $1 }
        END { if (NR != 1 || hash == "") exit 1; print hash }
    ' "$work/$archive.sha256")" || fail 'Invalid release checksum file; the existing CLI was kept.'
    [ "$(checksum "$work/$archive")" = "$expected" ] \
        || fail 'Release checksum mismatch; the existing CLI was kept.'

    member="upeg-$tag-$target/upeg"
    listing="$(tar -tzf "$work/$archive" "$member")" \
        || fail 'The release archive is missing its CLI; the existing CLI was kept.'
    [ "$listing" = "$member" ] || fail 'Unexpected archive members; the existing CLI was kept.'
    details="$(LC_ALL=C tar -tvzf "$work/$archive" "$member")" \
        || fail 'Cannot inspect the CLI archive; the existing CLI was kept.'
    case "$details" in
        -*" $member") ;;
        *) fail 'The archived CLI is not a regular file; the existing CLI was kept.' ;;
    esac
    tar -xOzf "$work/$archive" "$member" > "$work/upeg" \
        || fail 'Cannot extract the CLI; the existing CLI was kept.'
    chmod 755 "$work/upeg"
    version="$("$work/upeg" --version 2>"$work/version-error")" \
        || fail 'The downloaded CLI cannot run on this system (Linux may need a newer glibc); the existing CLI was kept.'
    [ "$version" = "upeg ${tag#v}" ] \
        || fail 'The downloaded CLI reports an unexpected version; the existing CLI was kept.'
    # Older release archives contain only the CLI. New archives can provide a
    # sibling ExifTool directory, which must be installed as part of the release.
    bundle="${member%/upeg}/exiftool"
    archive_members="$(tar -tzf "$work/$archive")" \
        || fail 'Cannot list the CLI archive; the existing CLI was kept.'
    if printf '%s\n' "$archive_members" | LC_ALL=C awk -v path="$bundle" '
        $0 == path || index($0, path "/") == 1 { found = 1 }
        END { exit !found }
    '; then
        for tool in ln readlink env cmp diff; do
            command -v "$tool" >/dev/null 2>&1 || fail "Required command is missing: $tool"
        done
        LC_ALL=C tar -tvzf "$work/$archive" "$bundle" > "$work/bundle-members" \
            || fail 'Cannot inspect bundled ExifTool; the existing CLI was kept.'
        LC_ALL=C awk -v path="$bundle" '
            {
                start = index($0, " " path)
                if (!start || $0 !~ /^[-d]/) exit 1
                name = substr($0, start + 1)
                sub(/\/$/, "", name)
                if (name != path && index(name, path "/") != 1) exit 1
                if (name ~ /[^A-Za-z0-9._+@\/-]/ || name ~ /(^|\/)\.\.?($|\/)/ || name ~ /\/\//) exit 1
                if (seen[name]++) exit 1
                if (name == path "/exiftool" && $0 ~ /^-/) launcher = 1
            }
            END { if (!launcher) exit 1 }
        ' "$work/bundle-members" \
            || fail 'Unsafe bundled ExifTool members; the existing CLI was kept.'
        tar -xzf "$work/$archive" -C "$work" --no-same-owner --no-same-permissions "$bundle" \
            || fail 'Cannot extract bundled ExifTool; the existing CLI was kept.'
        if ! exiftool_version="$(env -i "$work/$bundle/exiftool" -config '' -ver 2>"$work/exiftool-error")" \
            || ! printf '%s\n' "$exiftool_version" | LC_ALL=C grep -Eq '^[0-9]+\.[0-9]+$'; then
            fail 'The downloaded ExifTool cannot run on this system; the existing CLI was kept.'
        fi
        lock_destination
        existing="$bindir/${managed_link%/upeg}"
        if [ -n "$managed_link" ] && [ -x "$existing/upeg" ] \
            && [ -d "$existing/exiftool" ] && [ ! -L "$existing/exiftool" ] \
            && [ -z "$(find "$existing/exiftool" -type l -print)" ] \
            && cmp -s "$work/upeg" "$existing/upeg" \
            && LC_ALL=C diff -qr "$work/$bundle" "$existing/exiftool" >/dev/null 2>&1 \
            && [ "$(env -i "$existing/exiftool/exiftool" -config '' -ver 2>/dev/null)" = "$exiftool_version" ]; then
            : # The active release already matches this verified archive.
        else
            # Publish one pointer only after both executables have been checked.
            # Previously installed release directories may still be in use.
            release="$(mktemp -d "$bindir/.upeg-cli.XXXXXX")" || fail 'Cannot create the CLI release directory.'
            mv "$work/upeg" "$work/$bundle" "$release" || fail 'Cannot stage the CLI release.'
            ln -s "${release##*/}/upeg" "$work/upeg-link" || fail 'Cannot create the CLI launcher link.'
            check_destination
            check_running_cli
            mv -f "$work/upeg-link" "$destination" || fail 'Cannot replace the CLI; the existing CLI was kept.'
        fi
    else
        lock_destination
        mv -f "$work/upeg" "$destination" || fail 'Cannot replace the CLI; the existing CLI was kept.'
    fi
    printf 'Installed UPeg %s to %s\n' "$tag" "$destination"
    case ":${PATH:-}:" in
        *":$bindir:"*|*":$HOME/.local/bin:"*) ;;
        *)
            # shellcheck disable=SC2016 # Print a command for the user's shell profile.
            printf 'Add this directory to PATH in your shell profile:\n  export PATH="$HOME/.local/bin:$PATH"\n'
            ;;
    esac
}

main "$@"
