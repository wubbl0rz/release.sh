# release.sh live [VERSION]: installs from the public addresses, in containers, as the guide says: is
# VERSION what people get? No service starts, there is no systemd in these containers.
. "$here/install.sh"
version=${2:-$(curl -fsSo /dev/null -w '%{redirect_url}' "$url/releases/latest" | sed 's|.*/tag/||')}
version=${version#v}
echo "$title $version"
bad=0
try() { # NAME IMAGE COMMANDS
	local got
	got=$(docker run --rm -i "$2" bash -e 2>&1 <<<"exec 3>&1 >/tmp/log 2>&1; trap 'tail -n 15 /tmp/log >&3' ERR; set -E
$3
$says >&3") || :
	if is_version "$got" "$version"; then echo "ok    $1"; else bad=1; echo "FAIL  $1"; echo "$got"; fi
}
for image in $images; do
	case $image in archlinux*) ;; *) try "$image" "$image" "$basics $setup
$(steps "$image")" ;; esac
done
if [ "$aur" ]; then
	package=$(sed -n 's/^pkgname=//p' "$aur/PKGBUILD")
	try "AUR $package" archlinux:latest "$basics
cd /home/u
su u -c 'git clone -q https://aur.archlinux.org/$package.git && cd $package && makepkg'
pacman -U --noconfirm $package/*.pkg.tar.zst"
fi
if [ "$program" ]; then
	image=ghcr.io/$repo:$version
	if is_version "$(docker run --rm --network none "$image" version 2>&1)" "$version" && docker buildx imagetools inspect "$image" | grep -q linux/arm64; then
		echo "ok    container"
	else
		bad=1
		echo "FAIL  container $image"
	fi
fi
exit $bad
