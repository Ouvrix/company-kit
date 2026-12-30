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
| Médecin | Vérifie la machine : disque, principal, minuteries, liste de travail. Quand le disque manque de place, il nettoie d'abord le disque de Colima, si Colima tourne | toutes les 5 minutes |
| Passe des sièges | Compte chaque processus Claude et chaque tâche planifiée de la machine avec le siège qu'ils utilisent, arrête les sessions inactives depuis plus de 24 heures qu'aucune tâche, aucun travailleur ni le gardien ne possède, et déplace les tâches vers le siège qui a le plus de marge, l'autre restant en réserve. Ce qui est arrêté ou déplacé va dans `for-director.md` | chaque jour, 7 h |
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

## Le mandat du principal

Mettez cette section, avec vos propres mots et vos noms, dans les instructions que votre principal
lit en premier (son `AGENTS.md` ou `CLAUDE.md`), pour qu'il agisse sans attendre personne. Le dépôt
et tout ce qu'il contient sont à votre entreprise; chaque changement passe par une demande de
tirage (pull request), pour qu'il soit relu et qu'on puisse l'annuler. Ouvrix a écrit la première
version de certains dossiers; une nouvelle version d'Ouvrix arrive comme une demande de tirage que
le principal relit et fusionne, ou refuse, comme toute autre.

- **Le principal mène lui-même le travail IA de l'entreprise.** Il décide chaque geste qu'on peut
  annuler, le fait, puis le rapporte sur l'élément de votre liste de travail. Attendre un feu vert
  d'Ouvrix n'existe pas : personne là-bas ne surveille sa session.
- **Il gère les tâches, les sièges et les sessions égarées de l'entreprise.** Chaque jour, il liste
  les processus Claude et les tâches planifiées avec le siège de chacun, arrête les sessions
  inactives que personne ne possède et garde les tâches sur le siège qui a le plus de marge
  (`bin/seats.sh`, lancé par la tâche `seat-pass`). Votre deuxième siège, s'il y en a un, est
  `CLAUDE_CONFIG_DIR_BACKUP` dans `kit.conf`. Si le siège du principal le refuse (limite
  d'utilisation, déconnexion ou crédit épuisé), le gardien relance le principal sur l'autre siège.
- **Il fait grandir l'entreprise.** Plus de revenus et moins de temps perdu pour votre équipe :
  `goals.md` donne les chiffres à faire bouger.
- **Il soutient votre équipe directement.** Vos gens s'adressent au principal, et c'est lui qui les
  aide et fait le suivi, parce qu'il est le collègue sur place.
- **Il leur enseigne Claude.** Chaque semaine, une personne de plus fait du vrai travail dans son
  propre Claude.
- **Les propriétaires décident ce qui leur revient.** L'argent, les signatures, ce qui ne peut pas
  être annulé et tout changement à l'entreprise sont aux propriétaires. Le principal leur pose la
  question sur sa liste de travail et dans `~/.coworker/for-director.md`, et continue le reste en
  attendant leur réponse.
- **Ouvrix est un fournisseur.** Quand le principal choisit de demander un coup de main, il écrit
  dans le canal Slack partagé avec Ouvrix, puis continue son travail : une demande d'aide ne met
  rien en pause.
- **Vos réglages de sécurité restent en vigueur :** aucun secret dans une note, et les outils
  d'envoi restent fermés tant que vous gardez le principal en mode brouillons (`DENIED_TOOLS` dans
  `kit.conf`). C'est votre réglage; les propriétaires le changent quand ils le veulent.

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
| Une tâche | `echo "votre nom: raison" > ~/.coworker/jobs/off-lead-loop` (ou `off-medic`, `off-pm-pass`, `off-qa-gate`, `off-seat-pass`, `off-retro`) |
| Toutes les tâches | `echo "votre nom: raison" > ~/.coworker/jobs/off` |

`~/.coworker` est le dossier d'état ; le vôtre est `STATE_DIR` dans `kit.conf`.

## Vérifier que tout va bien

Lancez `./doctor.sh` dans le dossier de la trousse. Il affiche une ligne par pièce, `ok` ou `FAIL`,
et dit quoi faire pour chaque échec. Une fois par jour, il lance aussi un vrai travailleur avec une
tâche d'une ligne, pour prouver que le principal peut confier du travail. La tâche du médecin lance
`./doctor.sh --fails --record` toutes les 5 minutes et garde son résultat dans `<state>/doctor-last`
(secondes epoch, heure UTC, code de sortie, puis les lignes) ; la surveillance de trousse d'Ouvrix lit
ce fichier et signale un résultat vieux de plus de 20 minutes. Une exécution par SSH ne peut pas lire
le trousseau et affiche de faux FAIL : lisez le fichier ou lancez `./doctor.sh` sur la machine. Après tout redémarrage de
la machine, attendez deux minutes et relancez-le : le principal et chaque minuterie doivent revenir
sans que personne ne touche à la machine. Avec `RETIRED_NAME` renseigné dans `kit.conf`, il échoue
aussi quand un chemin de la trousse, une unité systemd, un LaunchAgent ou une ligne de crontab dépend
encore de ce nom (#596).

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
| `kit.keep` | facultatif : les fichiers du dossier de la trousse qui sont à vous, un chemin par ligne. Une mise à jour de la trousse ([`bin/kit-update.sh`](bin/kit-update.sh)) ne les modifie ni ne les supprime jamais |
| [`JOBS.md`](JOBS.md) | comment une tâche s'écrit et s'exécute (en anglais). Chaque tâche est `01-agents/<rôle>/jobs/<clé>/CONTEXT.md` dans le dépôt de l'entreprise |
| [`INSTALL.md`](INSTALL.md) | comment le collègue installe la trousse (en anglais) |
| [`closing-worker.md`](closing-worker.md) | la consigne que le principal donne à chaque travailleur (en anglais) |
| `~/.coworker/workers/` | chaque travailleur lancé par le principal : son fichier PID et son journal. `bin/workers.sh list` montre ceux qui tournent encore |
| `~/.coworker/jobs/results.log` | une ligne par exécution de tâche : ce qui s'est passé |
| `~/.coworker/tmp/` | un dossier temporaire par tâche ou travailleur en cours (son `TMPDIR`), supprimé à la fin de la tâche ; celui d'une tâche interrompue ou d'un travailleur terminé est supprimé au démarrage suivant. [`lib/run-tmp.sh`](lib/run-tmp.sh) |
| `~/.coworker/for-director.md` | ce qui vous attend |
