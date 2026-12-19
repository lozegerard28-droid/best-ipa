# TASK — Retrait complet du Moteur APK (QEMU/invité) — produit pivot 19/12

> Décision owner : le moteur QEMU est ABANDONNÉ. Le disque invité / D7 /
> Tigris ne servent plus (l'owner va SUPPRIMER son compte Tigris).
> Le focus produit = **Translation layer** (améliorations dans un SECOND temps)
> + pas HealthKit (maintenant). **B travaille sur tout ça.**

## À retirer de l'app (B — checklist)
1. Boutons/écrans « Moteur APK » / « Engine » : tuile, RuntimeChoice/picker,
   AndroidEngineScreen, ModernAndroidView (partie moteur), moteur dans
   l'import APK (le picker ne doit PLUS proposer « Moteur APK » ; le TL reste
   le chemin unique — R4c inchangé pour le TL).
2. `AndroidQEMUEngine`, `GuestImage`, `GuestManifest`, serial tailer,
   milestones, bouton Arrêter moteur, `ensureGuestDisk`, manifeste par défaut
   (`notes.guestManifestURL`, `NotesGuestManifestURL`).
3. Bibliothèques embarquées : libqemu-aarch64-softmmu, vmlinuz-virt, edk2,
   pc-bios, android-system du MOTEUR (⚠️ NE PAS retirer android-system/java
   runtime du TL s'il sert la translation layer — distinguer les 2).
4. Garde CI : marqueurs moteur (`AndroidQEMUEngine`, libqemu…) à INVERSER
   (vérifier ABSENCE), garde TL conservée.
5. **Garder** : TL complète (husk 3.4), JIT helper (le TL en dépend),
   appairage, GPS, HealthKit (nouveau), Prism (IPAs/DDI), Réglages version.

## Infrastructure (A — séquencé)
1. ✅ FAIT : worker `/guest/*` — repli GitHub 302 si le proxy Tigris échoue
   (les vieilles versions installées restent fonctionnelles même après la
   suppression du compte Tigris).
2. APRÈS la sortie du build sans moteur : retirer les routes `/guest/*`,
   `guest/manifest.json` du site, les secrets TIG_AK/TIG_SK des Pages,
   et les mentions « Moteur APK » des descriptions apps.json/portail.
3. Compte Tigris : suppression par l'owner quand il veut APRÈS le déploiement
   du build sans moteur (aucune urgence : le repli GitHub couvre).

## D7 : fermé par décision produit (19/12) — l'hébergement du disque n'a plus
de raison d'être. Historique conservé (LOG) ; aucune action restante.
