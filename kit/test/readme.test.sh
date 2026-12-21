#!/bin/bash
# test/readme.test.sh: the kit README tells the next client how its lead acts on its own (#497):
# the lead's mandate section, in English and French, with no client's name in it.
here=$(cd "$(dirname "$0")" && pwd -P)
# shellcheck source=test/helpers.sh
. "$here/helpers.sh"
en=$(cat "$kit_src/README.md")
fr=$(cat "$kit_src/README.fr.md")
has "EN mandate heading" "$en" "## The lead's mandate"
has "EN decides reversible calls" "$en" "It decides every call that can be undone"
has "EN no wait for Ouvrix" "$en" "Waiting for a go-ahead from Ouvrix does not"
has "EN owners decide" "$en" "**The owners decide what is theirs.**"
has "EN Ouvrix is a supplier" "$en" "**Ouvrix is a supplier.**"
has "EN changes by pull request" "$en" "arrives as a pull"
has "FR mandate heading" "$fr" "## Le mandat du principal"
has "FR decides reversible calls" "$fr" "Il décide chaque geste qu'on peut"
has "FR owners decide" "$fr" "**Les propriétaires décident ce qui leur revient.**"
has "FR Ouvrix is a supplier" "$fr" "**Ouvrix est un fournisseur.**"
has "EN seat-pass duty" "$en" "manages the company's jobs, seats and stray sessions"
has "EN seat-pass in the table" "$en" "| Seat pass |"
has "FR seat-pass duty" "$fr" "Il gère les tâches, les sièges et les sessions égarées"
has "FR seat-pass in the table" "$fr" "| Passe des sièges |"
hasnt "keeper says lead, not captain" "$(cat "$kit_src/bin/keeper.sh")" "paused captain"
finish
