#!/bin/bash
# Tests for adapters/litetracker.sh through bin/worklist, with a fake curl. No live LiteTracker call.
# Run: bash test/litetracker.test.sh
set -uo pipefail
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
export KIT_CONF=$tmp/kit.conf
mkdir -p "$tmp/fake" "$tmp/fix"
echo "tok_123" >"$tmp/lt-tok"
lt_conf() { write_conf "$KIT_CONF" "WORKLIST_ADAPTER=litetracker" "LITETRACKER_PROJECT=937" "$@"; }
lt_conf "LITETRACKER_TOKEN_FILE=$tmp/lt-tok"
WL=$kit_src/bin/worklist

# Fake curl, built from the shape of a real v5 response (#492; shape only, no client content): a story
# is answered with title, labels as objects with ids, and owners as objects with id, initials, name
# and user_id. Real v5 drops a field name it does not know at HTTP 200; this fake refuses it, and
# refuses a write key it does not know, so a wrong name fails a test instead of reading as empty.
# GETs answer from fixtures named after the path, cut to the fields asked for. Writes are recorded
# and change the fixtures, so the adapter's read-back sees them; FAKE_NOOP=1 answers 200 and changes
# nothing. The token must arrive on stdin (-K -), never in the arguments.
cat >"$tmp/fake/curl" <<'F'
#!/bin/bash
m=GET body=""; url=${!#}
for ((i = 1; i <= $#; i++)); do
  case ${!i} in -X) j=$((i + 1)); m=${!j} ;; --data-binary) j=$((i + 1)); b=${!j}; body=$(cat "${b#@}") ;; esac
done
grep -q 'tok_' <<<"$*" && { echo "fake curl: token in the arguments" >&2; exit 9; }
grep -q '^header = "X-TrackerToken: tok_123"$' || { echo "fake curl: no token header" >&2; exit 22; }
path=${url#https://lt.test/services/v5}
bare=${path%%\?*}
f=$(sed 's#^/projects/937##; s#/#_#g' <<<"$bare")
refuse() { echo "fake curl: $*" >&2; exit 22; }
keys() { # <allowed keys...>: refuse a body key that is not allowed
  local k; for k in $(jq -r 'keys[]' <<<"$body"); do [[ " $* " == *" $k "* ]] || refuse "unknown write key $k on $m $bare"; done
}
if [[ $m != GET ]]; then
  printf '%s %s %s\n' "$m" "$bare" "$body" >>"$FIX/calls"
  [[ -n ${FAKE_FAIL:-} ]] && { echo "curl: (22) The requested URL returned error: 403" >&2; exit 22; }
  case "$m $f" in
  "POST "*_comments) keys text; echo '{"kind":"comment","id":555}'; exit 0 ;;
  "POST _stories") keys name description story_type
    [[ -n ${FAKE_NOOP:-} ]] || jq '{kind: "story", id: 4242, project_id: 937, title: .name, current_state: "unscheduled", story_type, labels: [], owners: [], description, requested_by_id: 11}' <<<"$body" >"$FIX/_stories_4242.json"
    echo '{"kind":"story","id":4242}'; exit 0 ;;
  "POST _labels") keys name; echo '{"kind":"label","id":990}'; exit 0 ;;
  "POST _stories_"*_labels) keys name; s=$FIX/${f%_labels}.json
    [[ -n ${FAKE_NOOP:-} ]] || { jq --argjson b "$body" '.labels += [{kind: "label", id: (950 + (.labels|length)), project_id: 937, name: $b.name}]' "$s" >"$s.n" && mv "$s.n" "$s"; }
    echo '{"kind":"label","id":950}'; exit 0 ;;
  "DELETE _stories_"*_labels_*) s=$FIX/${f%_labels_*}.json lid=${f##*_}
    [[ -n ${FAKE_NOOP:-} ]] || { jq --argjson l "$lid" '.labels |= map(select(.id != $l))' "$s" >"$s.n" && mv "$s.n" "$s"; }
    exit 0 ;;
  "PUT _stories_"*) keys current_state owner_ids; s=$FIX/$f.json
    [[ -n ${FAKE_NOOP:-} ]] || { jq --argjson b "$body" 'if $b.current_state then .current_state = $b.current_state else . end
      | if $b.owner_ids then .owners = [$b.owner_ids[]|{id: (. + 9000), initials: "XX", name: "X", user_id: .}] else . end' "$s" >"$s.n" && mv "$s.n" "$s"; }
    echo '{"kind":"story"}'; exit 0 ;;
  *) refuse "no such write $m $bare" ;;
  esac
