#!/bin/bash
# kit-update.sh [--dry-run] <new kit> <your kit>: bring a company's kit folder up to Ouvrix's, and keep
# the company's own files. Run the copy that comes with the new kit, on a branch of your repo:
#   bash ~/GitHub/company-kit-source/kit/bin/kit-update.sh ~/GitHub/company-kit-source/kit ~/GitHub/<your-repo>/kit
# Never changed or deleted: kit.conf, kit.conf.local, goals.md, kit.keep, and every path in the
# company's own kit.keep. kit.keep sits in the company's kit folder, one path from that folder per
# line: a file, a folder (all that is in it), or a pattern such as test/acme-*. # starts a comment.
# Every other file is made the same as the new kit's, and a file the new kit no longer has is deleted.
# Without a kit.keep, nothing is changed when a file would be deleted: the files are listed and the
# exit is 3, so the company first says which are its own (an empty kit.keep means none).
# Prints one line per file: add, change, delete, or `keep <path> (yours differs from Ouvrix's)`,
# then `kit-update: <n> added, <n> changed, <n> deleted, <n> kept`.
# In a git clone only committed or staged files are read or deleted, so stray local files stay out of it.
# Nothing is overwritten or deleted unless your last commit holds that very content, so an update can
# always be undone. When a file it would change or delete is untracked, ignored, or edited since that
# commit, nothing is changed at all: each such file is named with the reason, and the exit is 4. The
# same goes for a kit folder outside git.
# When the company's kit.conf or kit.conf.local holds a line the new kit doesn't know, nothing is changed
# and the exit is 5: with that line every script of the new kit stops, the keeper and the medic included.
# Every such line is named at once, by its name or, when it isn't NAME=value, by its line number.
# Exit 0 done, 1 a file can't be written, 2 bad arguments or a bad kit.keep line, 3, 4 and 5 see above.
# It commits nothing.
set -uo pipefail
dry=0; [[ ${1:-} == --dry-run ]] && { dry=1; shift; }
(($# == 2)) || { echo "usage: kit-update.sh [--dry-run] <new kit> <your kit>" >&2; exit 2; }
src=$(cd "$1" 2>/dev/null && pwd -P) && [[ -f $src/bin/run-job.sh && -f $src/doctor.sh ]] ||
  { echo "kit-update: $1 is not a kit folder" >&2; exit 2; }
dst=$(cd "$2" 2>/dev/null && pwd -P) || { echo "kit-update: no folder $2" >&2; exit 2; }
[[ $src != "$dst" ]] || { echo "kit-update: both folders are the same" >&2; exit 2; }

keep=(kit.conf kit.conf.local goals.md kit.keep)
if [[ -f $dst/kit.keep ]]; then
  while IFS= read -r l || [[ -n $l ]]; do
    l=${l%%#*}; l=${l%$'\r'}; l=${l#"${l%%[![:space:]]*}"}; l=${l%"${l##*[![:space:]]}"}; l=${l#./}; l=${l%/}
    [[ -n $l ]] || continue
    case /$l/ in *//* | */../* | */./*) echo "kit-update: kit.keep: $l is not a path inside the kit folder" >&2; exit 2 ;; esac
    keep+=("$l")
  done <"$dst/kit.keep"
fi
kept() { local k; for k in "${keep[@]}"; do
  # shellcheck disable=SC2053 # the right side is a pattern on purpose
  [[ $1 == $k || $1 == $k/* ]] && return 0; done; return 1; }
files() { # paths from the folder, one per line
  if git -C "$1" rev-parse --is-inside-work-tree >/dev/null 2>&1 && [[ -n $(git -C "$1" ls-files | head -n 1) ]]; then
    git -C "$1" -c core.quotePath=false ls-files
  else (cd "$1" && find . -type f | sed 's|^\./||'); fi | LC_ALL=C sort
}
# at_risk <path>: true when git has no copy of what is there now; prints why. It compares the content with
# the last commit itself, because git status hides an ignored file and one marked assume-unchanged.
at_risk() {
  local p=$dst/$1 now="" was
  if [[ -L $p ]]; then now=$(readlink "$p" | tr -d '\n' | git -C "$dst" hash-object --stdin 2>/dev/null)
  elif [[ -d $p ]]; then echo "a folder has this name"; return 0
  else now=$(git -C "$dst" hash-object -- "$1" 2>/dev/null); fi
  was=$(git -C "$dst" rev-parse -q --verify "HEAD:./$1" 2>/dev/null)
  [[ -n $now && $now == "$was" ]] && return 1
  if [[ -n $was ]]; then echo "changed since your last commit"
  elif git -C "$dst" check-ignore -q -- "$1" 2>/dev/null; then echo "ignored by git"
  elif git -C "$dst" ls-files --error-unmatch -- "$1" >/dev/null 2>&1; then echo "not committed yet"
  else echo "not in git"; fi
}

# The new kit's own reader is asked, so the list of known lines lives in one place. It names every unknown
# line at once and never prints a value.
if [[ -f $dst/kit.conf && -f $src/lib/common.sh ]]; then
  # shellcheck disable=SC2016 # expanded by the inner bash
  unknown=$(env -u KIT_DIR KIT_CONF="$dst/kit.conf" bash -c '. "$1/lib/common.sh"; conf_load' _ "$src" 2>&1 >/dev/null | grep '^kit: unknown line in ')
  if [[ -n $unknown ]]; then
    echo "kit-update: nothing changed. The new kit doesn't know these lines of yours, and every script would stop on them:" >&2
    echo "  ${unknown#kit: }" >&2
    echo "Remove each line you no longer need. For one you do need, ask Ouvrix to add it to the kit first." >&2
    exit 5
  fi
fi

add=() change=() del=() mine=()
from=$(files "$src"); to=$(files "$dst")
while IFS= read -r f; do
  [[ -n $f && -f $src/$f ]] || continue
  if kept "$f"; then [[ -f $dst/$f ]] && ! cmp -s "$src/$f" "$dst/$f" && mine+=("$f"); continue; fi
  if [[ ! -e $dst/$f && ! -L $dst/$f ]]; then add+=("$f")
  elif ! cmp -s "$src/$f" "$dst/$f" || [[ -x $src/$f && ! -x $dst/$f ]] || [[ ! -x $src/$f && -x $dst/$f ]]; then change+=("$f"); fi
done <<<"$from"
n_kept=0
while IFS= read -r f; do
  [[ -n $f && -e $dst/$f ]] || continue
  if kept "$f"; then n_kept=$((n_kept + 1)); continue; fi
  [[ -f $src/$f ]] && grep -qxF -- "$f" <<<"$from" || del+=("$f")
done <<<"$to"

if ((${#del[@]})) && [[ ! -f $dst/kit.keep ]]; then
  echo "kit-update: nothing changed. These files are only in $dst:" >&2
  printf '  %s\n' "${del[@]}" >&2
  echo "Write the ones that are yours in $dst/kit.keep, one path a line (an empty file means none), then run this again. The rest are deleted." >&2
  exit 3
fi
risk=()
for f in ${change[@]+"${change[@]}"} ${del[@]+"${del[@]}"}; do
  why=$(at_risk "$f") && risk+=("$f ($why)")
done
if ((${#risk[@]})); then
  echo "kit-update: nothing changed. The update would lose what is in these files of $dst, and git has no copy:" >&2
  printf '  %s\n' "${risk[@]}" >&2
  echo "To keep yours, write its path in $dst/kit.keep. To take Ouvrix's, commit yours or move it away first. Then run this again." >&2
  exit 4
fi
for f in ${add[@]+"${add[@]}"}; do echo "add $f"; done
for f in ${change[@]+"${change[@]}"}; do echo "change $f"; done
for f in ${del[@]+"${del[@]}"}; do echo "delete $f"; done
for f in ${mine[@]+"${mine[@]}"}; do echo "keep $f (yours differs from Ouvrix's)"; done
if ((!dry)); then
  for f in ${add[@]+"${add[@]}"} ${change[@]+"${change[@]}"}; do
    # Written beside the old file and moved over it, so a script that is running is never half new.
    new=""
    if ! { mkdir -p "$(dirname "$dst/$f")" && new=$(mktemp "$dst/$f.kit-new.XXXXXX") && cp -p "$src/$f" "$new" && mv -f "$new" "$dst/$f"; }; then
      [[ -n $new ]] && rm -f -- "$new"
      echo "kit-update: can't write $dst/$f" >&2; exit 1
    fi
  done
  for f in ${del[@]+"${del[@]}"}; do rm -f -- "$dst/$f"; done
fi
echo "kit-update: ${#add[@]} added, ${#change[@]} changed, ${#del[@]} deleted, $n_kept kept$( ((dry)) && echo ' (dry run)')"
