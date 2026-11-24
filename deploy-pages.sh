#!/bin/sh
# Publish site/ (the page at missionlog.io and the privacy policy) to the
# gh-pages branch. Mission Log itself is an iPad app; the web app is retired.
set -eu
cd "$(dirname "$0")"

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