fi
case $f in
*_comments) known="id text created_at person_id" ;;
_memberships) known="id person role" ;;
_labels) known="id name" ;;
*) known="accepted_at blockers branches comments created_at current_state deadline description estimate external_id followers id integration_id kind labels owners project_id requested_by_id story_priority story_type tasks title transitions updated_at url" ;;
esac
asked=$(sed -n 's/.*[?&]fields=\([^&]*\).*/\1/p' <<<"$path")
for k in ${asked//,/ }; do [[ " $known " == *" $k "* ]] || refuse "unknown field $k in $path"; done
[[ $path =~ offset=([0-9]+) ]] && f="$f-${BASH_REMATCH[1]}"
[[ -f $FIX/$f.json ]] || refuse "no fixture $f for $path"
if [[ -n $asked && $f == _stories* && $f != *_comments ]]; then
  jq --arg a "$asked" '($a|split(",")) as $k | def cut: with_entries(select(.key as $x | $k|index($x))); if type == "array" then map(cut) else cut end' "$FIX/$f.json"
else cat "$FIX/$f.json"; fi
F
chmod +x "$tmp/fake/curl"
export CURL=$tmp/fake/curl FIX=$tmp/fix LITETRACKER_API=https://lt.test/services/v5
calls() { cat "$FIX/calls" 2>/dev/null; rm -f "$FIX/calls"; }
T=$'\t'
lab() { jq -c --argjson i "$1" --arg n "$2" -n '{kind: "label", id: $i, project_id: 937, name: $n}'; }
# On project 937 an owner's user_id is the member's person id; its id is a separate number that
# matches no member (checked 2026-12-19: user_id matched 39 of 40 owned stories, id matched none).
own() { jq -c --argjson i "$1" --arg n "$2" -n '{id: ($i + 9000), initials: ($n[0:2]|ascii_upcase), name: $n, user_id: $i}'; }
B=$(lab 901 blocked) A=$(lab 902 ads) K=$(own 11 Kate) N=$(own 12 Nora)
story() { # <id> <title> <state> <labels json> <owners json> [extra json]
  jq -c -n --argjson id "$1" --arg t "$2" --arg s "$3" --argjson l "$4" --argjson o "$5" --argjson x "${6:-"{}"}" \
    '{kind: "story", id: $id, project_id: 937, title: $t, current_state: $s, story_type: "feature", labels: $l, owners: $o} + $x'
}

# Page one holds 500 stories (all accepted but two), page two holds the rest: every page is read.
# Each accepted story carries a 2.5 KB title, so page one is over 1 MB: past one argument's limit on
# Linux (128 KB) and the whole command line's on macOS (1 MB). A page must never ride as an argument.
{ jq -n '[range(0; 498)|{kind: "story", id: (1000 + .), project_id: 937, title: ("old " * 625), current_state: "accepted", story_type: "feature", labels: [], owners: []}]'
  echo "[$(story 1 "plain work" started '[]' "[$K]"), $(story 2 "never asked" unstarted "[$B]" "[$K]")]"; } | jq -s add >"$FIX/_stories-0.json"
echo "[$(story 3 "asked Thursday" started "[$B]" "[$N]"), $(story 4 "in the icebox" unscheduled '[]' '[]'),
 $(story 5 "done, not tested" finished '[]' "[$N]"), $(story 6 $'tested\twith a tab' delivered '[]' "[$K]"),
 $(story 7 "no owner" rejected '[]' '[]')]" >"$FIX/_stories-500.json"
cat >"$FIX/_memberships.json" <<'J'
[{"person":{"id":11,"name":"Kate Fleet","username":"kate","initials":"KF"}},
 {"person":{"id":12,"name":"Nora Build","username":"nora","initials":"NB"}},
 {"person":{"id":13,"name":"Sam Lead","username":"sam","initials":"SL"}}]
