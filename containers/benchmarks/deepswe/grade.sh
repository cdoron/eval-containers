#!/bin/bash
# DeepSWE v1.1 verifier — reproduce upstream's separate-container verifier
# sequence in-place, then bridge its reward.json to the framework's reward.txt.
#
# Upstream runs the verifier in a pristine container (task.toml
# [verifier].environment_mode = "separate"), collecting the agent's work as
# /logs/artifacts/model.patch via [[verifier.collect]]. This repo grades in-place
# after the agent (rule 12) — the same deviation swe-bench documents. What makes
# it sound: grader.py `prepare` resets exactly the files model.patch touches back
# to base_commit before re-applying it, and then applies the hidden test.patch.
# So the graded tree is base + model.patch + test.patch regardless of whatever
# scratch state the agent left behind.
#
# Reward: grader.py writes /logs/verifier/reward.json with a binary 0/1 `reward`
# (1 iff there are fail-to-pass tests, all pass, and no pass-to-pass regression).
# We copy that to reward.txt (rule 18). -1 is the crash sentinel that upstream's
# own test.sh trap writes when the verifier itself breaks (rule 18 allows -1).
set -uo pipefail

# /logs is agent-writable. Remove any stale or forged verifier artifacts left
# behind before creating the root-owned grader output directories.
rm -rf /logs/verifier /logs/artifacts
mkdir -p /logs/verifier /logs/artifacts

BASE="$(python3 -c 'import json;print(json.load(open("/tests/config.json"))["base_commit"])' 2>/dev/null)"
[ -n "$BASE" ] || { echo -1 > /logs/verifier/reward.txt; exit 5; }

# ── 1. collect (the task.toml [[verifier.collect]] command) ─────────────────
# Diff the agent's work against base_commit. Upstream diffs <base>..HEAD, which
# assumes the agent committed. Agents often edit without committing. A temporary
# index starts at base_commit, `add -A` stages the current work tree, and
# `diff --cached` emits the patch, so uncommitted work still counts without
# running a commit hook in an agent-writable repository.
cd /app || { echo -1 > /logs/verifier/reward.txt; exit 6; }

# The agent owns /app and everything below it. Git config, attributes, hooks and
# fsmonitor can all request external commands, so sanitize the repository before
# invoking git as root. Replace (not edit) local config with the minimal values
# these commands need; disable global/system config; disable hooks, fsmonitor,
# and the pager; strip driver selectors from attributes.
if [[ ! -d .git || -L .git ]]; then
  echo -1 > /logs/verifier/reward.txt
  exit 7
fi
rm -f .git/config
printf '%s\n' \
  '[core]' \
  '  repositoryformatversion = 0' \
  '  filemode = true' \
  '  bare = false' \
  '  logallrefupdates = true' \
  > .git/config
# Root-owned scratch dir, created AFTER the agent has finished. It holds the empty
# git config files and the temporary index below.
#   * NOT /dev/null for GIT_CONFIG_GLOBAL/SYSTEM: the verifier's grader.py runs
#     `git config --global --add safe.directory`, and git writes a config by creating
#     <file>.lock and rename(2)-ing it over <file>. With <file> = /dev/null that
#     replaces the device node with a regular file wherever /dev is a plain tmpfs
#     (CRI-O/OpenShift; Docker bind-mounts /dev/null, so the rename fails harmlessly
#     there), after which every git call dies with "bad config line 1 in file
#     /dev/null" and the task is scored -1.
#   * NOT mktemp's default dir for the index: see the INDEX note below.
GRADE_TMP="$(mktemp -d /var/tmp/grade.XXXXXX 2>/dev/null || mktemp -d)" \
  || { echo -1 > /logs/verifier/reward.txt; exit 8; }
chmod 700 "$GRADE_TMP"
: > "$GRADE_TMP/gitconfig-global"; : > "$GRADE_TMP/gitconfig-system"
export GIT_CONFIG_GLOBAL="$GRADE_TMP/gitconfig-global" GIT_CONFIG_SYSTEM="$GRADE_TMP/gitconfig-system"
trap 'rm -rf "$GRADE_TMP"' EXIT
sanitize_gitattributes() {
  local path="$1" tmp="${1}.eval-safe"
  if [[ -L "$path" ]]; then rm -f "$path"; return; fi
  [[ -f "$path" ]] || return 0
  awk '!/(^|[[:space:]])(filter|diff|merge)=/' "$path" > "$tmp"
  mv "$tmp" "$path"
}
sanitize_gitattributes .gitattributes
if [[ -L .git/info ]]; then rm -f .git/info; mkdir .git/info; fi
sanitize_gitattributes .git/info/attributes
GIT=(git -c safe.directory=/app -c core.hooksPath=/dev/null \
        -c core.fsmonitor=false -c core.pager=cat)
