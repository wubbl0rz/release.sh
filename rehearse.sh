# release.sh rehearse: two whole releases of HEAD with throwaway keys, "published" in a folder and
# installed from there in containers. What release.sh prints runs as printed; only scp, gh and minisign are
# other ones, and git takes a folder for GitHub.
#
#	release.sh rehearse
#	release.sh rehearse again [IMAGE...]    only the installations, of the releases that are there
#
# All in dist/rehearsal. The containers are in a Docker network without a way out.
. "$here/install.sh"
top=$PWD/dist/rehearsal
net=release.sh-$name
clean() {
	docker rm -f $net-site $net-machine
	docker network rm $net
	docker rmi -f $net $net-container
} >/dev/null 2>&1
stop() {
	[ -z "${signer:-}" ] || kill "$signer" 2>/dev/null || :
	clean || :
	GNUPGHOME=$top/home/$gnupg gpgconf --kill all || :
}
trap stop EXIT
clean || :
real=$PWD tree=$top/tree
[ $# -lt 3 ] || images=${*:3}
if [ "${2:-}" != again ]; then
	rm -rf "$top"
	mkdir -p "$top"/{home,bin,public}

	# --- the other machine ---
	export RELEASES=file://$top/public
	mkdir -p -m 700 "$top/home/$gnupg"
	there() { HOME=$top/home GNUPGHOME=$top/home/$gnupg PATH=$top/bin:$PATH "$@"; }
	there gpg --batch --quiet --passphrase '' --quick-gen-key 'throwaway key of a rehearsal' ed25519 sign never 2>/dev/null
	gpg=$(command -v gpg)
	cat >"$top/bin/scp" <<'END'
#!/bin/bash
args=()
for a; do case $a in -*) ;; *) args+=("${a#*:}") ;; esac; done
exec cp -r "${args[@]}"
END
	cat >"$top/bin/gpg" <<END
#!/bin/bash
# signs a text like GnuPG 2.4.9: with one more empty line
if [[ " \$* " == *" --clearsign "* ]]; then echo >>"\${@: -1}"; fi
exec $gpg "\$@"
END
	cat >"$top/bin/gh" <<END
#!/bin/bash
# gh release create TAG ... --notes-file FILE FILE...
to=$top/public/\$3
mkdir "\$to"
while [ "\$1" != --notes-file ]; do shift; done
[ -s "\$2" ]
shift 2
cp "\$@" "\$to/"
# then the workflow runs
docker run --rm --network none --user "$(id -u):$(id -g)" -e HOME=/tmp -e RELEASES -v "$here:$here:ro" -v "$top:$top" -w "$tree" \\
	--entrypoint bash release.sh-repo "$here/release.sh" publish site "\${to##*/}" "$top/site-\${to##*/}"
ln -sfn "site-\${to##*/}" "$top/site"
END
	cat >"$top/bin/curl" <<END
