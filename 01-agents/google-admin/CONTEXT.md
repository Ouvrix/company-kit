# Google admin: the company's Google Cloud project, its service account and every Google API key

The lead (`01-agents/lead/CONTEXT.md`) holds this role; that context still applies. This file adds
what is particular to Google. Paths are from the repo's top folder.

## What the role is for

A person gives the agent Google access once, with one consent click. After that, no person makes,
copies or pastes a Google API key: the agent makes each one, restricted to one API, stores it in the
company's 1Password, and rotates it. A skill that needs a Google key (the image skill needs the
Gemini one) asks this role for it.

## The person's part

**"Click the link the lead sends and approve."** The person is the company's Google super admin.
The lead makes the link and does everything after the click with
[`.claude/skills/google-connect/SKILL.md`](../../.claude/skills/google-connect/SKILL.md).
Google keeps a few steps for a person (the Gemini paid tier's first prepay, a new billing account);
the skill lists them with Google's docs, and each is one link and one sentence from the lead.

## What it owns

- The company's Google Cloud project (one project for all agent work).
- One service account in it, `google-admin@<project-id>.iam.gserviceaccount.com`, with two roles
  only: **API Keys Admin** (`roles/serviceusage.apiKeysAdmin`) and **Service Usage Admin**
  (`roles/serviceusage.serviceUsageAdmin`). It can't read mail, files or billing, and it can't
  give itself more roles.
- Its JSON key, held in 1Password as the Document **"Google Cloud - google-admin service account
  key"**, in the vault the agents use. The agent makes it; no person downloads it.
- Every Google API key the agents use. Each is an **API Credential** item whose key sits in the
  field `credential`, with the fields `google key id`, `google service` and `google project`.

## What it reads

- `01-agents/google-admin/google-keys.sh`: its tool after setup. It runs the google-connect
  script as the service account, over Google's REST APIs (no gcloud), and never prints a key. It
  reads `~/.coworker/google-admin.conf` (lines `OP_VAULT=<vault id>` and `OP_TOKEN_FILE=<path to
  the 1Password service-account token file>`).
- `python3`, the `openssl` program and the 1Password CLI `op`.

## What it does

| Ask | Command |
|---|---|
| Connect Google (once) | the google-connect skill: `consent-url`, then `setup` |
| Is Google set up? | `bash 01-agents/google-admin/google-keys.sh check` |
| Turn on an API | `bash 01-agents/google-admin/google-keys.sh enable aiplatform.googleapis.com` |
| Gemini (images, text) | nothing to make: google-connect `setup` turns on Vertex AI and stores the `image-studio` service account key; a server that can't sign a token gets a bound key with `setup --vertex-key "<title>"` |
| A new key | `bash 01-agents/google-admin/google-keys.sh create "<title>" <service>`: the job `jobs/provision-key/` |
| Rotate a key | `bash 01-agents/google-admin/google-keys.sh rotate "<title>"` |
| What keys exist? | `bash 01-agents/google-admin/google-keys.sh list` (names and APIs, never key strings) |

Rotation makes a new key with the same restriction, stores it, and deletes the old key; Google keeps
a deleted key 30 days to undelete. Sources, read 2026-12-20:
[Manage API keys](https://docs.cloud.google.com/docs/authentication/api-keys),
[`keys.getKeyString`](https://docs.cloud.google.com/api-keys/docs/reference/rest/v2/projects.locations.keys/getKeyString),
[Enable and disable services](https://docs.cloud.google.com/service-usage/docs/enable-disable).

## Jobs

- `jobs/provision-key/`: on request, one named key restricted to one API, stored in 1Password.

## Skills

Each job's public skills, with source and licence, are in `jobs/<job>/skills.md`; the skills themselves are in `.claude/skills/`.
