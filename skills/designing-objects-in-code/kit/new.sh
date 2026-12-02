#!/bin/sh
# new.sh - Make a folder an object project: design.py to write, a Makefile
# that runs the kit, checks/ for check scripts, out/ ignored by git.
#
#     sh kit/new.sh path/to/folder
#
# Leaves alone any of those files the folder already has. Sets up the kit's
# Python the first time.
set -e
KIT=$(cd "$(dirname "$0")" && pwd)
DIR=${1:?usage: new.sh FOLDER}
mkdir -p "$DIR/checks"
[ -e "$DIR/design.py" ] || cp "$KIT/template/design.py" "$DIR/design.py"
[ -e "$DIR/Makefile" ] || sed "s|@KIT@|$KIT|" "$KIT/template/Makefile" > "$DIR/Makefile"
[ -e "$DIR/.gitignore" ] || printf 'out/\n*.blend1\n' > "$DIR/.gitignore"
[ -x "$KIT/.venv/bin/python" ] || sh "$KIT/setup.sh"
echo "Ready: write $DIR/design.py, then run make in $DIR"
