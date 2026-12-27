#!/bin/bash
# Makes a release of the project in the current folder, which has a release.conf.
#
#	release.sh [--yes] [VERSION]             a release of HEAD, in dist/vVERSION
#	release.sh build VERSION                 only its files: no tag, no signature
#	release.sh rehearse                      two releases with a throwaway key, installed in containers
#	release.sh live [VERSION]                do people get the newest release?
#	release.sh update                        take the newest release.sh of GitHub for this project
#	release.sh private [REV]                 would a push of REV make something private public?
#	release.sh publish site|programs TAG DIR what GitHub does with a release that is out
#
# Pushes nothing and has no key: it prints what to paste on the machine that has the keys.
# RELEASE_VIA is the ssh name of this machine there (HOST.vmchamp).
set -euo pipefail
here=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)" # in a container a git worktree is none
die() { echo "error: $*" >&2; exit 1; }

# what a release.conf can leave out
title='' minisign='' aur='' program='' container='' site='' suite=stable keep=3 space=4 heading='%s - %s'
changelogs=(CHANGELOG.md) fingerprint=() build_args=()
images='debian:13 ubuntu:24.04 ubuntu:26.04 fedora:latest almalinux:10'
steps_apt='' steps_dnf='' setup='' installed=''
check() { :; }   # before the tag
prepare() { :; } # before the build
files() { :; }   # more files for the release, into the folder $1
verify() { :; }  # more signatures of the release in the folder $1
rehearse() { :; } # more throwaway keys, in the copy that a rehearsal works with
[ -f release.conf ] || die "no release.conf in $PWD"
. ./release.conf # name, repo, key, gnupg, dockerfile, mail and says have to be there
title=${title:-$name}
url=https://github.com/$repo
tool=https://github.com/wubbl0rz/release.sh
pages=https://${repo%/*}.github.io/${repo#*/}
releases=${RELEASES:-$url/releases/download} # another place in a rehearsal
pattern='[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)\.[0-9]+)?'

sorted() { sed 's/^v//; s/-/~/' | sort -V | sed 's/~/-/'; } # versions, the newest last
tags() { git tag "$@" -l 'v*' | grep -xE "v$pattern" | sorted || :; }
next() { # the versions after $1, the most likely first
	[[ $1 =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)(-([a-z]+)\.([0-9]+))?$ ]] || { echo 0.1.0-beta.1; return; }
	local a=${BASH_REMATCH[1]} b=${BASH_REMATCH[2]} c=${BASH_REMATCH[3]} kind=${BASH_REMATCH[5]} n=${BASH_REMATCH[6]}
	case $kind in
	'') echo "$a.$b.$((c + 1)) $a.$((b + 1)).0 $((a + 1)).0.0 $a.$((b + 1)).0-beta.1" ;;
	rc) echo "$a.$b.$c-rc.$((n + 1)) $a.$b.$c" ;;
	*) echo "$a.$b.$c-$kind.$((n + 1)) $a.$b.$c-rc.1 $a.$b.$c" ;;
	esac
}
# fetch TAG FILE TO: from a release; 1 when it is not there
fetch() {
	local code
	code=$(curl -sSL --retry 3 --max-time 1800 -o "$3" -w '%{http_code}' "$releases/$1/$2") || code=$?
	case $code in
	200) ;;
	000) [ -f "$3" ] ;; # file://
	404 | *37) rm -f "$3"; return 1 ;;
	*) die "$releases/$1/$2: $code" ;;
	esac
}

yes='' only='' version=''
case ${1:-} in
rehearse | live | update | private | publish)
	. "$here/$1.sh"
	exit
	;;
