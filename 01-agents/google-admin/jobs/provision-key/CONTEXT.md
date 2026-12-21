---
key: provision-key
name: "Provision key: make one named Google API key, restricted to one API, and store it in 1Password"
owner: google-admin
objective: "A Google API key someone asked for exists, restricted to one API, and is stored in 1Password"
used_by: "the lead"
enabled: true
trigger: "on demand: a skill or a person asks for a Google key; the lead runs bin/run-job.sh provision-key with the ask on its work-list item"
schedule: ""
check: ""
class: routine
max_turns: 25
timeout: "15m"
report_to: "a comment on the work-list item that asked for the key"
proof: "keys asked for and not yet readable: 1 at the start when the asked-for 1Password item is missing, 0 at the end when it exists"
fail_when: "the asked-for 1Password item is not readable at the end, or any key string appeared in the run's output"
---
**Stage contract.**

- **Schedule:** on demand (`schedule:` empty, so no timer).
- **Reads:** the work-list item that asks for the key, `01-agents/google-admin/CONTEXT.md`.
- **Does:** makes one Google API key restricted to the one API asked for, stores it in 1Password
  under the title asked for, and checks the skill that needs it can read it.
- **Writes:** one 1Password API Credential item, one comment on the asking item, one result line.

Paths: `bin/...` are in the kit folder, the run's working folder; a path that starts with `kit/` or a numbered folder is from the company repo's top folder.

Provision run: a skill that needs a Google key gets it from an agent, never from a person pasting it.

## Steps

1. Read the asking item. It names two things: the **1Password title** and the **API** as a service
   name. If either is missing, comment asking for it and stop. Gemini needs no key from this job:
   it runs on Vertex AI with the `image-studio` service account that google-connect `setup` makes
   (billed through Cloud Billing, no AI Studio prepay). An AI Studio key
   (`generativelanguage.googleapis.com`) is made only when the ask names it.
   One key per title, one API per key: if the ask is for a key on two APIs, make two keys.
2. Run `bash 01-agents/google-admin/google-keys.sh check`. On `OK`, go on. On exit 3, Google is
   not connected yet: run `.claude/skills/google-connect/SKILL.md` (it sends the super admin one
   consent link, then makes the service account and its key itself), then run `check` again. While
   the click is outstanding, label the item blocked with the one sentence "Waiting for <name> to
   click the Google link", write the result line as `fail`, and stop.
3. Run `bash 01-agents/google-admin/google-keys.sh create "<title>" <service>`. It enables the API
   and the API Keys API, makes the key restricted to that one API, stores it as an API Credential
   with the key in the field `credential`, reads the item back, and prints one `made:` line.
   - Exit 2 with "already in 1Password": the key exists. If the ask is a rotation, run
     `google-keys.sh rotate "<title>"` instead; otherwise comment that it exists and go to step 5.
   - "could not enable": the API may need its terms accepted, or billing. Comment with Google's
     error line and the API's page `https://console.cloud.google.com/apis/library/<service>`, for
     a person in one sentence. Write `fail` and stop.
4. Never print, echo, paste or log a key string. The script keeps it out of its output; do not
   read the 1Password item yourself.
5. Prove the key is usable by the skill that asked, through that skill's own check. For the image
   skill: `python3 -I .claude/skills/image-studio/image_studio.py check` prints `OK`. A Gemini key
   on an unpaid project fails at the first image call, not at the check: if the skill's first real
   call answers HTTP 402 or 429 with a billing message, the Gemini paid tier is not on: send the
   person the one link and sentence in the google-connect skill, "What Google keeps for a person".
6. Comment on the asking item, in 120 words or fewer: the title, the key id and API from the
   `made:` line, the check's result, and the next step.
7. Write the result line to `<run-state>/logs/provision-key.result`:
   `<UTC> provision-key proof_before=1 proof_after=0|1 pass|fail <title>`.

Limits: the two in `kit/JOBS.md`. Make only the key asked for; delete a key only through `rotate`.
