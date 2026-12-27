# release.sh private: stops when a push would make something private public. A release runs it, and the
# hook pre-push should. What is on a remote already is not looked at again.
#
# docs/public.conf, which is private itself, has the first commit of the public history in its first
# line, then words that must not get out.
rev=${2:-HEAD} conf=docs/public.conf bad=''
no() { echo "error: $*" >&2; bad=1; }
[ -s "$conf" ] || die "$conf is missing: the first commit, then the private words"
[ "$(git rev-list --max-parents=0 "$rev" | sort)" = "$(head -n 1 "$conf")" ] || no "the history does not start with the one public commit"
new=("$rev" --not --remotes)
found=$(git log --format= --name-only "${new[@]}" -- docs CLAUDE.md .claude .env mise.toml | sort -u)
[ -z "$found" ] || no "private files: $found"
me=${mail#*+}
found=$(git log --format='%h %an %ae%n%h %cn %ce' "${new[@]}" | grep "^[^ ]* ${me%%@*} " | grep -vF " $mail" | cut -d' ' -f1 | sort -u | head -n 5 | paste -sd ' ') || :
[ -z "$found" ] || no "another mail address than $mail in $found"
words=$(sed '1d; /^$/d' "$conf")
[ "$words" ] || no "$conf has no words"
found=$(git log -p --format='commit %h%n%an %ae %cn %ce%n%B' "${new[@]}" | grep -aiF -e "$words" | cut -c 1-160 | sort -u | head -n 10) || :
[ -z "$found" ] || no "private words:
$found"
[ -z "$bad" ]
