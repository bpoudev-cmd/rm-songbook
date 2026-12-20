#!/bin/sh
# Shared by the installer and KOReader. The chosen executable is never evaluated as shell code.
mode=$1
case "$mode" in
    probe|fetch) ;;
    *) exit 2 ;;
esac
runner_dir=${0%/*}
saved=
if [ -r "$runner_dir/curl-path" ]; then
    IFS= read -r saved < "$runner_dir/curl-path" || :
fi

run_curl() (
    if [ "$environment" = clean ]; then unset LD_LIBRARY_PATH LD_PRELOAD; fi
    exec "$binary" "$@"
)

use_candidate() {
    case "$1" in /*) ;; *) return 1 ;; esac
    [ -f "$1" ] && [ -x "$1" ] || return 1
    binary=$1
    for environment in inherited clean; do
        if version=$(run_curl -q --version 2>/dev/null); then
            # Verify HTTPS in the protocol list (a curl build may omit TLS).
            while IFS= read -r line; do
                case "$line" in
                    "Protocols: "*) case " ${line#Protocols: } " in *" https "*) return 0 ;; esac ;;
                esac
            done <<VERSION
$version
VERSION
        fi
    done
    return 1
}

selected=no
if [ "$mode" = probe ] && [ -n "${2-}" ]; then
    if use_candidate "$2"; then selected=yes; fi
else
    from_path=$(command -v curl 2>/dev/null) || from_path=
    for candidate in "$saved" "$from_path" /opt/bin/curl /usr/bin/curl /bin/curl \
        /usr/local/bin/curl /home/root/.local/bin/curl /home/root/bin/curl; do
        if use_candidate "$candidate"; then selected=yes; break; fi
    done
fi
if [ "$selected" != yes ]; then
    if [ "$mode" = fetch ]; then printf 'SONGBOOK_NO_CURL\n'; fi
    exit 1
fi
if [ "$mode" = probe ]; then printf '%s\n' "$binary"; exit 0; fi

rc=0
run_curl -q -s --location --max-redirs 3 --proto '=https' --proto-redir '=https' \
    --connect-timeout 5 --max-time 15 --max-filesize 6291456 \
    --user-agent 'Songbook-RM2/1.1' --write-out '\n%{http_code}' -- "$2" 2>/dev/null || rc=$?
printf '\nSONGBOOK_EXIT %s\n' "$rc"
