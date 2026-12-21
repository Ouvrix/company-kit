---
name: google-connect
description: Connect the company's Google Cloud to its lead agent with one consent click by a Google super admin, then make the project, billing link, APIs, the google-admin service account, Gemini on Vertex AI (the image-studio service account and its key, no prepay) and every restricted API key over Google's REST APIs, with no gcloud and no console steps for a person. Load when a skill or job needs a Google API key, when google-keys.sh exits 3, or when a company is onboarded onto Google.
---

# Google connect: one click by a person, the rest by the agent

Ouvrix, 2026-12-20: a person gives an agent configuration access once, with one sign-in or one
consent click, and the agent does the rest. This skill is that for Google Cloud. The person's whole
part is one sentence: **"Click the link I send and approve."**

The tool is `google_connect.py` beside this file: Python standard library, the `openssl` program
(it signs the service account's token request) and the 1Password CLI `op`. It never prints a
token, a key or a secret. Paths are from the repo's top folder.

## Before the link: settings, once per machine

`~/.coworker/google-admin.conf`, mode 600, with `OP_VAULT=<the agents' vault id>` and
`OP_TOKEN_FILE=<the 1Password service-account token file>`. Every 1Password write goes through the
script, which reads the token from that file.

## The OAuth client

The link needs an OAuth client of type **Desktop app**. Store it with
`python3 -I .claude/skills/google-connect/google_connect.py set-client < client.json`.

- **The company has its own Google Cloud project with a Desktop client:** use it, with its consent
  screen set to **Internal**. Only the company's own accounts can approve it, and its grants last
  ([Manage app audience](https://support.google.com/cloud/answer/15549945)).
- **Otherwise, Ouvrix's client**, which Ouvrix gives the lead at onboarding. Google lets an **External** app be
  approved by "any user with a Google Account", so another company's super admin can click it
  (same page). Three limits apply:
  - While the app is in **Testing**, grants "expire seven days from the time of consent" and only
    listed test users can approve. The script warns when it sees this. Run setup the same day.
  - An unverified app that asks for sensitive scopes shows Google's unverified-app screen and
    counts against a cap of 100 users ([Unverified apps](https://support.google.com/cloud/answer/7454865)).
  - The company's Workspace admin can block third-party apps in **API controls**
    ([Control which apps access Workspace data](https://knowledge.workspace.google.com/admin/apps/control-which-apps-access-google-workspace-data)).
    If the click ends in "blocked by your admin", the person who clicked is that admin; the lead
    names the app to trust in the same message.
- Creating an OAuth client for Google sign-in has no public API, so an agent can't make one
  ([Workforce OAuth clients](https://docs.cloud.google.com/iam/docs/workforce-manage-oauth-app):
  the only OAuth-client API is for Workforce Identity Federation). That is why the client comes
  ready-made from Ouvrix or the company.

## The click

```bash
G=.claude/skills/google-connect/google_connect.py
python3 -I $G consent-url --login-hint <super-admin@company.com> --hd <company.com>   # prints the link
python3 -I $G listen          # when the person clicks on this machine: waits on 127.0.0.1:8765
python3 -I $G finish '<the address the browser ended on>'   # when they click on another machine
```

Send the link with one sentence: "Click this link, sign in as the Google super admin, and
approve." On another machine the browser ends on a `127.0.0.1:8765` page that doesn't load; ask
them to paste that page's address back, and run `finish` with it.

The link asks for Google Cloud (`cloud-platform`) plus Workspace admin (users, groups, domains,
org units, admin roles, group settings). Add `--cloud-only` when the lead won't administer
Workspace users and groups. The person who clicks must be a Workspace super admin, so the agent
can grant the roles below.

## Setup: everything else, by the agent

```bash
python3 -I $G setup --project <id or number> [--create] --budget 20
```

Gemini runs on **Vertex AI** by default, so the image skill and any other Gemini use work as soon as
setup ends. Vertex bills through the project's Cloud Billing account after use, with no prepay (see
"Gemini on Vertex AI" below). Two options:

- `--vertex-key "Google Vertex AI API key - <Company> <use>"`: an API key bound to `image-studio`,
  for a server that can't sign a service-account token, such as a Cloudflare Worker.
- `--key "Google Gemini API key - <Company> design=generativelanguage.googleapis.com"`: an AI Studio
  key. Optional, and it needs AI Studio's prepay before it answers.
- `--no-vertex` skips the Vertex steps.

Each step is checked first and done only if needed, so setup can run again safely. It prints one
line per step, then `RESULT done` or `RESULT not done: <steps>`.

| Step | REST call | What the person who clicked needs |
|---|---|---|
| Find the project, or make it with `--create` under the company's organization | Cloud Resource Manager `projects.get`, `projects.create` | Project Creator, which every user in the domain gets when the organization is made |
| Turn on the APIs the agent uses | Service Usage `services:batchEnable` | Project Owner or Editor |
| Check billing; link the company's billing account when there is one open account, or the one `--billing-account` names | Cloud Billing `getBillingInfo`, `updateBillingInfo` | "ownership privileges for both the project and the billing account" ([updateBillingInfo](https://docs.cloud.google.com/billing/docs/reference/rest/v1/projects/updateBillingInfo)) |
| A monthly budget alert at 50, 90 and 100% (`--budget`) | Billing Budgets `budgets.create` | Billing Account Administrator |
| Service account `google-admin`, with API Keys Admin and Service Usage Admin only | IAM `serviceAccounts.create`; Resource Manager `setIamPolicy` | Project Owner |
| Lift `iam.disableServiceAccountKeyCreation` (and its managed twin) **on this project only** when it is enforced | Org Policy v2 `projects.policies.create` or `patch` | Organization Policy Administrator. On a 403 the agent grants it to the person at the organization with `organizations.setIamPolicy`, retries, and removes it again once the key exists |
| The service account's JSON key, into 1Password as the Document **"Google Cloud - google-admin service account key"** | IAM `serviceAccounts.keys.create` | Project Owner |
| Vertex AI: turn on `aiplatform.googleapis.com`; service account `image-studio` with **Vertex AI User** (`roles/aiplatform.user`) only; its JSON key into 1Password as **"Google Cloud - image-studio service account key"** | Service Usage, IAM, Resource Manager as above | Project Owner |
| Each `--vertex-key`: lift `iam.managed.disableServiceAccountApiKeyCreation` on this project only; give google-admin Service Account API Key Binding Admin on `image-studio` alone; google-admin makes a key bound to `image-studio`, restricted to `aiplatform.googleapis.com` | Org Policy v2; IAM `serviceAccounts.setIamPolicy`; API Keys `keys.create` with `serviceAccountEmail` | Organization Policy Administrator, as for the key policy |
| Each `--key`: an API key restricted to one API, into 1Password as an API Credential (key in field `credential`) | API Keys `keys.create`, `getKeyString` (as the service account) | Nothing more |
| End the person's grant | `oauth2.googleapis.com/revoke` | Nothing |

Notes on the steps:

- **The key policy.** Google turns it on by default for every organization made on or after 3 May
  2024. Only `roles/orgpolicy.policyAdmin` can lift it, and that role is granted only at the
  organization ([Restricting service accounts](https://docs.cloud.google.com/resource-manager/docs/organization-policy/restricting-service-accounts),
  [Org Policy roles](https://docs.cloud.google.com/iam/docs/roles-permissions/orgpolicy)). The
  super admin who made the organization holds Organization Administrator, which can grant it, and
  "as a super admin, you can grant the Organization Administrator role"
  ([Super admin best practices](https://docs.cloud.google.com/resource-manager/docs/super-admin-best-practices)).
  A later super admin who holds neither gets a 403 the agent can't get past; the lead then says so
  and asks that person to grant themself Organization Administrator, or asks the one who made the
  organization to click instead. A lifted policy takes up to about 15 minutes to apply; setup
  retries the key for `--wait-minutes` (default 20).
- **The grant.** Setup revokes it at the end, because the service account does all later work.
  Revoking "removes all OAuth 2.0 scopes previously granted"
  ([OAuth for web server apps](https://developers.google.com/identity/protocols/oauth2/web-server)).
  It keeps it with `--keep-grant` when the lead also administers Workspace with it, and whenever a
  step is not done, so a rerun needs no new click. Say which in the report.
- **APIs on Ouvrix's project.** With Ouvrix's client, Google counts the person's API calls against
  Ouvrix's project, so the APIs setup calls are already on there.

## Gemini on Vertex AI

Checked against Google's docs on 2026-12-20. Google's docs now also call Vertex AI the "Gemini
Enterprise Agent Platform"; the API host is still `aiplatform.googleapis.com`.

- **No prepay.** Vertex is Google Cloud pay-as-you-go: "you only pay for the services you use", and
  "you're charged only for requests that return a 200 response code"
  ([Vertex AI pricing](https://cloud.google.com/vertex-ai/generative-ai/pricing)). The charge lands
  on the project's Cloud Billing account. AI Studio's Prepay is a separate Gemini API product
  ([AI Studio billing](https://aistudio.google.com/docs/billing)).
- **Models.** `gemini-nano-banana-3` "serves exclusively on the `global` endpoint"; its 1K image is
  1,120 output tokens at US$30 per million, about **US$0.034**. `gemini-3.1-flash-image` is about
  US$0.067 and `gemini-3-pro-image` about US$0.134 per 1K image
  ([Nano Banana 3](https://docs.cloud.google.com/gemini/platform/models/gemini/nano-banana-3),
  [Model Garden pricing](https://cloud.google.com/model-garden/pricing)).
- **The call.** `POST https://aiplatform.googleapis.com/v1/projects/<project>/locations/global/publishers/google/models/<model>:generateContent`,
  body `contents` and `generationConfig` (`responseModalities`, `imageConfig.aspectRatio`,
  `imageConfig.imageSize`); the image is `candidates[].content.parts[].inlineData`
  ([Generate images with Gemini](https://docs.cloud.google.com/vertex-ai/generative-ai/docs/multimodal/image-generation)).
- **Bound API keys.** Vertex accepts an API key bound to a service account. Google enforces
  `iam.managed.disableServiceAccountApiKeyCreation` by default, and binding needs
  `iam.serviceAccountApiKeyBindings.create` on the service account
  ([Vertex AI API keys](https://docs.cloud.google.com/vertex-ai/generative-ai/docs/start/api-keys)).
  Express mode is for `@gmail.com` accounts only, so a Workspace company uses a bound key.
- **Canada.** The Gemini API lists Canada among its available countries
  ([Available regions](https://aistudio.google.com/docs/available-regions)). An AI Studio "Can't set up
  prepay" comes from the billing account's currency or type, which can't be changed after creation
  (AI Studio billing, FAQ). Vertex doesn't depend on it.

## After setup

The Google admin role uses `01-agents/google-admin/google-keys.sh` (`check`, `enable`, `create`,
`rotate`, `list`). It runs this script as the service account, with the key read from 1Password.

## What Google keeps for a person

| Step | Why an agent can't | Source |
|---|---|---|
| AI Studio Gemini API paid tier (optional) | Not needed: Gemini runs on Vertex AI. Only an AI Studio key (`--key ...=generativelanguage.googleapis.com`) needs AI Studio's prepay, which has no API. Without it that key answers HTTP 402 "Your prepayment credits are depleted" | [AI Studio billing](https://aistudio.google.com/docs/billing) |
| A new billing account | `billingAccounts.create` only makes subaccounts under a reseller parent; a self-serve account is made "online" by a person with a card | [billingAccounts.create](https://docs.cloud.google.com/billing/docs/reference/rest/v1/billingAccounts/create) |
| An OAuth client for sign-in | No public API (above) | [Workforce OAuth clients](https://docs.cloud.google.com/iam/docs/workforce-manage-oauth-app) |
| Terms of service for some APIs | Google's docs don't settle it; when `enable` stops on terms, the lead sends the API's console page | [Enable services](https://docs.cloud.google.com/service-usage/docs/enable-disable) |

Each of these is one link and one sentence from the lead, never a list of console steps. A Gemini
call that answers HTTP 402 about prepay is on the AI Studio route: move it to Vertex AI instead of
asking anyone to buy the prepay.

## Prove it

`python3 -I $G check` prints `OK: signed in as google-admin@…`. Then the skill that asked for the
key runs its own check and one real call (the image skill: `image_studio.py check`, then one
generated image on Vertex AI). Say "works" only
after that call succeeds.
