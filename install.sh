#!/bin/sh
# Installs (or removes) the Project collaboration records rules in your user-level CLAUDE.md.
# Usage:  ./install.sh                install or update
#         ./install.sh --uninstall    remove
#         ./install.sh --target <path-to-CLAUDE.md>   use another file (e.g. a project CLAUDE.md)
set -eu

start='<!-- adjutant:start -->'
end='<!-- adjutant:end -->'
uninstall=0
target="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/CLAUDE.md"

while [ $# -gt 0 ]; do
  case "$1" in
    --uninstall) uninstall=1 ;;
    --target) shift; target="$1" ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

here=$(cd "$(dirname "$0")" && pwd)
source_file="$here/ADJUTANT.md"
rest=$(mktemp)
trap 'rm -f "$rest"' EXIT

had_file=0
if [ -f "$target" ]; then
  had_file=1
  cp "$target" "$target.bak"
  # Drop any previously installed block, then trim leading/trailing blank lines.
  tr -d '\r' < "$target" \
    | awk -v s="$start" -v e="$end" '$0==s{skip=1;next} $0==e{skip=0;next} !skip' \
    | awk 'NF{found=1} found{lines[++n]=$0} END{while(n>0 && lines[n] ~ /^[ \t]*$/) n--; for(i=1;i<=n;i++) print lines[i]}' \
    > "$rest"
fi

mkdir -p "$(dirname "$target")"

if [ "$uninstall" -eq 1 ]; then
  cat "$rest" > "$target"
  echo "Project collaboration records removed from $target"
  exit 0
fi

[ -f "$source_file" ] || { echo "ADJUTANT.md not found next to this script." >&2; exit 1; }

{
  if [ -s "$rest" ]; then cat "$rest"; echo; fi
  echo "$start"
  tr -d '\r' < "$source_file" | awk 'NF{found=1} found{lines[++n]=$0} END{while(n>0 && lines[n] ~ /^[ \t]*$/) n--; for(i=1;i<=n;i++) print lines[i]}'
  echo "$end"
} > "$target"

echo "Project collaboration records installed to $target"
[ "$had_file" -eq 1 ] && echo "Previous file saved as $target.bak" || true
