#!/bin/bash
# adapters/litetracker.sh: the work list is the stories of one LiteTracker project (LITETRACKER_PROJECT
# in kit.conf), over LiteTracker's v5 HTTP API with the header X-TrackerToken. No MCP server.
# Called only by bin/worklist, which has already checked the arguments. The contract is in
# adapters/README.md; the mapping is in adapters/litetracker.md.
#
# The token: LITETRACKER_TOKEN_FILE (a file that holds only the token) or LITETRACKER_TOKEN_CMD (a
# command that prints it, such as a 1Password `op read` of the client's own item). The runner strips the
# 1Password variable from a job's environment, so the adapter reads the token itself, once per call of the adapter.
# The token goes to curl on standard input, never on its command line, and is never printed.
#
#   item       a story; its id is the story id
#   open       every story whose state is not accepted
#   state      delivered or finished from current_state; else the label blocked; else the label
#              parked, or a story in the icebox (unscheduled); else open
#   owner      the username of the story's first owner; - when it has none
#   fields     v5 drops a field name it does not know, at HTTP 200: reads ask for title and owners,
#              never name or owner_ids (#492). Every write is read back, because v5 can answer 200
#              and change nothing.
#   requester  the username of the person who requested the story
#   close      a comment, then the story steps through started, finished, delivered and accepted
# Test seams: CURL (the curl program), LITETRACKER_API (the API root).
# shellcheck disable=SC2016 # the jq programs below keep their own $names
set -uo pipefail
CURL=${CURL:-curl}
API=${LITETRACKER_API:-https://app.litetracker.com/services/v5}
P=${LITETRACKER_PROJECT:-}
fail() { echo "worklist: litetracker: $*" >&2; exit 2; }
[[ $P =~ ^[0-9]+$ ]] || fail "LITETRACKER_PROJECT in kit.conf must be the project's number"
sub=$1; shift

token() {
  local t=""
  if [[ -n ${LITETRACKER_TOKEN_FILE:-} ]]; then
    t=$(head -n 1 "$LITETRACKER_TOKEN_FILE" 2>/dev/null) || t=""
  elif [[ -n ${LITETRACKER_TOKEN_CMD:-} ]]; then
    t=$(bash -c "$LITETRACKER_TOKEN_CMD" 2>/dev/null | head -n 1) || t=""
  fi
  t=${t//[$'\r\t ']/}
  [[ -n $t ]] || fail "no token: set LITETRACKER_TOKEN_FILE or LITETRACKER_TOKEN_CMD in kit.conf"
  [[ $t =~ ^[A-Za-z0-9_-]+$ ]] || fail "the token holds characters a token can't hold"
  printf '%s' "$t"
}
# Read once, here, so a missing token is one line on stderr and not one per call.
TOKEN=$(token) || exit 2
# api <method> <path> [json body]: the response body. Fails on any HTTP error.
api() {
  local body=() f
  if (($# > 2)); then
    f=$(mktemp "${TMPDIR:-/tmp}/lt-body.XXXXXX"); printf '%s' "$3" >"$f"
    body=(-H "Content-Type: application/json" --data-binary "@$f")
  fi
  printf 'header = "X-TrackerToken: %s"\n' "$TOKEN" |
    "$CURL" -sS --fail -K - -X "$1" ${body[@]+"${body[@]}"} "$API$2"
  local rc=$?
  [[ -n ${f:-} ]] && rm -f "$f"
  return $rc
}

FIELDS='id,title,current_state,labels,owners'
# stories: every story of the project, all pages, as one JSON array. Pages join on jq's standard
# input, never as an argument: a page of 500 stories with titles, labels and owners runs past Linux's
# 128 KB limit on one argument ("Argument list too long" on project 937, 2026-12-19).
stories() {
  local off=0 page n all='[]'
  while :; do
    page=$(api GET "/projects/$P/stories?limit=500&offset=$off&fields=$FIELDS") || return 1
    all=$(printf '%s\n%s\n' "$all" "$page" | jq -cs '.[0] + .[1]') || return 1
    n=$(jq length <<<"$page"); ((n < 500)) && break
    off=$((off + 500))
  done
  printf '%s\n' "$all"
}
# people: {"<person id>": "<username>"} for the project's members.
people() {
  api GET "/projects/$P/memberships?fields=person" |
    jq -c 'map({key: (.person.id|tostring), value: (.person.username // .person.initials // .person.name)})|from_entries'
}
DEFS='def state: [.labels[]?.name] as $l
    | if .current_state == "delivered" then "delivered" elif .current_state == "finished" then "finished"
      elif ($l|index("blocked")) then "blocked" elif ($l|index("parked")) or .current_state == "unscheduled" then "parked"
      else "open" end;
  def owner($m): (.owners // [])[0] as $o
    | if $o == null then "-" else ($m[$o.user_id|tostring] // $m[$o.id|tostring] // $o.initials // $o.name // "-") end;'
# open_stories <jq program>: the program over the stories that are not accepted, with $m the people.
open_stories() {
  local s m
  s=$(stories) || return 1
  m=$(people) || return 1
  jq -r --argjson m "$m" "$DEFS"' [.[]|select(.current_state != "accepted")] | '"$1" <<<"$s"
}
emit() {
  local n=0 line
  while IFS= read -r line; do
    [[ -n $line ]] && { printf '%s\n' "$line"; n=$((n + 1)); }
  done <<<"$1"
  echo "count: $n"
  ((n == 0))
}
story() { api GET "/projects/$P/stories/$1?fields=$FIELDS,description,requested_by_id"; }
# step <id> <from state> <to state>: walk the story through LiteTracker's states in order.
step() {
  local id=$1 cur=$2 to=$3 order="unscheduled unstarted rejected started finished delivered accepted" s go=0
  [[ $cur == "$to" ]] && return 0
  for s in started finished delivered accepted; do
    if ((go == 0)); then
      case "$cur:$s" in unscheduled:started | unstarted:started | rejected:started | started:finished | finished:delivered | delivered:accepted) go=1 ;; esac
    fi
    ((go)) || continue
    api PUT "/projects/$P/stories/$id" "{\"current_state\":\"$s\"}" >/dev/null || fail "story $id stays $cur: LiteTracker refused $s"
    cur=$s
    [[ $s == "$to" ]] && return 0
  done
  fail "story $id is $cur and can't step to $to (states go: $order)"
}
# label_names <story json>: the story's label names, sorted, as a JSON array.
label_names() { jq -c '[.labels[]?.name]|sort' <<<"$1"; }
# set_label <id> <story json> <blocked|parked|none>: blocked and parked follow the wanted state, one
# label at a time. A whole-list PUT is never sent, so a label this adapter did not set is never touched.
set_label() {
  local id=$1 s=$2 want=$3 l lid after expect
  expect=$(jq -c --arg w "$want" '[.labels[]?.name|select(. != "blocked" and . != "parked")] + (if $w == "none" then [] else [$w] end)|unique' <<<"$s")
  [[ $(label_names "$s") == "$expect" ]] && return 0
  for l in blocked parked; do
    lid=$(jq -r --arg l "$l" 'first(.labels[]?|select(.name == $l)|.id) // empty' <<<"$s")
    if [[ $l == "$want" && -z $lid ]]; then
      api POST "/projects/$P/stories/$id/labels" "$(jq -nc --arg l "$l" '{name: $l}')" >/dev/null || fail "can't add the label $l to story $id"
    elif [[ $l != "$want" && -n $lid ]]; then
      api DELETE "/projects/$P/stories/$id/labels/$lid" >/dev/null || fail "can't remove the label $l from story $id"
    fi
  done
  after=$(story "$id") || fail "can't read story $id back"
  [[ $(label_names "$after") == "$expect" ]] || fail "story $id labels are $(label_names "$after"), not $expect: LiteTracker did not apply the change"
}

case $sub in
stuck)
  [[ ${WL_ASK_CUTOFF:-} =~ ^[0-9]+$ ]] || fail "no ask cutoff; call this through bin/worklist"
  rows=$(open_stories '.[]|[.id, state, owner($m), .title]|@tsv') || fail "can't list project $P"
  out=""
  while IFS=$'\t' read -r id st ow title; do
    [[ -n $id ]] || continue
    why=""
    if [[ $st == blocked ]]; then
      c=$(api GET "/projects/$P/stories/$id/comments?fields=text,created_at") || fail "can't read the comments of story $id"
      ask=$(jq -r '[.[]|select((.text // "")|split("\n")|any(test("^(Asked|Chased):.*(https?://|\\bid[:=] *[^ ])")))|.created_at|fromdateiso8601]|max // 0' <<<"$c")
      if ((ask == 0)); then why=no-ask; elif ((ask < WL_ASK_CUTOFF)); then why=stale-ask; fi
    fi
    [[ -z $why && $ow == - ]] && why=no-owner
    [[ -n $why ]] && out+="$id"$'\t'"$why"$'\t'"$title"$'\n'
  done <<<"$rows"
  emit "$out" ;;
finished)
  out=$(open_stories '.[]|select(state == "finished")|[.id, .title]|@tsv') || fail "can't list project $P"
  emit "$out" ;;
open-count)
  n=$(open_stories 'length') || fail "can't list project $P"
  echo "open: $n" ;;
list)
  out=$(open_stories '.[]|[.id, state, owner($m), .title]|@tsv') || fail "can't list project $P"
  out=$(awk -F'\t' -v s="$1" -v o="$2" '(s == "all" || $2 == s) && (o == "all" || $3 == o)' <<<"$out")
  emit "$out"; exit 0 ;;
show)
  s=$(story "$1") || fail "can't read story $1"
  m=$(people) || fail "can't read the members of project $P"
  c=$(api GET "/projects/$P/stories/$1/comments?fields=text,created_at,person_id") || fail "can't read the comments of story $1"
  # The comments go in as a file, not an argument: a long thread can pass the one-argument limit.
  jq -r --argjson m "$m" --slurpfile cs <(printf '%s' "$c") "$DEFS"' $cs[0] as $c |
    "title: \(.title)", "state: \(if .current_state == "accepted" then "closed" else state end)", "owner: \(owner($m))",
    "requester: \($m[.requested_by_id|tostring] // "-")", "", (.description // ""),
    ($c[]|"", "--- \($m[.person_id|tostring] // "-") \(.created_at)", (.text // ""))' <<<"$s" ;;
comment)
  r=$(api POST "/projects/$P/stories/$1/comments" "$(jq -Rsc '{text: .}')") || fail "can't comment on story $1"
  echo "commented: $1 id: $(jq -r '.id // "-"' <<<"$r")" ;;
set-state)
  s=$(story "$1") || fail "can't read story $1"
  cur=$(jq -r .current_state <<<"$s")
  case $2 in blocked | parked) set_label "$1" "$s" "$2" ;; *) set_label "$1" "$s" none ;; esac
  case $2 in
  finished | delivered) step "$1" "$cur" "$2" ;;
  *) # open, blocked, parked: a finished story goes back to started; a delivered one is rejected (a QA fail).
    case $cur in
    finished) api PUT "/projects/$P/stories/$1" '{"current_state":"started"}' >/dev/null || fail "can't move story $1 back to started" ;;
    delivered) api PUT "/projects/$P/stories/$1" '{"current_state":"rejected"}' >/dev/null || fail "can't reject story $1" ;;
    esac ;;
  esac
  echo "state: $1 $2" ;;
