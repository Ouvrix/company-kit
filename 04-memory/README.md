# Memory

Facts the agents keep, one topic per file. Each fact carries its source, the date it was learned
and a review date, as `- <fact> (source: <where>, <date>; review: <date>)`. A replaced fact is
marked `superseded <date>`, never deleted. Rules are not memory: a rule is added by a merged pull
request to a role or job file.

Agents write only to their own file in `_inbox/`. The rest of this folder changes through the
nightly memory pass, which is not installed until it passes its proof test; until then, the lead
folds inbox notes into topic files by pull request.
