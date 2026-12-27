#!/bin/sh
# https://github.com/wubbl0rz/release.sh at this commit makes the releases; release.conf has the settings.
# RELEASE_SH=FOLDER takes a local copy of it instead.
set -eu
commit=0000000000000000000000000000000000000000 # release.sh
tool=https://github.com/wubbl0rz/release.sh
case ${RELEASE_SH:-}$commit in
*[!0]*) ;;
*) commit=$(git ls-remote "$tool" master) commit=${commit%%[!0-9a-f]*} ;; # a new project: the newest
esac
dir=${RELEASE_SH:-${XDG_CACHE_HOME:-$HOME/.cache}/release.sh/$commit}
if [ ! -d "$dir" ]; then
	rm -rf "$dir.new"
	git init -q "$dir.new"
	git -C "$dir.new" fetch -q --depth 1 "$tool" "$commit"
	git -C "$dir.new" -c advice.detachedHead=false checkout -q "$commit"
	mv "$dir.new" "$dir"
fi
cd "$(dirname "$0")"
exec "$dir/release.sh" "$@"
