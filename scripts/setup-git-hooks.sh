#!/bin/sh
# Turns on the repository's own git hooks (scripts/git-hooks) for this clone. Run once after cloning.
set -e
cd "$(git rev-parse --show-toplevel)"
git config core.hooksPath scripts/git-hooks
echo "Git hooks on: $(git config core.hooksPath)"
