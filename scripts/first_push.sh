#!/bin/bash
# One-time: turn ~/Hintline into a git repository and push it to the private GitHub repository
# mbaryshnikov/hintline. Run from the project folder:  ./scripts/first_push.sh
# Create the empty PRIVATE repository first on https://github.com/new (name: hintline, no README),
# or let the GitHub CLI do it (brew install gh; gh auth login).
set -euo pipefail
cd "$(dirname "$0")/.."
REPO="mbaryshnikov/hintline"

# GitHub workflows live in .github/workflows (Claude could not write that folder on this Mac).
if [ -d github-workflows ]; then
    mkdir -p .github/workflows
    mv github-workflows/*.yml .github/workflows/
    rmdir github-workflows
fi

# Fresh Package.resolved for the Mac app (pins every dependency to the versions you build with).
swift package resolve

# Scripts must stay executable for everyone who clones the repository.
chmod +x build_app.sh scripts/*.sh scripts/*.py Tools/*.sh

[ -d .git ] || git init -b main
git add -A

# Safety net: personal, copyrighted or bulky files must never reach GitHub.
BAD=$(git diff --cached --name-only | grep -E '^(_to_delete/|Tools/ab_text\.txt|Tools/snapshot\.tgz|\.build)|\.app/|\.zip$' || true)
if [ -n "$BAD" ]; then echo "Stop: these files must not be published:"; echo "$BAD"; exit 1; fi
BIG=$(git diff --cached --name-only -z | xargs -0 du -k 2>/dev/null | awk '$1 > 5000 {print $2}')
if [ -n "$BIG" ]; then echo "Stop: files over 5 MB:"; echo "$BIG"; exit 1; fi

git diff --cached --quiet || git commit -m "Hintline 0.1.0: first public version

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MZcRV1tXeAmPcnqGCDgm6n"

if ! git remote get-url origin >/dev/null 2>&1; then
    if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
        gh repo create "$REPO" --private --source . --remote origin \
            --description "Read any PDF book with phrase-by-phrase hints: macOS reader + iPhone flashcards"
    else
        git remote add origin "https://github.com/$REPO.git"
    fi
fi
git push -u origin main
echo "Done: https://github.com/$REPO"
echo "First release:  git tag v0.1.0 && git push origin v0.1.0"