#!/bin/bash
# the public address
url="\${@: -1}"
exec $(command -v curl) -fsS "file://$top/site/\${url#$pages/}"
END
	chmod +x "$top"/bin/*

	# --- a repository of its own, with the throwaway key ---
	mkdir "$tree"
	git archive HEAD | tar -x -C "$tree"
	last=$(tags | tail -n 1)
	cd "$tree"
	there gpg --armor --export >"$key"
	fpr=$(there gpg --list-keys --with-colons | awk -F: '$1 == "fpr" { print $10; exit }')
	for f in "${fingerprint[@]}"; do echo "$fpr" >>"$f"; done
	rehearse
	git init -q
	git config user.name rehearsal
	git config user.email rehearsal@localhost
	git add -Af
	git commit -qm 'A rehearsal'
	mkdir -p docs
	printf '%s\nword-%s-%s\n' "$(git rev-list --max-parents=0 HEAD)" $RANDOM $RANDOM >docs/public.conf
	printf '/docs/public.conf\n/dist/\n' >>.git/info/exclude
	git init -q --bare "$top/github.git"
	git remote add origin "$url"
	git config "url.$top/github.git.insteadOf" "$url"
	there git config --global "url.$top/github.git.insteadOf" "git@github.com:$repo.git"
	there git config --global "url./.insteadOf" "$via:/"

	for i in 1 2; do
		read -r version _ <<<"$(next "$last")"
		last=$version
		echo "--- $version"
		sed -i "0,/^## Unreleased$/s//## Unreleased\n\n- Rehearsal $i./" "${changelogs[@]}"
		git commit -qam "Change $i"
		(
			until [ -f "dist/.work-v$version/sign.sh" ]; do sleep 1; done
			there bash "dist/.work-v$version/sign.sh"
			# the first release gets pushed from here, the second one from the other machine
			until push=$(grep -E '^  (git push|\( set -e;.* push) ' "$top/release-$version.log" | sed -n "${i}p" | grep .); do sleep 1; done
			! there bash "dist/publish-v$version.sh" || exit 1 # not before the push
			there bash -c "$push"
		) >"$top/sign-$version.log" 2>&1 &
		signer=$!
		bash "$here/release.sh" --yes "$version" >"$top/release-$version.log" 2>&1 || { tail -n 40 "$top/release-$version.log" "$top/sign-$version.log"; die "the release failed"; }
		wait $signer
		signer=''
		there bash "dist/publish-v$version.sh"
	done
	if [ "$program" ]; then
		docker run --rm --network none --user "$(id -u):$(id -g)" -e HOME=/tmp -e RELEASES -v "$here:$here:ro" -v "$top:$top" -w "$tree" \
			--entrypoint bash release.sh-repo "$here/release.sh" publish programs "v$version" "$top/programs"
		docker buildx build -q --load -f "$container" -t $net-container "$top/programs" >/dev/null
		is_version "$(docker run --rm --network none $net-container version)" "$version" || die "the container does not say $version"
		echo "ok    container"
	fi
fi

# --- installed, upgraded, removed ---
cd "$tree"
read -r a b <<<"$(tags | paste -sd ' ')"
docker network create --internal $net >/dev/null
serve() { # VERSION
	docker rm -f $net-site >/dev/null 2>&1 || :
	docker run -d --name $net-site --network $net --network-alias pages.example.org -v "$top/site-v$1:/www:ro" busybox httpd -f -p 80 -h /www >/dev/null
}
inside() { docker exec -i $net-machine bash -e >"$top/machine.log" 2>&1 || { tail -n 30 "$top/machine.log"; die "$image: $*"; }; }
state() { # before | installed | upgraded | removed | again | purged: the project looks, too
	[ -z "$installed" ] || inside "$1" <<<"set -- $1
$(cat "$real/$installed")"
}
for image in $images; do
	docker build -q -t $net - >/dev/null <<-END
		FROM $image
		RUN ["bash", "-ec", $(jq -Rs . <<<"$basics $setup
		if command -v apt-get; then apt-get install systemd-sysv iproute2; rm -rf /etc/apt/sources.list /etc/apt/sources.list.d/* /usr/sbin/policy-rc.d
		elif command -v dnf; then dnf install systemd iproute; rm -f /etc/yum.repos.d/* /usr/share/dnf5/repos.d/*; fi")]
	END
	docker run -d --name $net-machine --network $net --privileged --cgroupns=private --tmpfs /run --tmpfs /tmp -v "$tree/dist:/dist:ro" $net /sbin/init >/dev/null
	[ "$(docker network inspect -f '{{.Internal}}' $net)" = true ]
	inside start <<<'for i in {1..60}; do case $(systemctl is-system-running) in running | degraded) exit 0 ;; esac; sleep 0.5; done'
	state before
	says() { is_version "$(docker exec $net-machine $says 2>&1)" "$1" || die "$image has not $1"; }
	case $image in
	archlinux*)
		package=$(sed -n 's/^pkgname=//p' "$aur/PKGBUILD")
		get() { # VERSION: makepkg takes the files that lie beside the PKGBUILD
			inside "makepkg $1" <<<"rm -rf /home/u/p; cp -r /dist/aur-v$1 /home/u/p; cp /dist/v$1/* /home/u/p/; chown -R u /home/u/p; cd /home/u/p
				su u -c 'makepkg --printsrcinfo' | diff - .SRCINFO; su u -c makepkg; pacman -U --noconfirm $package-*.pkg.tar.zst"
		}
		get "$a"; says "$a"; state installed
		get "$b"; says "$b"; state upgraded
		inside remove <<<"pacman -R --noconfirm $package"
		state removed
		;;
	*)
		serve "$a"
		inside install <<<"$(steps "$image" | sed "s|$pages|http://pages.example.org|g")"
		says "$a"; state installed
		serve "$b"
		inside upgrade <<<"if command -v apt; then apt update; apt upgrade; else dnf upgrade --refresh $name; fi"
		says "$b"; state upgraded
		inside remove <<<"if command -v apt; then apt remove $name; else dnf remove $name; fi; ! command -v $name"
		state removed
		inside again <<<"if command -v apt; then apt install $name; else dnf install $name; fi"
		says "$b"; state again
		case $image in debian* | ubuntu*) inside purge <<<"apt purge $name"; state purged ;; esac
		;;
	esac
	docker rm -f $net-machine >/dev/null
	docker rmi -f $net >/dev/null
	echo "ok    $image"
done
echo "all of it is in $top"
