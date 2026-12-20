#!/bin/bash
# setup.sh "<Company>" "<Lead name>": turn a fresh copy of company-kit into one company's folder.
#   bash setup.sh "Acme" "Alex"
# Run it once, in the top folder of your copy, never inside a clone of Ouvrix/company-kit itself
# (the README's step 1 removes .git first). It fills the company's and the lead's names into the
# Markdown files outside kit/, checks that no symbolic link arrived, and removes this script,
# tests/ and the kit's own README so they don't stay in the company's repo. It changes nothing
# outside its own folder.
set -euo pipefail
cd "$(dirname "$0")"
if (($# != 2)); then echo "usage: bash setup.sh \"<Company>\" \"<Lead name>\"" >&2; exit 2; fi
company=$1 lead=$2
case "$company$lead" in *[/\\\&\|]*) echo "setup: a name may not hold / \\ & or |" >&2; exit 2 ;; esac
[[ -n ${company// } && -n ${lead// } ]] || { echo "setup: both names are required" >&2; exit 2; }
[[ -f AGENTS.md && -d 01-agents && -d kit ]] || { echo "setup: run this in the top folder of a company-kit copy" >&2; exit 2; }
if [[ -d .git ]] && git remote get-url origin 2>/dev/null | grep -qi 'Ouvrix/company-kit'; then
  echo "setup: this is a clone of Ouvrix/company-kit itself; make your copy first (README, step 1)" >&2; exit 2
fi
if ! grep -rqlE '<Company>|<Lead name>' --include='*.md' --exclude-dir=kit --exclude-dir=.git .; then
  echo "setup: no <Company> or <Lead name> left to fill; this copy is already set up" >&2; exit 2
fi

links=$(find . -path ./.git -prune -o -type l -print)
if [[ -n $links ]]; then echo "setup: a company folder holds no links; these are here:" >&2; echo "$links" >&2; exit 1; fi

find . \( -path ./kit -o -path ./.git \) -prune -o -type f -name '*.md' -print0 |
  xargs -0 sed -i.bak -e "s/<Company>/$company/g" -e "s/<Lead name>/$lead/g"
find . -name '*.md.bak' -delete

rm -rf tests setup.sh README.md
printf '# %s\n\nThis is %s'"'"'s one folder. Start at [`AGENTS.md`](AGENTS.md).\n' "$company" "$company" > README.md
echo "setup: $company's folder is ready, lead $lead"
echo "next: git init -b main (if this is not already your repo), commit, push to the company's own GitHub repo,"
echo "      then follow kit/INSTALL.md on the company's always-on machine."
