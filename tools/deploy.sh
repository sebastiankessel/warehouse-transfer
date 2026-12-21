#!/usr/bin/env bash
# Copies a mod folder into the Transport Fever 3 staging area (where the game loads local mods), or
# removes it again. Dev only, not shipped.
#
# Usage: tools/deploy.sh [mod-dir] [--remove]
#   mod-dir  default src/kesso247_warehouse_transfer
# The staging area is found automatically (macOS Steam); set TF3_STAGING to override.
#
# Before copying, it rewrites <mod-dir>/_content.json (the list of files under content/, the game's
# content cache). After the first upload Mod Hub writes _metadata/mod.io_fileid.txt into the staging
# copy: every _metadata file the repo lacks is copied back before the copy is replaced (commit it).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
dir="$root/src/kesso247_warehouse_transfer"
remove=0
for arg in "$@"; do
	case "$arg" in
		--remove) remove=1 ;;
		*) dir="$(cd "$arg" && pwd)" ;;
	esac
done
name="$(basename "$dir")"
[ -f "$dir/mod.json" ] || { echo "no mod.json in $dir" >&2; exit 1; }

staging="${TF3_STAGING:-$(ls -d "$HOME/Library/Application Support/Steam/userdata/"*/3493540/local/staging_area 2>/dev/null | head -n 1)}"
[ -d "$staging" ] || { echo "staging area not found; set TF3_STAGING" >&2; exit 1; }

if [ -d "$staging/$name/_metadata" ]; then
	for file in "$staging/$name/_metadata/"*; do
		[ -f "$file" ] || continue
		base="$(basename "$file")"
		if [ ! -f "$dir/_metadata/$base" ]; then
			cp "$file" "$dir/_metadata/$base"
			echo "adopted _metadata/$base; commit it"
		fi
	done
fi

rm -rf "${staging:?}/${name:?}"
if [ "$remove" -eq 1 ]; then
	echo "removed  $name"
	exit 0
fi

if [ -d "$dir/content" ]; then
	{
		printf '{\n    "archives": null,\n    "files": ['
		sep=""
		while IFS= read -r f; do
			printf '%s\n        "%s"' "$sep" "$f"
			sep=","
		done < <(cd "$dir/content" && find . -type f ! -name '.*' | sed 's#^\./##' | LC_ALL=C sort)
		printf '\n    ]\n}\n'
	} > "$dir/_content.json"
fi

cp -R "$dir" "$staging/$name"
echo "deployed $name -> $staging/$name"