build) only=1; shift ;;
esac
for a; do
	case $a in
	--yes) yes=1 ;;
	-*) die "unknown option $a, see $here/release.sh" ;;
	*) version=${a#v} ;;
	esac
done

log=$(mktemp)
trap 'rm -f "$log"' EXIT
# run COMMAND...: its output only when it fails, $failed is its exit code. Not in an "if" or "||":
# there bash would go on after a failing line of the command.
run() {
	set +e
	(set -e; "$@") >"$log" 2>&1
	failed=$?
	set -e
	[ $failed = 0 ] || tail -n 40 "$log" >&2
}
build() { # TARGET ARG...: of the commit, never of the working tree
	local target=$1
	shift
	git archive HEAD | nice docker buildx build --progress=plain -f "$dockerfile" --target "$target" "$@" -
}
make() { # DIR: the files of the release
	rm -rf "$1"
	echo "building, some minutes ..."
	run prepare
	[ $failed = 0 ] || die "prepare failed"
	run build out --build-arg VERSION="$version" --build-arg COMMIT="$(git rev-parse --short HEAD)" \
		--build-arg SOURCE_DATE_EPOCH="$(git log -1 --format=%ct)" "${build_args[@]}" --output type=local,dest="$1"
	[ $failed = 0 ] || die "the build failed"
	run files "$1"
	[ $failed = 0 ] || die "the other files failed"
}

if [ "$only" ]; then
	[[ $version =~ ^$pattern$ ]] || die "which version? 1.4.2 or 1.5.0-beta.1"
	[ -z "$(git status --porcelain)" ] || echo "not in the build: what is not committed"
	make "dist/v$version"
	ls -lh "dist/v$version"
	exit
fi

# --- which version ---
newest=$(tags | tail -n 1)
here_tag=$(tags --points-at HEAD | tail -n 1) # a release that broke off goes on
if [ -z "$version" ] && [ "$here_tag" ]; then
	version=$here_tag
elif [ -z "$version" ]; then
	read -ra choices <<<"$(next "$newest")"
	[ -t 0 ] || die "no terminal to ask for the version: --yes ${choices[0]}"
	echo "The newest release is ${newest:-none}. This one:"
	for i in "${!choices[@]}"; do echo "  $((i + 1))) ${choices[i]}"; done
	read -rp 'number or version [1]: ' a
	a=${a:-1}
	if [[ $a =~ ^[0-9]+$ ]]; then version=${choices[a - 1]:-}; else version=${a#v}; fi
fi
[[ $version =~ ^$pattern$ ]] || die "no version: $version"
tag=v$version out=dist/v$version work=dist/.work-v$version
branch=$(git branch --show-current) via=${RELEASE_VIA:-$(hostname).vmchamp}

# --- checks, all problems at once ---
problems=()
wrong() { problems+=("$*"); }
section() { # NAME FILE: the text below "## NAME"
	awk -v h="$1" '/^## / { on = ($2 == h || $2 == "v" h); next } on' "$2" | sed '/./,$!d'
}
[ -z "$(git status --porcelain)" ] || wrong "there are changes that are not committed"
[ "$branch" ] || wrong "HEAD is on no branch"
if [ "$here_tag" = "$version" ]; then
	for f in "${changelogs[@]}"; do [ "$(section "$version" "$f")" ] || wrong "$f has no section $version"; done
else
	[ -z "$(git tag -l "$tag")" ] || wrong "$tag is there already, on another commit"
	[ "$(printf '%s\n' "$newest" "$version" | sorted | tail -n 1)" = "$version" ] || wrong "$version is older than $newest"
	for f in "${changelogs[@]}"; do [ "$(section Unreleased "$f")" ] || wrong "$f has nothing under Unreleased"; done
fi
latest=$(curl -fsSo /dev/null --max-time 20 -w '%{redirect_url}' "$url/releases/latest" 2>/dev/null | sed -n 's|.*/tag/||p') || :
[ -z "$latest" ] || [ "$(git tag -l "$latest")" ] || [ "${RELEASES:-}" ] || wrong "GitHub has $latest, git here does not: git fetch --tags"
if [ "$latest" ] && public=$(curl -fsS --max-time 20 "$pages/deb/Packages") && ! grep -qF "_${latest#v}_" <<<"$public"; then
	echo "NOTE: people do not get $latest from the public repositories, they have an older one: $url/actions"
fi
(set -- update --check; . "$here/update.sh") || wrong "release.sh or release.yml of the project are not as release.sh $(git -C "$here" rev-parse --short HEAD) has them: release.sh update"
if [ -z "${RELEASES:-}" ]; then
	new=$(GIT_TERMINAL_PROMPT=0 timeout 20 git ls-remote "$tool" master 2>/dev/null | cut -f1) || :
	[ -z "$new" ] || [ "$new" = "$(git -C "$here" rev-parse HEAD)" ] || echo "NOTE: there is a new release.sh. To take it: release.sh update, then rehearse"
fi
if [ -f go.mod ]; then
	go=$(sed -n 's/^toolchain go//p; s/^go //p' go.mod | tail -n 1)
	[ "$go" = "$(sed -n 's/^ARG GO_VERSION=//p' "$dockerfile")" ] || wrong "go.mod and $dockerfile have different versions of Go"
fi
[ "$(df -Pk . | awk 'NR == 2 { print $4 }')" -gt $((space * 1000000)) ] || wrong "less than $space GB free"
[[ $via$PWD$branch =~ ^[A-Za-z0-9._/@+-]+$ ]] || wrong "RELEASE_VIA, the folder and the branch may have only letters, digits and ._/@+-"
(set -- private; . "$here/private.sh") || wrong "something private would get out"
echo "checking ..."
run check
[ $failed = 0 ] || wrong "the checks of release.conf failed"
docker build -q -t release.sh-repo -f "$here/repo.Dockerfile" "$here" >/dev/null
repo() {
	docker run --rm --network none --cap-drop ALL --user "$(id -u):$(id -g)" -e HOME=/tmp -e NAME="$name" -e SUITE="$suite" \
		-v "$PWD/dist:/dist" -v "$PWD/$key:/key.asc:ro" release.sh-repo "$@"
}
mkdir -p dist
if fpr=$(repo key 2>/dev/null); then
	for f in "${fingerprint[@]}"; do tr -d ' ' <"$f" | grep -q "$fpr" || wrong "$f does not name the key $fpr"; done
else
	wrong "$key is no public key"
fi

echo
echo "release $tag"
echo "  commit  $(git log -1 --format='%h %s')"
echo "  key     ${fpr:-none}"
if [ ${#problems[@]} -gt 0 ]; then
	printf 'error: %s\n' "${problems[@]}" >&2
	exit 1
fi
if [ -z "$yes" ]; then
	[ -t 0 ] || die "no terminal to ask: --yes"
	read -rp 'go on? [y/N] ' a
	[ "$a" = y ] || exit 1
fi

# --- commit and tag, only here ---
if [ "$here_tag" != "$version" ]; then
	printf -v h "$heading" "$version" "$(date +%F)"
	sed -i "0,/^## Unreleased$/s//## Unreleased\n\n## $h/" "${changelogs[@]}"
	git commit -qm "Release $version" "${changelogs[@]}"
	git tag -a "$tag" -m "$title $version"
	echo "tagged $tag, only here. Take it back: git tag -d $tag; git reset --keep HEAD^"
fi

# --- build; what a run before this one built of this commit is taken ---
if [ "$(cat "$work/built" 2>/dev/null)" != "$(git rev-parse HEAD)" ]; then
	rm -rf "$work"
	mkdir -p "$work"
	make "$work/files"
	git rev-parse HEAD >"$work/built"
fi
rm -rf "$out" "$work/old"
cp -r "$work/files" "$out"
mkdir "$work/old"
packages=$(cd "$out" && ls | grep -E '\.(deb|rpm)$')
for v in $({ tags; echo "$version"; } | sorted | uniq | sed "/^$version$/,\$d" | tail -n $((keep - 1))); do
	old=$work/old/v$v
	mkdir "$old"
	for f in SHA256SUMS.asc SHA256SUMS ${packages//$version/$v}; do
		cp "dist/v$v/$f" "$old/" 2>/dev/null || fetch "v$v" "$f" "$old/$f" || {
			[ $f = SHA256SUMS.asc ] || die "no $f in v$v"
			echo "v$v is not signed by this key: not in the repositories"
			rm -r "$old"
			break
		}
	done
done

# --- signatures: two rounds, as the lists have the checksums of the signed rpms ---
repo headers "/$out" "/$work"
headers=$(cd "$work/1" && ls) round2='SHA256SUMS.asc InRelease'
[ -z "$headers" ] || round2+=' repomd.xml.asc'
[ -z "$minisign" ] || round2+=' SHA256SUMS.minisig2'
from() { for f; do printf " '%s'" "$via:$PWD/$work/$f"; done; }
{
	cat <<-END
		( set -e
		  export GNUPGHOME="\$HOME/$gnupg"
		  d=\$(mktemp -d); trap 'rm -rf "\$d"' EXIT; cd "\$d"
		  sign() { gpg --local-user $fpr --digest-algo SHA512 "\$@"; }
	END
	[ -z "$headers" ] || cat <<-END
		  scp -q$(from $(sed 's|^|1/|' <<<"$headers")) .
		  for f in $(echo $headers); do sign --output "\$f.sig" --detach-sign "\$f"; done
		  scp -q $(printf '%s.sig ' $headers)$(from 1/)
	END
	cat <<-END
		  echo 'waiting for the lists ...'
		  n=0; until scp -q$(from 2/SHA256SUMS 2/Release ${headers:+2/repomd.xml}) . 2>/dev/null; do n=\$((n + 1)); [ \$n -lt 60 ]; sleep 2; done
		  sign --armor --output SHA256SUMS.asc --detach-sign SHA256SUMS
		  sign --clearsign --output InRelease Release
	END
	[ -z "$headers" ] || echo "  sign --armor --output repomd.xml.asc --detach-sign repomd.xml"
	[ -z "$minisign" ] || echo "  minisign -S -s \"\$HOME/$minisign\" -m SHA256SUMS -t '$name $version'"
	echo "  scp -q $round2$(from 3/)"
	echo ")"
} >"$work/sign.tmp"
mv "$work/sign.tmp" "$work/sign.sh" # a rehearsal waits for it
echo
echo "1. Sign. Paste this on the machine with the key, gpg asks for its password:"
echo
cat "$work/sign.sh"
echo
echo "waiting for the signatures (Ctrl+C stops, run it again later) ..."
await() { # DIR FILE...: until all are there and have not grown for a second
	local size='' was=''
	cd "$work/$1"
	shift
	until size=$(cat "$@" 2>/dev/null | wc -c) && ls "$@" >/dev/null 2>&1 && [ "$size" = "$was" ]; do was=$size; sleep 1; done
	cd "$OLDPWD"
}
[ -z "$headers" ] || await 1 $(printf '%s.sig ' $headers)
repo lists "/$out" "/$work"
await 3 $round2
repo finish "/$out" "/$work"
[ -z "$minisign" ] || cp "$work/3/SHA256SUMS.minisig2" "$out/"
run verify "$out"
[ $failed = 0 ] || die "a signature is wrong"

# --- what GitHub will do with it, before anything is out ---
mv "$work/old" "$work/public"
cp -r "$out" "$work/public/$tag"
docker run --rm --network none --cap-drop ALL --user "$(id -u):$(id -g)" -e HOME=/tmp -e RELEASES="file://$PWD/$work/public" \
	-v "$here:$here:ro" -v "$PWD:$PWD" -w "$PWD" --entrypoint bash release.sh-repo \
	"$here/release.sh" publish site "$tag" "$PWD/$work/checked" >"$log" 2>&1 || { cat "$log" >&2; die "GitHub would refuse this release"; }
rm -rf "$work"

section "$version" "${changelogs[-1]}" >"dist/notes-$tag.md"
[ ${#changelogs[@]} = 1 ] || printf '\n---\n\nAll changes: [CHANGELOG.md](%s/blob/%s/CHANGELOG.md)\n' "$url" "$tag" >>"dist/notes-$tag.md"

cat >"dist/publish-$tag.sh" <<END
( set -e
  d=\$(mktemp -d); trap 'rm -rf "\$d"' EXIT
  scp -qr '$via:$PWD/$out' '$via:$PWD/dist/notes-$tag.md' "\$d/"
  gh release create $tag --repo $repo --verify-tag --title '$title $version' --notes-file "\$d/notes-$tag.md" "\$d/$tag"/*
  echo 'GitHub makes the repositories now, some minutes. Waiting until people get $version ...'
  n=0; until curl -fsS $pages/deb/Packages | grep -qF '_${version}_'; do n=\$((n + 1)); [ \$n -lt 90 ] || { echo 'ERROR: the public repositories still have the old version: $url/actions' >&2; exit 1; }; sleep 10; done
  echo 'the public repositories have $version'
)
END
echo "all signed by $fpr"
echo
ls -lh "$out" | awk 'NR > 1 { print "  " $5 "\t" $9 }'
echo
echo "2. Publish. Push here, then paste the rest on the machine with your GitHub login:"
echo
echo "  git push origin $branch $tag"
echo
cat "dist/publish-$tag.sh"

if [ "$aur" ]; then
	# pacman: 0.1.0beta.1 is older than 0.1.0. "@sha256 FILE@" becomes the checksum of a file of the release.
	to=dist/aur-$tag
	rm -rf "$to"
	mkdir "$to"
	for f in $(ls -A "$aur"); do
		sed "s/@VERSION@/$version/g; s/@PKGVER@/${version/-/}/g" "$aur/$f" | awk '
			NR == FNR { sum[$2] = $1; next }
			{
				while (match($0, /@sha256 [^@]*@/)) {
					f = substr($0, RSTART + 8, RLENGTH - 9)
					if (!(f in sum)) { print "no " f >"/dev/stderr"; exit 1 }
					$0 = substr($0, 1, RSTART - 1) sum[f] substr($0, RSTART + RLENGTH)
				}
				print
			}' "$out/SHA256SUMS" - >"$to/$f"
	done
	package=$(sed -n 's/^pkgname=//p' "$aur/PKGBUILD")
	cat <<-END

		3. The AUR, after 2, on the machine with your AUR key:

		( set -e
		  d=\$(mktemp -d); trap 'rm -rf "\$d"' EXIT
		  git clone -q ssh://aur@aur.archlinux.org/$package.git "\$d"
		  scp -q$(for f in $(ls -A "$to"); do printf " '%s'" "$via:$PWD/$to/$f"; done) "\$d/"
		  cd "\$d"; git add -A; git commit -qm '$title $version'; git push
		)
	END
fi
echo
echo "At the end: release.sh live installs $version from the public addresses."
