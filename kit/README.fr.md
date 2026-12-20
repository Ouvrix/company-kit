# La trousse client d'Ouvrix (bêta 2)

[English version](README.md)

Cette page s'adresse au directeur ou à la directrice de l'IA : la personne de votre entreprise qui
accepte le travail des collègues IA.

La trousse est un dossier dans le dépôt de votre propre entreprise. Elle fait tourner votre collègue
IA principal toute la journée sur un de vos ordinateurs toujours allumés, entouré d'une petite équipe
de tâches minutées. Tout tourne sur votre machine, votre compte Claude et vos propres outils de
travail. Ouvrix a construit la trousse et la soutient, et elle continue de tourner qu'Ouvrix soit là
ou non.

## Ce qui tourne, et quand

| Pièce | Ce qu'elle fait | Quand |
|---|---|---|
| Le principal | La session Claude de votre collègue IA principal, toujours ouverte sur la machine | en tout temps |
| Gardien | Rouvre la session du principal si elle se ferme | toutes les 20 secondes |
| Boucle du principal | Ferme du travail : lance des travailleurs, fait tester leur travail, livre ce qui est approuvé, vérifie chaque raison pour laquelle du travail attend. Dès qu'un travailleur fait rapport, il en lance un autre. Sans rien à faire, il travaille les objectifs de `goals.md` | jours de semaine, toutes les 20 minutes, de 8 h à 17 h 40 |
| Gestionnaire de projet | Vérifie que chaque élément en attente montre qui a été sollicité et quand, et que chaque élément a un responsable | jours de semaine, toutes les 2 heures, de 8 h à 18 h |
| AQ | Teste pour vrai le travail terminé avant qu'on vous demande de l'accepter | jours de semaine, de 9 h à 17 h, aux heures impaires |
| Médecin | Vérifie la machine : disque, principal, minuteries, liste de travail | toutes les 15 minutes |
| Rétro | Lit les résultats de la semaine, nomme les trois problèmes qui ont coûté le plus et propose un correctif pour chacun | une fois par semaine, quand une tâche échoue deux fois de suite, et quand une tâche n'a rien écrit depuis une semaine |

Chaque tâche lance d'abord une vérification simple qui ne coûte rien. Claude n'est appelé que si la
vérification trouve du travail. Si elle trouve le même travail que la dernière fois et que cette
exécution n'a rien changé, Claude n'est pas rappelé avant que le travail change ou qu'un jour passe.
Un plafond quotidien (`MAX_MODEL_RUNS_PER_DAY` dans `kit.conf`) limite le nombre d'appels à Claude
dans une journée : chaque exécution de tâche planifiée, chaque travailleur lancé par le principal
(au plus `MAX_WORKERS` à la fois) et la vérification quotidienne d'un travailleur par le médecin
comptent tous. Au plafond, `bin/workers.sh` ne lance aucun travailleur et note pourquoi. Un
travailleur qui tourne plus longtemps que `WORKER_TIMEOUT` (90 minutes par défaut) est arrêté, avec
une ligne dans `for-director.md`. Quand un
fournisseur vous donne une allocation quotidienne partagée (une limite de recherches, par exemple),
la tâche qui vous rapporte de l'argent (`MONEY_JOB`) y a droit en premier : les autres tâches de
cette allocation attendent qu'elle ait eu son tour ce jour-là. Un jour où elle est arrêtée ou non
planifiée, personne n'attend.

## Ce que vous faites

1. **Lisez votre liste.** Un seul fichier contient tout ce qui vous attend :
   `~/.coworker/for-director.md`. Vous pouvez aussi demander au principal : « Qu'est-ce qui
   m'attend? »
2. **Acceptez le travail terminé.** Quand l'AQ a testé un élément, vous recevez une ligne qui dit
   comment le vérifier en une minute. Si le travail est bon, fermez l'élément. Sinon, écrivez ce qui
   ne va pas sur l'élément : il retourne en haut de la liste de l'équipe.
