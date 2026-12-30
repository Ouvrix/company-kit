# Memory

Facts the agents keep, one topic per file. Each fact carries its source, the date it was learned
and a review date, as `- <fact> (source: <where>; learned <date>; review: <date>)`. A replaced fact is
marked `superseded <date>`, never deleted. Rules are not memory: a rule is added by a merged pull
request to a role or job file.

Agents write only to their own file in `_inbox/`. The rest of this folder changes through the
nightly memory pass (`01-agents/lead/jobs/memory-pass/`), which is not installed until it passes its
proof test: one night's pull request accepted by a reviewer. Until then, the lead runs that job by
hand. People and preferences go to Honcho; exact company facts go into topic files here. Folded
notes move to `_inbox/archive/`.
