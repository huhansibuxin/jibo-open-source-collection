#!/usr/bin/env bash
# Copy CI output to a dedicated branch in this SAME PRIVATE repository only.
# The checkout token stays in git's transient config and is never committed/printed.
set -euo pipefail
umask 022
: "${GITHUB_WORKSPACE:?}"
: "${GITHUB_REPOSITORY:?}"
: "${GITHUB_RUN_ID:?}"
: "${GITHUB_RUN_ATTEMPT:?}"
BRANCH="artifacts/beta2-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}"
WORK=$(mktemp -d)
mkdir -p "$WORK/dist"
if [ -d "$GITHUB_WORKSPACE/dist" ]; then
  cp -R "$GITHUB_WORKSPACE/dist/." "$WORK/dist/"
fi
printf '%s\n' "$GITHUB_SHA" > "$WORK/SOURCE_COMMIT"
printf '%s\n' "https://github.com/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID" > "$WORK/BUILD_URL"
git -C "$WORK" init -q
git -C "$WORK" switch --orphan "$BRANCH"
git -C "$WORK" config user.name github-actions
# Machine account address, no personal credentials are used.
git -C "$WORK" config user.email '41898282+github-actions[bot]@users.noreply.github.com'
git -C "$WORK" remote add origin "https://github.com/$GITHUB_REPOSITORY.git"
HEADER=$(git -C "$GITHUB_WORKSPACE" config --local --get http.https://github.com/.extraheader)
test -n "$HEADER"
git -C "$WORK" add --all
git -C "$WORK" commit -q -m "Private beta2 build artifacts $GITHUB_RUN_ID attempt $GITHUB_RUN_ATTEMPT"
GIT_CONFIG_COUNT=1 \
GIT_CONFIG_KEY_0=http.https://github.com/.extraheader \
GIT_CONFIG_VALUE_0="$HEADER" \
git -C "$WORK" push origin "HEAD:refs/heads/$BRANCH"
printf 'Private artifact branch: %s\n' "$BRANCH"
rm -rf "$WORK"
