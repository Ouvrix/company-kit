#!/bin/bash
# setup.sh <folder> <Company> <Lead name>: make your company folder from this clone.
#   bash setup.sh ~/GitHub/acme-agents "Acme" "Alex"
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
if (($# != 3)); then echo "usage: setup.sh <folder> <Company> <Lead name>" >&2; exit 2; fi
dest=$1 company=$2 lead=$3
case "$company$lead" in *[/\\\&\|]*) echo "setup: a name may not hold / \\ & or |" >&2; exit 2 ;; esac
if [[ -e $dest && -n $(ls -A "$dest") ]]; then echo "setup: $dest exists and is not empty" >&2; exit 2; fi
mkdir -p "$dest"; dest=$(cd "$dest" && pwd -P)
rsync -a --exclude /.git --exclude /README.md --exclude /setup.sh "$here"/ "$dest"/
find "$dest" -name .gitkeep -delete
find "$dest" -path "$dest/kit" -prune -o -type f -name '*.md' -print0 |
  xargs -0 sed -i.bak -e "s/<Company>/$company/g" -e "s/<Lead name>/$lead/g"
find "$dest" -name '*.md.bak' -delete
echo "setup: made $dest for $company, lead $lead"
echo "next: cd $dest && git init -b main && git add -A && git commit -m 'Company folder from the Ouvrix kit'"
echo "then: copy kit/kit.conf.example to kit/kit.conf and follow kit/INSTALL.md on the company's machine"
