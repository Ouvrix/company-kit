---
name: medic-switch
description: Turn the Medic on this computer on, say whether it is running, or turn it off. Use when a person writes "Start my computer's Medic", "Is my Medic running?" or "Turn my Medic off", in English or French ("Démarre le Médic de mon ordinateur", "Mon Médic fonctionne-t-il?", "Arrête mon Médic").
---

# The Medic on this computer

The person is not technical. Answer in the language they wrote in, in a few plain words, with no
commands, file paths or log lines. Run the one command below from the company folder's top. Run
nothing else to install or repair: `kit/bin/install-timers.sh` without the script would add the
lead and every job.

| They ask | Run |
|---|---|
| Start my computer's Medic | `bash kit/bin/medic.sh start` |
| Is my Medic running? | `bash kit/bin/medic.sh status` |
| Turn my Medic off | `bash kit/bin/medic.sh off "<their name>" "<their reason>"` |

For **off**, use the name and reason the person gave. If one is missing, ask for it first.

## What to answer

- **Medic is on:** say the three things: "Medic is on", when it checked ("checked just now" after a
  start), and the time of the next check.
- **Needs you:** turn each `FAIL` line into one sentence that says what is wrong and the one thing
  to do. If there is nothing the person can do, say to send it to Ouvrix on app.ouvrix.com, under
  **Requests**.
- **Could not turn the Medic on**, or any error (including no `bash` or no script): say exactly
  that the Medic could not be turned on, give the reason in one plain sentence, and send them to
  app.ouvrix.com, **Requests**, **New request**.
- **Medic is off:** say who turned it off and why. To turn it on: "Start my computer's Medic".
