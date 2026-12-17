#!/bin/sh
# Publish site/ (the landing page at missionlog.io and the privacy policy) to
# the gh-pages branch. Mission Log itself is an iPad app; the web app is
# retired, and site/sw.js removes it from the iPads that still have it.
set -eu
cd "$(dirname "$0")"

if grep -q 'join/TESTFLIGHT-CODE' site/index.html; then
  echo "site/index.html still has the placeholder TestFlight link. Put the public link from App Store Connect in both places first." >&2
  exit 1
fi

git fetch origin gh-pages
worktree="$(mktemp -d)/efb-gh-pages"
git worktree add --detach "$worktree" origin/gh-pages

# everything but the domain and the Jekyll switch is replaced by site/
find "$worktree" -mindepth 1 -maxdepth 1 ! -name .git ! -name CNAME ! -name .nojekyll -exec rm -rf {} +
cp -R site/. "$worktree"/

cd "$worktree"
git add -A
if git diff --cached --quiet; then
  echo "No site changes to deploy."
else
  git commit -m "Deploy missionlog.io $(date '+%Y-%m-%d %H:%M')"
  git push origin HEAD:gh-pages
fi
cd - >/dev/null
git worktree remove --force "$worktree"
echo "Deployed to https://missionlog.io/"