3. **Approuvez les changements aux instructions.** La rétro propose chaque correctif comme une
   demande de fusion (pull request) dans votre dépôt. Rien ne change dans les instructions des
   collègues avant que vous ou le principal la fusionniez.
4. **Gardez les objectifs à jour.** `goals.md` contient ce que le principal travaille quand la liste
   est vide : faire croître les revenus, et amener chaque semaine un membre de plus du personnel à
   faire du vrai travail dans Claude.

Les collègues décident et agissent sur tout ce qu'ils peuvent défaire, et le rapportent sur
l'élément. Ils vous apportent l'argent, les signatures, tout ce qui ne peut pas être défait, et les
messages aux personnes hors de l'entreprise. Ils laissent les mots de passe et les jetons là où ils
sont rangés, et n'utilisent que les comptes que vous avez donnés à la machine.

## Votre travail reste dans vos outils

Les tâches lisent et écrivent votre liste de travail par une seule petite commande, `bin/worklist`.
Un adaptateur la relie à l'outil que vous utilisez déjà. Les tickets GitHub fonctionnent aujourd'hui.
LiteTracker, Trello et le Tableau Ouvrix ont chacun une spécification écrite dans
[`adapters/`](adapters/README.md).

## Arrêter une pièce

Chaque interrupteur est un petit fichier texte. Écrivez-y votre nom et la raison, pour que la
prochaine personne sache pourquoi. Supprimez le fichier pour remettre la pièce en marche.

| Pour arrêter | Faites ceci |
|---|---|
| Le principal | `echo "votre nom: raison" > ~/.coworker/keeper/off`, puis fermez la fenêtre du principal |
| Une tâche | `echo "votre nom: raison" > ~/.coworker/jobs/off-lead-loop` (ou `off-medic`, `off-pm-pass`, `off-qa-gate`, `off-retro`) |
| Toutes les tâches | `echo "votre nom: raison" > ~/.coworker/jobs/off` |

`~/.coworker` est le dossier d'état ; le vôtre est `STATE_DIR` dans `kit.conf`.

## Vérifier que tout va bien

Lancez `./doctor.sh` dans le dossier de la trousse. Il affiche une ligne par pièce, `ok` ou `FAIL`,
et dit quoi faire pour chaque échec. Une fois par jour, il lance aussi un vrai travailleur avec une
tâche d'une ligne, pour prouver que le principal peut confier du travail. Après tout redémarrage de
la machine, attendez deux minutes et relancez-le : le principal et chaque minuterie doivent revenir
sans que personne ne touche à la machine.

## Tout retirer

1. Lancez `bin/install-timers.sh --remove`. Cela retire chaque minuterie et le gardien.
2. Fermez la session du principal : `tmux attach -t <votre-identifiant>-lead`, puis tapez `/exit`.
3. Supprimez le dossier d'état (`~/.coworker`) et, si vous voulez, le dossier de la trousse dans
   votre dépôt.

Votre liste de travail, votre dépôt et votre compte Claude restent intacts.

## Où sont les choses

| Chemin | Ce que c'est |
|---|---|
| `kit.conf` | chaque fait sur cette machine et cette entreprise ; aucun mot de passe |
| `goals.md` | les objectifs permanents |
| [`JOBS.md`](JOBS.md) | comment une tâche s'écrit et s'exécute (en anglais). Chaque tâche est `01-agents/<rôle>/jobs/<clé>/CONTEXT.md` dans le dépôt de l'entreprise |
| [`INSTALL.md`](INSTALL.md) | comment le collègue installe la trousse (en anglais) |
| [`closing-worker.md`](closing-worker.md) | la consigne que le principal donne à chaque travailleur (en anglais) |
| `~/.coworker/workers/` | chaque travailleur lancé par le principal : son fichier PID et son journal. `bin/workers.sh list` montre ceux qui tournent encore |
| `~/.coworker/jobs/results.log` | une ligne par exécution de tâche : ce qui s'est passé |
| `~/.coworker/for-director.md` | ce qui vous attend |