J
echo '[]' >"$FIX/_stories_2_comments.json"
# shellcheck disable=SC2028 # the \n is JSON, for jq
echo '[{"text":"Note.\nAsked: Dana, https://example.com/t/1","created_at":"2026-12-10T15:00:00Z","person_id":12}]' >"$FIX/_stories_3_comments.json"
story 5 "done, not tested" finished "[$B, $A]" "[$N]" '{"description":"The body.","requested_by_id":13}' >"$FIX/_stories_5.json"
echo '[{"text":"first","created_at":"2026-12-11T10:00:00Z","person_id":11}]' >"$FIX/_stories_5_comments.json"
story 1 "plain work" unstarted '[]' "[$K]" >"$FIX/_stories_1.json"
story 6 tested delivered "[$A]" "[$K]" >"$FIX/_stories_6.json"
story 8 "waiting on Dana" started "[$A, $(lab 903 needs-review)]" "[$K]" >"$FIX/_stories_8.json"
echo '[{"id":1,"name":"blocked"}]' >"$FIX/_labels.json"
export WL_NOW; WL_NOW=$(jq -rn '"2026-12-14T17:00:00Z"|fromdateiso8601')

# --- read verbs
check "open-count: every page, accepted stories left out" "$(bash "$WL" open-count)" "open: 7"
check "list: id state owner title; icebox is parked; a tab in a title is written \\t" "$(bash "$WL" list)" \
  "1${T}open${T}kate${T}plain work
2${T}blocked${T}kate${T}never asked
3${T}blocked${T}nora${T}asked Thursday
4${T}parked${T}-${T}in the icebox
5${T}finished${T}nora${T}done, not tested
6${T}delivered${T}kate${T}tested\\twith a tab
7${T}open${T}-${T}no owner
count: 7"
check "list: filtered by state and owner" "$(bash "$WL" list blocked nora)" "3${T}blocked${T}nora${T}asked Thursday
count: 1"
out=$(bash "$WL" finished); rc=$?
check "finished: one line, exit 1" "$out $rc" "5${T}done, not tested
count: 1 1"
out=$(bash "$WL" stuck); rc=$?
check "stuck: no-ask and no-owner; a fresh Asked: line counts" "$out $rc" "2${T}no-ask${T}never asked
4${T}no-owner${T}in the icebox
7${T}no-owner${T}no owner
count: 3 1"
check "show: header, body and comments" "$(bash "$WL" show 5)" "title: done, not tested
state: finished
owner: nora
requester: sam

The body.

--- kate 2026-12-11T10:00:00Z
first"

# --- write verbs
check "comment: the comment id" "$(bash "$WL" comment 5 "QA pass: ran it")" "commented: 5 id: 555"
check "comment: the text is posted" "$(calls)" 'POST /projects/937/stories/5/comments {"text":"QA pass: ran it\n"}'
check "set-state delivered: no label write, steps from unstarted through started, finished, delivered" \
  "$(bash "$WL" set-state 1 delivered) $(calls | cut -d' ' -f1,3 | tr '\n' '|')" \
  'state: 1 delivered PUT {"current_state":"started"}|PUT {"current_state":"finished"}|PUT {"current_state":"delivered"}|'
check "set-state open on a delivered story: rejected (a QA fail), its label kept" \
  "$(bash "$WL" set-state 6 open >/dev/null; calls | cut -d' ' -f3 | tr '\n' '|') $(jq -c '[.labels[].name]' "$FIX/_stories_6.json")" '{"current_state":"rejected"}| ["ads"]'
check "set-state parked: blocked removed and parked added one at a time, ads kept, finished back to started" \
  "$(bash "$WL" set-state 5 parked >/dev/null; calls | cut -d' ' -f1,2,3 | tr '\n' '|') $(jq -c '[.labels[].name]' "$FIX/_stories_5.json")" \
  'DELETE /projects/937/stories/5/labels/901 |POST /projects/937/stories/5/labels {"name":"parked"}|PUT /projects/937/stories/5 {"current_state":"started"}| ["ads","parked"]'
check "set-state blocked: every label it did not set stays" \
  "$(bash "$WL" set-state 8 blocked) $(calls | wc -l | tr -d ' ') $(jq -c '[.labels[].name]' "$FIX/_stories_8.json")" 'state: 8 blocked 1 ["ads","needs-review","blocked"]'
check "set-state open: blocked comes off, the others stay" \
  "$(bash "$WL" set-state 8 open) $(jq -c '[.labels[].name]' "$FIX/_stories_8.json")" 'state: 8 open ["ads","needs-review"]'
