#!/usr/bin/env bash
# The quick lint: what ci.yml's lint job runs, by the same commands, each check
# only when a file it reads is listed. A check whose tool is not installed is a
# skip, not a failure. `brew style` needs Homebrew and stays CI's.
#
#   .github/scripts/check.sh --fast   over the files changed since the last push
#   .github/scripts/check.sh          over every file
#
# Changed: against the branch's upstream (HEAD where it has none), with what is
# uncommitted or untracked. zizmor runs offline. Prints a row per check, and a
# failed check's output; exits 1 when one failed.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 2

fast=0
case "${1:-}" in
--fast) fast=1 ;;
"") ;;
*)
  echo "usage: check.sh [--fast]" >&2
  exit 2
  ;;
esac

tmp="$(mktemp -d "${TMPDIR:-/tmp}/check.XXXXXX")" || exit 2
# shellcheck disable=SC2329 # the trap calls it
cleanup() {
  case "$tmp" in
  */check.??????) rm -r -- "$tmp" ;;
  esac
}
trap cleanup EXIT

# listed: the files a check may read, NUL-separated
listed() {
  local base=HEAD
  # every file, as before a first commit too
  if [ "$fast" -eq 0 ] || ! git rev-parse --quiet --verify HEAD >/dev/null 2>&1; then
    git ls-files -z --cached --others --exclude-standard
    return
  fi
  if git rev-parse --quiet --verify '@{upstream}' >/dev/null 2>&1; then
    base="$(git merge-base HEAD '@{upstream}')" || base=HEAD
  fi
  git diff -z --name-only --diff-filter=d "$base" --
  git ls-files -z --others --exclude-standard
}
files=()
while IFS= read -r -d '' f; do
  if [ -f "$f" ]; then files+=("$f"); fi
done < <(listed)

# pick PATTERN...: fill `picked` with the listed files a pattern matches (a *
# crosses /)
picked=()
pick() {
  local f pattern
  picked=()
  for f in ${files[@]+"${files[@]}"}; do
    for pattern in "$@"; do
      # shellcheck disable=SC2053 # the pattern is a glob on purpose
      if [[ $f == $pattern ]]; then
        picked+=("$f")
        break
      fi
    done
  done
}

failed=0
# run CHECK TOOL COMMAND...: COMMAND as CHECK's row, where a file was picked
# and TOOL is installed
run() {
  local check="$1" tool="$2"
  shift 2
  if [ "${#picked[@]}" -eq 0 ]; then
    printf '%-15s %-5s %s\n' "$check" - "none of its files listed"
  elif ! command -v "$tool" >/dev/null 2>&1; then
    printf '%-15s %-5s %s\n' "$check" skip "$tool is not installed"
  elif "$@" >"$tmp/log" 2>&1; then
    printf '%-15s %-5s %s\n' "$check" ok "${#picked[@]} of its files listed"
  else
    failed=1
    printf '%-15s %-5s %s\n' "$check" FAIL "${#picked[@]} of its files listed"
    cat "$tmp/log"
  fi
}

pick '*.sh'
run shellcheck shellcheck shellcheck -x ${picked[@]+"${picked[@]}"}
pick '.github/workflows/*' '.github/actionlint.yaml'
run actionlint actionlint actionlint
pick '.github/workflows/*' '.github/actions/*' '.github/scripts/lint_workflows.sh' '.github/scripts/lib.sh'
run lint-workflows yq .github/scripts/lint_workflows.sh
pick '.github/*'
run zizmor zizmor zizmor --no-progress --offline .
# its scope is the plans, the agent rules and what .claude/plan-scan.paths
# names, so any listed file may be in it
pick '*'
run plan-scan rg .claude/plan-scan

exit "$failed"
