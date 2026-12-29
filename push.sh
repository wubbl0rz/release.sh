# The last steps of a release that is signed: the push, the block to publish, the AUR. release.sh runs it,
# and again when it was stopped here.
section "$version" "${changelogs[-1]}" >"dist/notes-$tag.md"
[ ${#changelogs[@]} = 1 ] || printf '\n---\n\nAll changes: [CHANGELOG.md](%s/blob/%s/CHANGELOG.md)\n' "$url" "$tag" >>"dist/notes-$tag.md"

cat >"dist/publish-$tag.sh" <<END
( set -e
  git ls-remote --exit-code $url refs/tags/$tag >/dev/null || { echo 'ERROR: $tag is not on GitHub. First the push, step 2.' >&2; exit 1; }
  d=\$(mktemp -d); trap 'rm -rf "\$d"' EXIT
  scp -qr '$via:$PWD/$out' '$via:$PWD/dist/notes-$tag.md' "\$d/"
  gh release create $tag --repo $repo --verify-tag --title '$title $version' --notes-file "\$d/notes-$tag.md" "\$d/$tag"/*
  echo 'GitHub makes the repositories now, some minutes. Waiting until people get $version ...'
  n=0; until curl -fsS $pages/deb/Packages | grep -qF '_${version}_'; do n=\$((n + 1)); [ \$n -lt 90 ] || { echo 'ERROR: the public repositories still have the old version: $url/actions' >&2; exit 1; }; sleep 10; done
  echo 'the public repositories have $version'
)
END

echo
ls -lh "$out" | awk 'NR > 1 { print "  " $5 "\t" $9 }'
cat <<END

2. Push, here:

  git push origin $branch $tag

or, when this machine cannot push, on one that can:

  ( set -e; d=\$(mktemp -d); trap 'rm -rf "\$d"' EXIT; git clone -qn '$via:$PWD' "\$d"; git -C "\$d" push git@github.com:$repo.git $branch $tag )

waiting until $tag is on GitHub (Ctrl+C stops, run it again later and it goes on here) ...
END
said=''
while :; do
	if there=$(GIT_TERMINAL_PROMPT=0 git ls-remote "$url" "refs/tags/$tag" 2>/dev/null); then
		[ -z "$there" ] || break
	elif [ -z "$said" ]; then
		said=1
		echo "cannot read $url, trying again ..."
	fi
	sleep 3
done
[ "${there%%[!0-9a-f]*}" = "$(git rev-parse "$tag")" ] || die "GitHub has another $tag than this one"
echo "$tag is on GitHub"
echo
echo "3. Publish. Paste this on the machine with your GitHub login:"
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

		4. The AUR, after 3, on the machine with your AUR key:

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