FAKE_NOOP=1 bash "$WL" set-state 8 parked >/dev/null 2>"$tmp/err"; rc=$?; calls >/dev/null
check "set-state: a label write LiteTracker answers but does not apply exits 2" "$rc" "2"
has "set-state: a label write not applied says so" "$(cat "$tmp/err")" "LiteTracker did not apply the change"
check "set-owner: by username, read back" "$(bash "$WL" set-owner 1 nora) $(calls)" 'owner: 1 nora PUT /projects/937/stories/1 {"owner_ids":[12]}'
echo '[]' >"$FIX/_stories_1_comments.json"
check "show: the new owner reads back by username" "$(bash "$WL" show 1 | sed -n 3p)" "owner: nora"
FAKE_NOOP=1 bash "$WL" set-owner 6 nora 2>"$tmp/err"; rc=$?; calls >/dev/null
check "set-owner: not applied exits 2 and says so" "$rc $(cat "$tmp/err")" "2 worklist: litetracker: story 6 has no owner nora after the change: LiteTracker did not apply it"
bash "$WL" set-owner 1 nobody 2>"$tmp/err"; rc=$?
check "set-owner: an unknown name exits 2 with one line" "$rc $(cat "$tmp/err")" "2 worklist: litetracker: no member of project 937 is called nobody"
check "create: a bug sent as name, the new id, its title read back" "$(bash "$WL" create "New thing" "Body") $(calls) $(jq -r .title "$FIX/_stories_4242.json")" \
  'created: 4242 POST /projects/937/stories {"name":"New thing","description":"Body\n","story_type":"bug"} New thing'
rm -f "$FIX/_stories_4242.json"
FAKE_NOOP=1 bash "$WL" create "Lost" "x" 2>/dev/null; rc=$?; calls >/dev/null
check "create: a story that can't be read back exits 2" "$rc" "2"
check "setup: makes only the missing label" "$(bash "$WL" setup) $(calls)" 'setup: ok POST /projects/937/labels {"name":"parked"}'
story 6 tested delivered "[$A]" "[$K]" >"$FIX/_stories_6.json"
check "close: comment, then accepted" "$(bash "$WL" close 6 "accepted: saw it") $(calls | cut -d' ' -f3- | tr '\n' '|')" \
  'closed: 6 {"text":"accepted: saw it\n"}|{"current_state":"accepted"}|'

# --- CLOSE_STOPS_AT=delivered (#469 fix 2): close stops at delivered, and delivered leaves the count.
lt_conf "LITETRACKER_TOKEN_FILE=$tmp/lt-tok" "CLOSE_STOPS_AT=delivered"
story 1 "plain work" unstarted '[]' "[$K]" >"$FIX/_stories_1.json"
check "close stops at delivered: the requester accepts" "$(bash "$WL" close 1 "done: shipped") $(calls | cut -d' ' -f3- | tr '\n' '|')" \
  'closed: 1 delivered; the requester accepts it {"text":"done: shipped\n"}|{"current_state":"started"}|{"current_state":"finished"}|{"current_state":"delivered"}|'
check "open-count leaves delivered items out" "$(bash "$WL" open-count)" "open: 6"

# --- refusals and the token
FAKE_FAIL=1 bash "$WL" comment 5 "x" 2>"$tmp/err"; rc=$?
check "refused write: exit 2" "$rc" "2"
has "refused write: says so" "$(cat "$tmp/err")" "worklist: litetracker: can't comment on story 5"
lt_conf "LITETRACKER_TOKEN_CMD=echo tok_123"
check "token from a command" "$(bash "$WL" open-count)" "open: 7"
lt_conf
bash "$WL" open-count 2>"$tmp/err"; rc=$?
check "no token: exit 2" "$rc" "2"
has "no token: says where to set it" "$(cat "$tmp/err")" "set LITETRACKER_TOKEN_FILE or LITETRACKER_TOKEN_CMD"

# --- the fake itself refuses the names v5 drops, so this file can't pass on a wrong name again
check "fake: refuses a field v5 does not have" "$("$CURL" -K - "https://lt.test/services/v5/projects/937/stories?fields=id,name" <<<'header = "X-TrackerToken: tok_123"' 2>&1)" \
  "fake curl: unknown field name in /projects/937/stories?fields=id,name"
check "fake: refuses a whole-list labels write" "$(echo '{"labels":[]}' >"$tmp/b"; "$CURL" -K - -X PUT --data-binary "@$tmp/b" "https://lt.test/services/v5/projects/937/stories/1" <<<'header = "X-TrackerToken: tok_123"' 2>&1; calls >/dev/null)" \
  "fake curl: unknown write key labels on PUT /projects/937/stories/1"
finish
