#!/bin/bash
# test/helpers.sh: shared by the kit's tests. Sourced. Everything a test makes lives in one
# temporary folder that is removed when the test ends. No test touches the network, a timer or tmux.
# shellcheck disable=SC2034 # the tests that source this file read kit_src
kit_src=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
# The company's roles and jobs: 01-agents/ beside the kit in a company's repo, and the company
# template's 01-agents/ in Ouvrix's repo, where the standard jobs' files live.
agents_src=$kit_src/../01-agents; [[ -d $agents_src ]] || agents_src=$kit_src/../company-template/01-agents
agents_src=$(cd "$agents_src" 2>/dev/null && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/kit-test.XXXXXX"); tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
fails=0
check() { if [[ $2 == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: want [$3] got [$2]"; fails=$((fails + 1)); fi; }
# has <name> <text> <fixed string>: the text holds the string.
has() { if grep -qF -- "$3" <<<"$2"; then echo "ok   $1"; else echo "FAIL $1: [$3] not in [${2:0:300}]"; fails=$((fails + 1)); fi; }
hasnt() { if grep -qF -- "$3" <<<"$2"; then echo "FAIL $1: [$3] is in the text"; fails=$((fails + 1)); else echo "ok   $1"; fi; }
# job_at <top> <role> <key> [front-matter lines]: write a small job file in its one home.
job_at() {
  local top=$1 role=$2 key=$3; shift 3
  mkdir -p "$top/01-agents/$role/jobs/$key"
  { echo "---"; echo "key: $key"; echo "owner: tester"; echo "objective: test objective"; echo "proof: test proof"; printf '%s\n' "$@"; echo "---"; echo "Steps for $key."; } \
    >"$top/01-agents/$role/jobs/$key/CONTEXT.md"
}
finish() { echo; if ((fails == 0)); then echo "all passed"; else echo "$fails failed"; exit 1; fi; }
# write_conf <file> [extra lines]: a kit.conf for client acme, with state under $tmp.
write_conf() {
  cat >"$1" <<C
CLIENT_SLUG=acme
LEAD_NAME=Alex
DIRECTOR=Dana T.
REPO_DIR=$tmp/repo
STATE_DIR=$tmp/state
TIMEZONE=America/Toronto
CLAUDE_BIN=$tmp/fake/claude
MODEL_ROUTINE=routine-model
MODEL_HEAVY=heavy-model
ALLOWED_TOOLS=Bash Read mcp__orders
GITHUB_REPO=example/work
C
  shift
  (($#)) && printf '%s\n' "$@" >>"${KIT_CONF}"
  return 0
}
