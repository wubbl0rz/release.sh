#!/bin/bash
# The signatures of a release and the lists of its apt and dnf repositories. release.sh runs it in a
# container without network; the secret key is on another machine, which signs in between.
#
#	repo.sh key                  the fingerprint of the release key
#	repo.sh headers REL WORK     WORK/1: what to sign of each rpm in REL
#	repo.sh lists REL WORK       WORK/1/*.sig into the rpms; WORK/2: SHA256SUMS, Release, repomd.xml to sign
#	repo.sh finish REL WORK      WORK/3: their signatures; REL/NAME-repo.tar.gz: the repositories without packages
#
# WORK/old has the folders of older releases that stay in the repositories.
set -euo pipefail
shopt -s nullglob
export LC_ALL=C

# rpmsign calls this script in the place of gpg: "headers" keeps what gpg would sign and fails,
# "lists" gives back the signature made elsewhere.
if [ "${HEADER:-}" ]; then
	while [ $# -gt 0 ]; do
		case $1 in -sbo) to=$2 ;; esac
		shift
	done
	[ -f "$HEADER.sig" ] || { cat >"$HEADER"; exit 1; }
	cmp -s - "$HEADER" && cp "$HEADER.sig" "$to"
	exit
fi

die() { echo "error: $*" >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export GNUPGHOME="$tmp"
fprs=$(gpg --batch --show-keys --with-colons /key.asc 2>/dev/null | awk -F: '$1 == "pub" { p = 1 } $1 == "fpr" && p { print $10; p = 0 }')
[[ $fprs =~ ^[0-9A-F]+$ ]] || die "not one public key"
[ "$1" != key ] || { echo "$fprs"; exit; }
gpg --batch --quiet --dearmor </key.asc >"$tmp/key.gpg"

signed() { # [--output TEXT] SIGNATURE [FILE]
	gpgv --keyring "$tmp/key.gpg" --status-fd 1 "$@" 2>/dev/null >"$tmp/status" && grep -q "^\[GNUPG:\] VALIDSIG $fprs " "$tmp/status" ||
		die "not signed by the release key: $*"
}
rpmsig() { # RPM
	HEADER=$work/1/$(basename "$1").hdr rpmsign --define "_dbpath $tmp/db" --define "__gpg /repo.sh" --define "_gpg_name $fprs" \
		--define "_gpg_digest_algo sha512" --addsign "$1" >"$tmp/log" 2>&1
}

rel=$2 work=$3
rpms=("$rel"/*.rpm)
case $1 in
headers)
	rm -rf "$work"/{1,2,3,site}
	mkdir -p "$work"/{1,3,site/deb}
	for f in "${rpms[@]}"; do
		[[ $(basename "$f") =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] || die "odd name: $f"
		! rpmsig "$f" || die "$f is signed already"
		[ -s "$work/1/$(basename "$f").hdr" ] || die "rpmsign: $(cat "$tmp/log")"
	done
	;;
lists)
	for f in "${rpms[@]}"; do
		h=$work/1/$(basename "$f").hdr
		signed "$h.sig" "$h"
		rpmsig "$f" || die "rpmsign: $(cat "$tmp/log")"
	done
	(cd "$rel" && sha256sum -- * >"$tmp/sums" && mv "$tmp/sums" SHA256SUMS)
	for d in "$work"/old/*/; do
		signed "$d/SHA256SUMS.asc" "$d/SHA256SUMS"
		(cd "$d" && sha256sum -c --quiet --ignore-missing SHA256SUMS) || die "$d: wrong checksum"
	done
	ln "$work"/old/*/*.deb "$rel"/*.deb "$work/site/deb/"
	mkdir "$work/2.tmp"
	if [ ${#rpms[@]} -gt 0 ]; then
		mkdir "$work/site/rpm"
		ln "$work"/old/*/*.rpm "${rpms[@]}" "$work/site/rpm/"
		rpmkeys --define "_dbpath $tmp/db" --import /key.asc
		for f in "$work"/site/rpm/*.rpm; do
			rpmkeys --define "_dbpath $tmp/db" --checksig "$f" | grep -q 'digests signatures OK$' || die "$f: wrong signature"
		done
		createrepo_c --quiet --no-database --general-compress-type=gz "$work/site/rpm"
		cp "$work/site/rpm/repodata/repomd.xml" "$work/2.tmp/"
	fi
	cd "$work/site/deb"
	dpkg-scanpackages --multiversion . 2>/dev/null >Packages
	gzip -9nk Packages
	{
		# apt stops when one of the first four changes
		printf 'Origin: %s\nLabel: %s\n' "$NAME" "$NAME"
		[ -z "$SUITE" ] || printf 'Suite: %s\nCodename: %s\n' "$SUITE" "$SUITE"
		echo "Architectures: $(sed -n 's/^Architecture: //p' Packages | sort -u | paste -sd ' ')"
		echo "Date: $(date -uR)"
		echo SHA256:
		for f in Packages Packages.gz; do echo " $(sha256sum <$f | cut -d' ' -f1) $(wc -c <$f) $f"; done
	} >"$work/2.tmp/Release"
	cp "$rel/SHA256SUMS" "$work/2.tmp/"
	mv "$work/2.tmp" "$work/2" # all at once: the other machine waits for it
	;;
finish)
	signed "$work/3/SHA256SUMS.asc" "$rel/SHA256SUMS"
	signed --output "$tmp/Release" "$work/3/InRelease"
	# GnuPG 2.4.9 puts one more empty line at the end
	cmp -s "$tmp/Release" "$work/2/Release" || { cat "$work/2/Release"; echo; } | cmp -s "$tmp/Release" - || die "InRelease is not of this release"
	cp "$work/3/SHA256SUMS.asc" "$rel/"
	cp "$work/3/InRelease" "$work/site/deb/"
	if [ -d "$work/site/rpm" ]; then
		signed "$work/3/repomd.xml.asc" "$work/site/rpm/repodata/repomd.xml"
		cp "$work/3/repomd.xml.asc" "$work/site/rpm/repodata/"
	fi
	cd "$work/site"
	tar --exclude='*.deb' --exclude='*.rpm' --owner=0 --group=0 --numeric-owner -czf "$rel/$NAME-repo.tar.gz" *
	;;
esac
