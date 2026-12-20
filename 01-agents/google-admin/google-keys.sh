#!/bin/bash
# google-keys.sh: the Google admin role's one tool, kept under this name so jobs and skills that call
# it keep working. It runs the google-connect skill's script, which signs in as the role's service
# account (its key read from 1Password), calls Google's REST APIs (no gcloud), and never prints a key.
#
#   google-keys.sh check                              can it sign in? what is enabled?
#   google-keys.sh enable <service>                   e.g. aiplatform.googleapis.com
#   google-keys.sh create "<1Password title>" <service> [<display name>]
#   google-keys.sh rotate "<1Password title>"         new key, same restriction; old key deleted
#   google-keys.sh list                               keys in the project (names and APIs only)
#
# Settings: ~/.coworker/google-admin.conf (OP_VAULT, OP_TOKEN_FILE). Exit 3: the one-time connect is
# not done; the lead runs .claude/skills/google-connect/SKILL.md, which needs one consent click.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
case ${1:-} in '' | -h | --help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac
case $1 in check | enable | create | rotate | list) ;; *) echo "google-keys: unknown command $1" >&2; exit 2 ;; esac
exec python3 -I "$here/../../.claude/skills/google-connect/google_connect.py" "$@"
