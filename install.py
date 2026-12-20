"""Install Songbook over USB using Python 3 and the computer's OpenSSH client."""
import argparse
import io
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tarfile

DEVICE = "root@10.11.99.1"
PLUGIN = "songbook.koplugin"
FILES = ("_meta.lua", "main.lua", "sb_source.lua", "sb_html.lua", "sb_named_entities.lua", "sb_layout.lua", "sb_chords.lua", "sb_reader.lua", "sb_fingerings.lua",
         "sb_shelf.lua", "sb_library.lua", "sb_sample.lua", "sb_curl.sh")
# Stage on the destination filesystem. A failed transfer never exposes an incomplete plugin.
INSTALL = r"""
set -eu
ko=$1
if [ -z "$ko" ]; then
    for candidate in /home/root/xovi/exthome/appload/koreader /home/root/koreader /opt/koreader; do
        if [ -f "$candidate/reader.lua" ] && [ -d "$candidate/plugins" ]; then
            ko=$candidate
            break
        fi
    done
fi
[ -f "$ko/reader.lua" ] && [ -d "$ko/plugins" ] || {
    echo 'KOReader was not found. Start it once, or supply --koreader-dir with its actual path.' >&2
    exit 1
}
dest=$ko/plugins/songbook.koplugin
update=${2:-no}
requested=${3:-}
umask 077
stage=$(mktemp -d "$ko/plugins/.songbook.XXXXXX")
lock="$ko/plugins/.songbook-install-lock"
locked=no
backup=
cleanup() {
    if [ -n "$backup" ] && [ -d "$backup/plugin" ] && [ ! -e "$dest" ]; then
        mv "$backup/plugin" "$dest" || echo "Restore the previous plugin from $backup/plugin" >&2
    fi
    if [ "$locked" = yes ]; then rmdir "$lock"; fi
    rm -rf "$stage"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
tar -xf - -C "$stage"
for f in _meta.lua main.lua sb_source.lua sb_html.lua sb_named_entities.lua sb_layout.lua sb_chords.lua sb_reader.lua sb_fingerings.lua sb_shelf.lua sb_library.lua sb_sample.lua sb_curl.sh; do
    [ -s "$stage/$f" ] || { echo "Incomplete upload: $f" >&2; exit 1; }
done
mkdir "$lock" || { echo 'Another installation is active. See the guide.' >&2; exit 1; }
locked=yes
if [ -e "$dest" ]; then
    [ "$update" = yes ] || { echo 'Songbook is already installed. Exit KOReader and rerun with --update.' >&2; exit 1; }
    [ -d "$dest" ] && [ ! -L "$dest" ] && [ -f "$dest/sb_source.lua" ] || {
        echo "Unrecognized plugin directory: $dest" >&2; exit 1
    }
    if [ -f "$dest/curl-path" ]; then cp "$dest/curl-path" "$stage/curl-path"; fi
fi
found=
if [ -n "$requested" ]; then
    found=$(/bin/sh "$stage/sb_curl.sh" probe "$requested") || {
        echo "Could not run an HTTPS-capable curl at $requested on the tablet." >&2; exit 1
    }
elif ! found=$(/bin/sh "$stage/sb_curl.sh" probe); then
    # Some package managers add a custom directory only when a login shell starts.
    login_curl=$(/bin/sh -lc 'command -v curl' </dev/null 2>/dev/null | tail -n 1)
    if [ -n "$login_curl" ]; then
        found=$(/bin/sh "$stage/sb_curl.sh" probe "$login_curl") || found=
    fi
fi
if [ -n "$found" ]; then printf '%s\n' "$found" > "$stage/curl-path"; fi
mkdir -p /home/root/songbook-scores
if [ -e "$dest" ]; then
    backup=$(mktemp -d "$ko/plugins/.songbook-backup.XXXXXX")
    mv "$dest" "$backup/plugin"
fi
mv "$stage" "$dest"
echo "Installed $dest"
if [ -n "$backup" ]; then echo "Previous plugin saved in $backup/plugin"; fi
if [ -n "$found" ]; then
    echo "Songbook curl: $found (HTTPS available)"
else
    echo 'Could not locate a runnable HTTPS curl here. In your tablet SSH shell run command -v curl, then repeat with --update --curl-path and that absolute path.'
fi
echo 'Restart KOReader, then tap Songbook beside the page controls in the file browser.'
"""
IMPORT = r"""
set -eu
umask 077
dir=/home/root/songbook-scores
mkdir -p "$dir"
dest="$dir/$1"
tmp=$(mktemp "$dir/.songbook-import.XXXXXX")
trap 'rm -f "$tmp"' EXIT
cat > "$tmp"
[ "$(wc -c < "$tmp")" -eq "$2" ] || { echo 'Incomplete transfer.' >&2; exit 1; }
ln "$tmp" "$dest" || { echo 'Could not add song. If a song with this name exists, rename your local copy.' >&2; exit 1; }
echo "Added $1. Open Saved songs in Songbook."
"""

def run_remote(script, args, data):
    command = "sh -c " + shlex.quote(script) + " songbook"
    for arg in args:
        command += " " + shlex.quote(str(arg))
    subprocess.run(["ssh", "-T", "-o", "ConnectTimeout=8", DEVICE, command], input=data, check=True)


def payload():
    out = io.BytesIO()
    directory = Path(__file__).resolve().parent / PLUGIN
    with tarfile.open(fileobj=out, mode="w", format=tarfile.USTAR_FORMAT) as tar:
        for name in FILES:
            tar.add(directory / name, arcname=name, recursive=False)
    return out.getvalue()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--koreader-dir", default="", metavar="PATH", help="KOReader directory on tablet")
    parser.add_argument("--add", type=Path, metavar="SONG.txt", help="copy a local text score instead of installing")
    parser.add_argument("--update", action="store_true", help="upgrade an installed plugin and keep a backup")
    parser.add_argument("--curl-path", default="", metavar="PATH", help="absolute path to the HTTPS curl executable on the tablet")
    args = parser.parse_args()
    if args.add and (args.update or args.curl_path):
        parser.error("--add cannot be combined with --update or --curl-path")
    if args.curl_path and (not args.curl_path.startswith("/") or any(ord(c) < 32 for c in args.curl_path)):
        parser.error("--curl-path needs an absolute path on the tablet")
    if not shutil.which("ssh"):
        parser.exit(1, "OpenSSH Client is required. See the installation guide.\n")
    try:
        if args.add:
            path = args.add
            if path.suffix.lower() != ".txt" or path.stat().st_size > 256 * 1024:
                parser.error("Choose a UTF-8 .txt file of 256 KiB or less.")
            data = path.read_bytes()
            decoded = data.decode("utf-8-sig")
            if not decoded.strip() or "\x00" in decoded:
                parser.error("The text file appears empty or contains binary data.")
            name = path.stem + ".txt"
            run_remote(IMPORT, [name, len(data)], data)
        else:
            run_remote(INSTALL, [args.koreader_dir, "yes" if args.update else "no", args.curl_path], payload())
    except (OSError, UnicodeError, subprocess.CalledProcessError) as err:
        parser.exit(1, f"Songbook could not finish: {err}\n")


if __name__ == "__main__":
    main()
