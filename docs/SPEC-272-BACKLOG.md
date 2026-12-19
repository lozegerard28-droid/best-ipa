# Backlog 2.7.2 — demandes owner du 19/12 soir (état device : ANDROID BOOTE, 72 % surcouches)

> Source : retours owner après 2.7.1. Contexte device : disque téléchargé,
> moteur lancé, Android en première config (72 % = « chargement des surcouches
> système », jalon idmap2d de la séquence androidMilestones ✓). TL validé (QHM).

## P1 — CRASH à la fin du téléchargement du disque (owner, reproductible 1/1)
- Symptôme : crash à la FIN du téléchargement 2,06 Go ; à la relance, le disque
  est présent et valide, le lancement moteur fonctionne.
- Indices : la corruption est donc probablement DANS l'étape post-download
  (vérification SHA / déplacement atomique / rafraîchissement UI), pas dans le
  transfert. Suspects classiques : mutation @Published hors thread principal
  dans le callback de fin, `try!`/force-unwrap sur l'étape SHA (2 Go lus en
  boucle), ou suppression du fichier temporaire en cours d'usage.
- Checklist de correction (B, AndroidQEMUEngine/GuestImage) :
  1. Tout callback de fin → hop to main avant toute mutation @Published ;
  2. Vérification SHA en tâche de fond avec lecture par chunks + aucun
     force-cast ; erreurs → état `.failed(msg)` affichable, jamais de crash ;
  3. Déplacement atomique du fichier (replaceItemAt ou rename) avec retour
     lisible si échec ;
  4. Ajouter un test CI léger : la fonction de finalisation avec un fichier
     tronqué ne doit PAS crasher (retour d'erreur).

## F2 — Gestion du moteur depuis Réglages (section Android)
- Nouvelle section « Android » dans Réglages :
  - statut du disque invité (installé X Go / SHA vérifié / absent),
  - boutons : **Télécharger**, **Supprimer** (avec confirmation), **Re-télécharger**,
  - statut moteur (détection des libs embarquées), statut JIT, statut TL,
  - taille occupée totale (disque + snapshot + traces série).
- Réutiliser AndroidQEMUEngine.ensureGuestDisk pour le (re-)téléchargement avec
  progression %/Mo (déjà existant en 2.7.1) ; suppression = fichiers du
  dossier NotesAndroid + marqueurs propres.

## F3 — Version : auto-à-jour et TOUT EN BAS des Réglages
- Le libellé de version dans Réglages doit toujours refléter
  CFBundleShortVersionString/CFBundleVersion (lu dynamiquement, jamais écrit en dur)
  et être déplacé **tout en bas** de la liste Réglages (pas au milieu).

## F4 — Téléchargements unifiés (évaluation « Prism »)
- Recherche faite (19/12) : aucun projet « Prism » n'est une techno de
  téléchargement iOS (prismplural = app plural-tracking ; Luminoid/Prism =
  caméra SPM ; aheze/Prism = rendu 3D ; Prism Launcher = launcher Minecraft).
- Le pattern éprouvé le plus proche (Prism Launcher) : **miroirs multiples en
  cascade + SHA-256 systématique + reprise (resume data) + retries**.
- Décision proposée : un `DownloadEngine.swift` PARTAGÉ utilisé par TOUT
  (IPAs des sources, disque invité, snapshot, futurs assets) :
  URLSession downloadTask avec resumeData (reprise réseau), retries avec
  backoff, chaîne de miroirs (ex. notre domaine → GitHub), SHA-256 finale
  systématique, progression unifiée %/Mo, annulation propre.
- ⚠️ à clarifier avec l'owner : quel « Prism » exact ? (une ligne de réponse)

## F5 — Simulateur GPS v2 : spec complète
- Voir docs/SPEC-GPS-SIMULATOR-V2.md (spec structurée, exigeante, avec plan
  d'implémentation et critères d'acceptation).
