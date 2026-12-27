# release.sh publish: what GitHub does with a release that is out (.github/workflows). Everything it
# takes is checked with the release key, it builds nothing itself.
#
#	release.sh publish site TAG DIR        the site of GitHub Pages: apt and dnf repository, the project's page
#	release.sh publish programs TAG DIR    NAME-linux-ARCH, for the container
what=$2 tag=$3 dir=$4
[[ $tag =~ ^v$pattern$ ]] || die "no release: $tag"
key=$(realpath "$key")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$dir"
cd "$dir"

gpg --homedir "$tmp" --batch --quiet --dearmor <"$key" >"$tmp/key.gpg"
signed() { gpgv --quiet --keyring "$tmp/key.gpg" "$@" 2>"$tmp/log" || die "wrong signature: $* $(cat "$tmp/log")"; }
get() { fetch "$1" "$2" "$3" || die "no $2 in $1"; }
release() { # FILE: from this release, checked
	get "$tag" "$1" "$tmp/$1"
	(cd "$tmp" && awk -v f="$1" '$2 == f' SHA256SUMS | sha256sum -c --quiet) || die "wrong checksum: $1"
}
get "$tag" SHA256SUMS "$tmp/SHA256SUMS"
get "$tag" SHA256SUMS.asc "$tmp/SHA256SUMS.asc"
signed "$tmp/SHA256SUMS.asc" "$tmp/SHA256SUMS"

if [ "$what" = programs ]; then
	for arch in amd64 arm64; do
		f=${program/VERSION/${tag#v}}
		f=${f/ARCH/$arch}
		release "$f"
		install -m 755 "$tmp/$f" "$name-linux-$arch"
	done
	exit
fi

if [ "$site" ]; then
	release "$site"
	tar -xzf "$tmp/$site" --no-same-owner
fi

# the lists have signatures of their own, and the checksums of all packages
get "$tag" "$name-repo.tar.gz" "$tmp/repo.tar.gz"
mkdir "$tmp/repo"
tar -xzf "$tmp/repo.tar.gz" -C "$tmp/repo" --no-same-owner
[ -z "$(find "$tmp/repo" ! -type d ! -type f)" ] || die "links in the lists"
packages() { # LIST PATTERN: from their releases, into this folder
	grep -qE "[_-]${tag#v}[_-]" "$1" || die "the lists do not have $tag"
	while read -r _ f; do
		[[ ${f#./} =~ $2 ]] || die "odd name: $f"
		get "v${BASH_REMATCH[1]}" "${f#./}" "${f#./}"
	done <"$1"
	sha256sum -c --quiet "$1"
}
mkdir deb
cd deb
cp "$tmp"/repo/deb/{InRelease,Packages,Packages.gz} .
signed --output "$tmp/Release" InRelease
awk '/^ [0-9a-f]+ [0-9]+ Packages(.gz)?$/ { print $1 "  " $3 }' "$tmp/Release" >"$tmp/lists"
[ "$(wc -l <"$tmp/lists")" = 2 ]
sha256sum -c --quiet "$tmp/lists"
awk '/^Filename: / { f = $2 } /^SHA256: / { s = $2 } /^$/ { print s "  " f }' Packages >"$tmp/debs"
packages "$tmp/debs" "^${name}_([0-9A-Za-z.-]+)_(amd64|arm64)\\.deb$"
cd ..
if [ -d "$tmp/repo/rpm" ]; then
	mkdir -p rpm/repodata
	cd rpm
	cp "$tmp"/repo/rpm/repodata/repomd.xml{,.asc} repodata/
	signed repodata/repomd.xml.asc repodata/repomd.xml
	sums() { # FILE.xml: checksum and place of each file
		grep -oE '<checksum type="sha256"[^>]*>[0-9a-f]{64}|<location [^>]*href="[^"]+' "$1" | sed 's/.*[>"]//' | paste -d ' ' - - | sed 's/ /  /'
	}
	sums repodata/repomd.xml >"$tmp/lists"
	while read -r _ f; do
		[[ $f =~ ^repodata/[0-9a-f]+-[a-z]+\.xml\.gz$ ]] || die "odd name: $f"
		cp "$tmp/repo/rpm/$f" repodata/
	done <"$tmp/lists"
	sha256sum -c --quiet "$tmp/lists"
	zcat repodata/*-primary.xml.gz >"$tmp/primary.xml"
	sums "$tmp/primary.xml" >"$tmp/rpms"
	packages "$tmp/rpms" "^$name-([0-9A-Za-z.-]+)-1\\.(x86_64|aarch64)\\.rpm$"
	cd ..
fi
cp "$key" "$name.asc"
cp "$tmp/key.gpg" "$name.gpg"
[ "$(du -sm . | cut -f1)" -lt 1000 ] || die "more than GitHub Pages takes"
du -sh .