set-owner)
  m=$(api GET "/projects/$P/memberships?fields=person") || fail "can't read the members of project $P"
  pid=$(jq -r --arg n "$2" '[.[].person|select([.username, .initials, .name]|map(ascii_downcase? // "")|index($n|ascii_downcase))|.id]|first // empty' <<<"$m")
  [[ -n $pid ]] || fail "no member of project $P is called $2"
  api PUT "/projects/$P/stories/$1" "{\"owner_ids\":[$pid]}" >/dev/null || fail "can't set the owner of story $1"
  s=$(story "$1") || fail "can't read story $1 back"
  jq -e --argjson p "$pid" '(.owners // [])[0]|. != null and (.id == $p or .user_id == $p)' <<<"$s" >/dev/null ||
    fail "story $1 has no owner $2 after the change: LiteTracker did not apply it"
  echo "owner: $1 $2" ;;
close)
  api POST "/projects/$P/stories/$1/comments" "$(jq -Rsc '{text: .}')" >/dev/null || fail "can't comment on story $1"
  s=$(story "$1") || fail "can't read story $1"
  step "$1" "$(jq -r .current_state <<<"$s")" accepted
  echo "closed: $1" ;;
create)
  # A bug can be started, delivered and accepted without an estimate; a chore can't be delivered.
  r=$(api POST "/projects/$P/stories" "$(jq -Rsc --arg t "$1" '{name: $t, description: ., story_type: "bug"}')") || fail "can't create a story in project $P"
  id=$(jq -r '.id // empty' <<<"$r"); [[ $id =~ ^[0-9]+$ ]] || fail "LiteTracker did not return the new story's id"
  # Create takes name and answers it as title; an empty title can land behind a 200, so read it back.
  s=$(story "$id") || fail "can't read new story $id back"
  [[ -n $(jq -r '.title // empty' <<<"$s") ]] || fail "new story $id has an empty title"
  echo "created: $id" ;;
setup)
  have=$(api GET "/projects/$P/labels") || fail "can't list the labels of project $P"
  for l in blocked parked; do
    jq -e --arg l "$l" 'any(.[]; .name == $l)' <<<"$have" >/dev/null && continue
    api POST "/projects/$P/labels" "{\"name\":\"$l\"}" >/dev/null || fail "label $l is missing in project $P and could not be made"
  done
  echo "setup: ok" ;;
*) fail "unknown command $sub" ;;
esac
