#!/usr/bin/env bash
# Lays out the chd-curator double for one test: <dest> (a folder of the test's own making, first on PATH through
# tests/curator-double.config) gets a `chd-curator` (a copy of the one beside this script), its fail-rules.txt (the
# rules text, see chd-curator for the line format) and a `python` script that runs the real curator's interpreter. That
# last one is a script, not a link: a symbolic link to a venv's python loses the venv, and bin/curator-python finds the
# python of a #!/bin/sh launcher beside it. The real chd-curator is the first one on PATH now (the double's folder is
# not on it yet).
# Usage: install.sh <dest> <rules text>
set -euo pipefail
dest="$1"; rules="$2"
here="$(cd "$(dirname "$0")" && pwd)"
rm -rf "$dest"; mkdir -p "$dest"
real="$(command -v chd-curator)"
py="$("$here/../../../bin/curator-python" "$real")"
printf "#!/bin/sh\nexec '%s' \"\$@\"\n" "$py" > "$dest/python"
chmod +x "$dest/python"
cp "$here/chd-curator" "$dest/chd-curator"
chmod +x "$dest/chd-curator"
printf '%s' "$rules" > "$dest/fail-rules.txt"
