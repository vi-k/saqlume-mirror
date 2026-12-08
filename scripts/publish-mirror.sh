#!/bin/bash
# Publishes a snapshot of a commit of this repository to its public mirror,
# where CI runs: Actions minutes are free on a public repository, and on this
# private one the monthly allowance ran out on 2026-12-08, the macOS job eating
# ten Linux minutes for every one of its own.
#
# The mirror holds code, not history: each publication is one commit on the
# mirror's main whose tree is the commit's tree less the paths below, and whose
# message names the commit it was taken from. The work's records stay here.
#
# Usage: scripts/publish-mirror.sh [commit]     (default: main)
#
# Exit codes:
#   0  published, or the mirror already holds this tree
#   1  failed: nothing was published
#   2  refused: the tree to publish holds a private path or something that
#      looks like a secret; nothing was published
#
# Run by scripts/git-hooks/pre-push whenever main goes to origin.
set -euo pipefail

mirror_url="${SAQLUME_MIRROR_URL:-https://github.com/vi-k/saqlume-mirror.git}"

# What stays private: the agents' instructions and skills, the work's records,
# state and backlog. Everything else in the tree is published.
private=(
  AGENTS.md
  .claude
  docs/records
  docs/handoff
  docs/handoff.md
  docs/backlog.md
)

# A last look before anything leaves the machine: tokens of the kinds this
# project has ever touched, and private keys.
secret='(gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{40,}|(^|[^A-Za-z0-9_-])sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|[0-9]{8,10}:AA[A-Za-z0-9_-]{30,}|-----BEGIN [A-Z ]*PRIVATE KEY-----)'

commit=$(git rev-parse --verify --quiet "${1:-main}^{commit}") || {
  echo "publish-mirror: no such commit: ${1:-main}" >&2
  exit 1
}

work=$(mktemp -d "${TMPDIR:-/tmp}/publish-mirror.XXXXXX")
trap 'rm -rf "${work}"' EXIT
export GIT_INDEX_FILE="${work}/index"
git read-tree "${commit}"
# -f: the index is a scratch one, and the files of the checkout this runs in
# are not what it compares; without it, a path the checkout has changed is
# refused as "staged content different from both the file and the HEAD".
git rm --cached -r -q -f --ignore-unmatch -- "${private[@]}"
tree=$(git write-tree)
unset GIT_INDEX_FILE

for path in "${private[@]}"; do
  if [ -n "$(git ls-tree --name-only "${tree}" -- "${path}")" ]; then
    echo "publish-mirror: ${path} is still in the tree; nothing published" >&2
    exit 2
  fi
done
status=0
found=$(git grep -I -l -E "${secret}" "${tree}") || status=$?
if [ "${status}" -eq 0 ]; then
  echo "publish-mirror: something like a secret in:" >&2
  echo "${found//${tree}:/}" >&2
  echo "publish-mirror: nothing published" >&2
  exit 2
elif [ "${status}" -ne 1 ]; then
  echo "publish-mirror: the search for secrets failed; nothing published" >&2
  exit 1
fi

# The mirror's last snapshot, the parent of the next. An empty mirror has
# none; a mirror that cannot be reached is a failure, not an empty one.
heads=$(git ls-remote "${mirror_url}" refs/heads/main) || {
  echo "publish-mirror: cannot reach ${mirror_url}" >&2
  exit 1
}
parent=()
if [ -n "${heads}" ]; then
  git fetch --quiet --no-tags "${mirror_url}" "+refs/heads/main:refs/mirror/main"
  last=$(git rev-parse refs/mirror/main)
  if [ "$(git rev-parse "${last}^{tree}")" = "${tree}" ]; then
    echo "publish-mirror: the mirror already holds ${commit}'s code"
    exit 0
  fi
  parent=(-p "${last}")
fi

# Not the author of the commit: the mirror shows no one's address.
export GIT_AUTHOR_NAME="Saqlume mirror"
export GIT_AUTHOR_EMAIL="15190393+vi-k@users.noreply.github.com"
export GIT_COMMITTER_NAME="${GIT_AUTHOR_NAME}"
export GIT_COMMITTER_EMAIL="${GIT_AUTHOR_EMAIL}"
# macOS's bash 3.2 calls an empty array unbound under set -u.
snapshot=$(git commit-tree "${tree}" ${parent[@]+"${parent[@]}"} -m "Snapshot of ${commit}")
git push --quiet "${mirror_url}" "${snapshot}:refs/heads/main"
git update-ref refs/mirror/main "${snapshot}"
echo "publish-mirror: ${commit} published as ${snapshot}"
