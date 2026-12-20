#!/bin/bash
# adapters/github.sh: the work list is the open issues of one GitHub repo (GITHUB_REPO in kit.conf).
# Called only by bin/worklist, which has already checked the arguments. It uses plain `gh`, signed
# in as the client's own account (`gh auth login`). The contract is in adapters/README.md.
#
# How the contract maps to GitHub:
#   item       an issue; its id is the issue number
#   state      one of the labels blocked, parked, finished, delivered; no such label means open
#   owner      the label owner:<name>
#   requester  the issue's author
#   close      `gh issue close` with the reason as a comment
# `setup` makes the four state labels. An owner label is made the first time it is used.
# GH names the gh program (the tests point it at a fake).
# shellcheck disable=SC2016 # the jq programs below keep their own $names
set -uo pipefail
GH=${GH:-gh}
R=${GITHUB_REPO:-}
fail() { echo "worklist: github: $*" >&2; exit 2; }
[[ $R =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || fail "GITHUB_REPO in kit.conf must be owner/name"
sub=$1; shift

DEFS='def state: [.labels[].name] as $l
    | if ($l|index("delivered")) then "delivered" elif ($l|index("finished")) then "finished"
      elif ($l|index("blocked")) then "blocked" elif ($l|index("parked")) then "parked" else "open" end;
  def owner: ([.labels[].name|select(startswith("owner:"))|ltrimstr("owner:")]|first) // "-";'
# issues <json fields> <jq program>: every open issue through the program.
issues() { "$GH" issue list -R "$R" --state open --limit 1000 --json "$1" --jq "$DEFS $2"; }
# emit <lines>: print the non-empty lines, then the count. Returns 1 when the count is above 0.
emit() {
  local n=0 line
  while IFS= read -r line; do
    [[ -n $line ]] && { printf '%s\n' "$line"; n=$((n + 1)); }
  done <<<"$1"
  echo "count: $n"
  ((n == 0))
}

case $sub in
stuck)
  [[ ${WL_ASK_CUTOFF:-} =~ ^[0-9]+$ ]] || fail "no ask cutoff; call this through bin/worklist"
  out=$(issues number,title,labels,comments '.[]
    | ([.comments[]|select(.body|split("\n")|any(test("^(Asked|Chased):.*(https?://|\\bid[:=] *[^ ])")))
        |.createdAt|fromdateiso8601]|max // 0) as $ask
    | (if state == "blocked" and $ask == 0 then "no-ask"
       elif state == "blocked" and $ask < '"$WL_ASK_CUTOFF"' then "stale-ask"
       elif owner == "-" then "no-owner" else empty end) as $why
    | [.number, $why, .title]|@tsv') || fail "can't list $R"
  emit "$out" ;;
finished)
  out=$(issues number,title,labels '.[]|select(state == "finished")|[.number, .title]|@tsv') || fail "can't list $R"
  emit "$out" ;;
open-count)
  n=$(issues number 'length') || fail "can't list $R"
  echo "open: $n" ;;
list)
  out=$(issues number,title,labels '.[]|[.number, state, owner, .title]|@tsv') || fail "can't list $R"
  out=$(awk -F'\t' -v s="$1" -v o="$2" '(s == "all" || $2 == s) && (o == "all" || $3 == o)' <<<"$out")
  emit "$out"; exit 0 ;;
show)
  "$GH" issue view "$1" -R "$R" --json title,body,author,labels,state,comments --jq "$DEFS"'
    "title: \(.title)", "state: \(if .state == "CLOSED" then "closed" else state end)", "owner: \(owner)",
    "requester: \(.author.login)", "", .body,
    (.comments[]|"", "--- \(.author.login) \(.createdAt)", .body)' || fail "can't read #$1 in $R" ;;
comment)
  url=$("$GH" issue comment "$1" -R "$R" --body-file -) || fail "can't comment on #$1"
  url=$(tail -n 1 <<<"$url")
  echo "commented: $1 ${url:--}" ;;
set-state)
  remove=""
  for l in blocked parked finished delivered; do [[ $l == "$2" ]] || remove="$remove${remove:+,}$l"; done
  if [[ $2 == open ]]; then
    "$GH" issue edit "$1" -R "$R" --remove-label "$remove" >/dev/null || fail "can't set #$1 to open (run \`worklist setup\` once to make the labels)"
  else
    "$GH" issue edit "$1" -R "$R" --remove-label "$remove" --add-label "$2" >/dev/null || fail "can't set #$1 to $2 (run \`worklist setup\` once to make the labels)"
  fi
  echo "state: $1 $2" ;;
set-owner)
  old=$("$GH" issue view "$1" -R "$R" --json labels \
    --jq '[.labels[].name|select(startswith("owner:"))|select(. != "owner:'"$2"'")]|join(",")') || fail "can't read #$1 in $R"
  "$GH" label create "owner:$2" -R "$R" >/dev/null 2>&1 || true # it already exists
  if [[ -n $old ]]; then
    "$GH" issue edit "$1" -R "$R" --remove-label "$old" --add-label "owner:$2" >/dev/null || fail "can't set the owner of #$1"
  else
    "$GH" issue edit "$1" -R "$R" --add-label "owner:$2" >/dev/null || fail "can't set the owner of #$1"
  fi
  echo "owner: $1 $2" ;;
close)
  # gh writes its own "Closed issue" line to stderr; keep it out of the one-line answer (#464 fix 9).
  out=$("$GH" issue close "$1" -R "$R" --comment "$(cat)" 2>&1) || fail "can't close #$1: $(tail -n 1 <<<"$out")"
  echo "closed: $1" ;;
create)
  url=$("$GH" issue create -R "$R" --title "$1" --body-file -) || fail "can't create an item in $R"
  url=$(tail -n 1 <<<"$url"); id=${url##*/}
  [[ $id =~ ^[0-9]+$ ]] || fail "gh did not print the new issue's link"
  echo "created: $id" ;;
setup)
  for l in blocked parked finished delivered; do "$GH" label create "$l" -R "$R" >/dev/null 2>&1 || true; done
  have=$("$GH" label list -R "$R" --limit 500 --json name --jq '.[].name') || fail "can't list the labels of $R"
  for l in blocked parked finished delivered; do
    grep -qx "$l" <<<"$have" || fail "label $l is missing in $R and could not be made"
  done
  echo "setup: ok" ;;
*) fail "unknown command $sub" ;;
esac
