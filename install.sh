#!/bin/sh
# install.sh - Link the designing-objects-in-code skill into Claude Code and set
# up its Python (build123d and friends, via uv). Safe to run again.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SKILLS="$HOME/.claude/skills"
LINK="$SKILLS/designing-objects-in-code"
mkdir -p "$SKILLS" "$HOME/.kiln"
if [ -L "$LINK" ] || [ ! -e "$LINK" ]; then
    ln -sfn "$HERE/skills/designing-objects-in-code" "$LINK"
    echo "Linked $LINK"
else
    echo "$LINK already exists and isn't a link: leaving it alone" >&2
fi
sh "$HERE/skills/designing-objects-in-code/kit/setup.sh"