# Drop crash/debug debris before staging. A Go binary dying under QEMU
# (amd64-on-arm64) drops multi-MB `qemu_*.core` files into the CWD; `git add -A`
# would sweep them into "agent work", producing a 32 MB model.patch of core dumps
# (observed). They are not source and never part of a fix.
find . -maxdepth 2 \( -name 'qemu_*.core' -o -name 'core.[0-9]*' \) \
     -type f -delete 2>/dev/null || true

# The temporary index is a not-yet-existing file inside $GRADE_TMP and is populated with
# plain `read-tree` under GIT_INDEX_FILE. Do NOT use `read-tree --index-output=<mktemp>`:
# git writes <file>.lock next to the *original* index (/app/.git) and renames it onto
# <file>, so <file> must be on the same filesystem as /app. Where /tmp is its own volume
# (the chart's `tmpVolume: disk`, i.e. every Kubernetes run) that rename fails with
# "unable to write new index file" and every task is scored -1.
INDEX="$GRADE_TMP/index"
GIT_INDEX_FILE="$INDEX" "${GIT[@]}" read-tree "$BASE" \
  || { echo -1 > /logs/verifier/reward.txt; exit 8; }
GIT_INDEX_FILE="$INDEX" "${GIT[@]}" add -A \
  || { echo -1 > /logs/verifier/reward.txt; exit 8; }
GIT_INDEX_FILE="$INDEX" "${GIT[@]}" diff --binary --cached "$BASE" \
  > /logs/artifacts/model.patch \
  || { echo -1 > /logs/verifier/reward.txt; exit 8; }
# Restore the pristine base tree before grading. Upstream grades in a SEPARATE
# container where the agent's edits never happened, so its `prepare` only needs to
# reset the files model.patch MODIFIES. In-place that is not enough: a patch that
# ADDS a file (here fastapi/middleware/methods.py) fails to re-apply with
# "already exists in working directory", scoring a correct solution 0 with
# apply_failed=1. Resetting the index/worktree to base_commit and clearing
# untracked files
# reproduces the pristine precondition prepare assumes — the patch we just
# collected is the sole record of the agent's work from here on.
# NOTE: `git clean -fd` (NOT -x). Ignored files must survive: the base image
# installs dependencies into the work tree (node_modules for the TS/JS tasks,
# build caches elsewhere) and they are gitignored, so -x would delete the very
# toolchain the suites need and there is no network to reinstall it.
# This must reset the REAL repository (HEAD, index and work tree), not just the temporary
# index: if the agent committed, HEAD still holds its commit, and grader.py's `prepare`
# restores test.patch's files with `git checkout HEAD -- <file>`. A test file the agent
# committed under the same name as a hidden test would then be restored from the agent's
# commit and test.patch would die with "already exists in working directory" (-1).
# Sanitized config/attributes above make this safe to run as root; the patch is already
# collected, so moving the agent's branch is harmless.
"${GIT[@]}" reset -q --hard "$BASE" \
  || { echo -1 > /logs/verifier/reward.txt; exit 8; }
"${GIT[@]}" clean -qfd \
  || { echo -1 > /logs/verifier/reward.txt; exit 8; }
rm -f "$INDEX"

# ── 2. run upstream's verifier entrypoint ───────────────────────────────────
# test.sh owns prepare -> suites -> grade and writes reward.json (or, via its own
# EXIT trap, the reward.txt=-1 crash sentinel).
#
# The log MUST live outside /logs/verifier: test.sh globs /logs/verifier/*.log to
# echo raw suite output into its stdout, so logging there makes it read the file
# it is presently writing — the cat never terminates and `grader.py grade` is
# never reached (observed: reward.txt=-1 with no reward.json). /logs/deepswe-verifier.log
# keeps the full transcript while leaving test.sh's glob to the suite logs it means.
bash /tests/test.sh > /logs/deepswe-verifier.log 2>&1

# ── 3. bridge reward.json -> reward.txt (rule 18) ───────────────────────────
if [ -f /logs/verifier/reward.json ]; then
  python3 -c 'import json;print(json.load(open("/logs/verifier/reward.json"))["reward"])' \
    > /logs/verifier/reward.txt 2>/dev/null \
    || echo 0 > /logs/verifier/reward.txt
fi
# No reward at all => the verifier never produced a verdict; -1 says "not graded"
# rather than silently reporting a 0 the agent didn't earn.
[ -f /logs/verifier/reward.txt ] || echo -1 > /logs/verifier/reward.txt
# /logs is in-memory and goes with the pod, so a 0 would leave no trace of why.
# Keep the verifier's output beside result.json (as terminal-bench does, a3b682ed).
mkdir -p /output/task/verifier
cp -R /logs/verifier/. /output/task/verifier/ 2>/dev/null || true
cp /logs/artifacts/model.patch /output/task/verifier/model.patch 2>/dev/null || true
cp /logs/deepswe-verifier.log /output/task/verifier/ 2>/dev/null || true
exit 0
