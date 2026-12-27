# release.sh update: the project makes its releases with the newest release.sh of GitHub from now on. Writes
# its release.sh and .github/workflows/release.yml anew, of example/.
#
#	release.sh update
#	release.sh update COMMIT     only writes them: this release.sh is COMMIT
#	release.sh update --check    are both as this release.sh has them? Every release looks
script=$(git grep -lE '^commit=[0-9a-f]{40} # release\.sh$' -- '*.sh') || die "no copy of example/release.sh in git"
yml=.github/workflows/release.yml
old=$(sed -nE 's/^commit=([0-9a-f]{40}) .*/\1/p' "$script")
project() { # COMMIT FILE of example/, for this project
	sed "s/0\{40\} # release\.sh$/$1 # release.sh/; s|scripts/release\.sh|$script|" "$here/example/$2" |
		if [ "$program" ]; then cat; else sed '/^  container:/,$d'; fi
}
case ${2:-} in
--check) project "$old" release.sh | cmp -s - "$script" && project "$old" release.yml | cmp -s - "$yml" ;;
'')
	new=$(git ls-remote "$tool" master | cut -f1)
	[ "$new" ] || die "$tool has no branch master"
	[ "$new" != "$old" ] || echo "this is the newest release.sh already"
	# the new one knows best what to write
	sed -i "s/^commit=$old /commit=$new /" "$script"
	RELEASE_SH='' "$script" update "$new"
	[[ $old =~ ^0+$ || $new = "$old" ]] || echo "What is new: $tool/compare/$old...$new"
	;;
*)
	mkdir -p "${yml%/*}"
	project "$2" release.sh >"$script"
	project "$2" release.yml >"$yml"
	git diff --stat -- "$script" "$yml"
	echo "Commit it, then try it: $script rehearse"
	;;
esac
