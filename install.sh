# Installing packages in containers as a guide says it. live.sh and rehearse.sh use it.

# before the steps, as root in a new container: what a real machine has
basics='
if command -v apt-get >/dev/null; then
	export DEBIAN_FRONTEND=noninteractive
	echo "APT::Get::Assume-Yes \"true\";" >/etc/apt/apt.conf.d/yes
	rm -f /etc/dpkg/dpkg.cfg.d/excludes
	apt-get update && apt-get install curl ca-certificates man-db
elif command -v dnf >/dev/null; then
	echo assumeyes=1 >>/etc/dnf/dnf.conf
	sed -i /tsflags=nodocs/d /etc/dnf/dnf.conf
	dnf install man-db
else
	sed -i /^NoExtract/d /etc/pacman.conf
	pacman -Syu --noconfirm --needed base-devel git man-db iproute2
	useradd -m u
fi
printf "#!/bin/sh\nexec \"\$@\"\n" >/usr/local/bin/sudo
chmod +x /usr/local/bin/sudo
'
steps() { # IMAGE: the first block of commands below the heading, FILE:HEADING
	local from=$steps_dnf
	case $1 in debian* | ubuntu*) from=$steps_apt ;; esac
	awk -v h="${from#*:}" '$0 == h { on = 1; next } on && code && /^```/ { exit } on && code { print } on && /^```/ { code = 1 }' "${from%%:*}" | grep . ||
		die "no commands in $from"
}
is_version() { # TEXT VERSION: a package says 1.0.0~beta.1 or 1.0.0beta.1
	local text=" ${1//$'\n'/ } "
	[[ $text == *" $2 "* || $text == *" ${2/-/\~} "* || $text == *" ${2/-/} "* ]]
}
