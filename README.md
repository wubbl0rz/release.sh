# release.sh

For internal use: it makes the releases of my own projects. It is public only because their GitHub Actions fetch it from here. No support, and it can change at any time.

A new project, in its folder:

```bash
curl -fsSL --create-dirs -o scripts/release.sh https://raw.githubusercontent.com/wubbl0rz/release.sh/master/example/release.sh
chmod +x scripts/release.sh && git add scripts/release.sh
# write release.conf, then:
scripts/release.sh update
```

`scripts/release.sh update` also takes a newer release.sh later.

GPL-3.0-only, see [LICENSE](LICENSE).
