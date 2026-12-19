# SPEC — Pas HealthKit (Option 1) : auto pendant la marche + ajout manuel

> Décision owner 19/12 : **Option 1 — écriture directe Apple Santé via HealthKit**.
> PAS de Raccourcis, PAS de saisie manuelle dans Santé. Source = « Note's ».
> Recherche owner (validée, à conserver) : HKQuantityTypeIdentifierStepCount
> écrivable par une app tierce ; les échantillons n'ont PAS le drapeau « saisi
> par l'utilisateur » ; entitlement `com.apple.developer.healthkit` DÉJÀ dans
> entitlements.xml + NSHealthUpdateUsageDescription déjà dans l'Info.plist.
> ⚠️ Signature : SideStore peut retirer le droit healthkit (études citées par
> l'owner) ; Impactor le garde. Diagnostic : la page JIT-Less Mode Diagnose de
> Note's affiche les droits — y ajouter HealthKit si pas déjà listé.
> Priorité Santé : manuel > iPhone/Watch > apps ; conseiller à l'owner de
> monter « Note's » au-dessus de l'iPhone dans Santé › Pas › Sources si besoin.

## A. Écrivain partagé — `StikKit/Support/HealthStepsWriter.swift`
- `HKHealthStore` unique ; demande d'autorisation UNE fois :
  `HKQuantityType(.stepCount)` en écriture (+ option `.walkingSteadiness`? non,
  rester minimal : stepCount uniquement ; distanceWalkingRunning + workout
  optionnels si B les juge utiles, la spec minimale = pas).
- `func saveSteps(_ steps: Double, from: Date, to: Date) async throws` :
  `HKQuantitySample(type: .stepCount, quantity: HKQuantity(unit: .count()), start:, end:)`.
  La source est automatiquement l'app hôte (« Note's »).
- File d'attente sériée (un HKStore, écritures groupées `HKObjectQuery` non
  nécessaires) ; journal intégré (chaque bloc loggé : pas, fenêtre).

## B. Auto pendant la simulation de marche
- Pendant une route `travelMode == .walking` ACTIVE : accumuler la distance
  parcourue (delta de `distanceAlongRoute` à chaque sample — déjà disponible).
- Conversion : **≈ 1 330 pas/km** (pas moyen 0,75 m) ; cadence cohérente avec
  la vitesse simulée (ex. 5 km/h ≈ 110 pas/min ; formule : cadence = vitesse
  (m/s) / 0,75 m × 60).
- Émission par **petits blocs** : toutes les ~60-90 s de temps simulé,
  bloc = distance_delta × 1330 ± 10 % aléatoire ; fenêtre temporelle du bloc =
  l'intervalle réel simulé. Convergence : le bloc courant absorbe l'arrondi
  pour que le total fini corresponde au delta de distance exact.
- Fin de route : bloc final d'ajustement + journal du total.

## C. Ajout manuel (Outils) — exigences owner VERBATIM
1. Champ : quantité TOTALE de pas à ajouter (Outils › « Ajouter des pas »).
2. L'app calcule la DURÉE proportionnelle (cadence nominale ~110 pas/min,
   bornée 95-125 pas/min selon un léger aléa — plus de pas = opération plus
   longue).
3. Répartition PROGRESSIVE sur toute la durée — jamais en un seul bloc.
4. Blocs de taille ALÉATOIRE à chaque intervalle (8-15 % du total restant,
   dernier bloc = reste exact → total atteint PRÉCISÉMENT).
5. Intervalles légèrement variables (45-120 s, jitter ±20 %).
- Progression affichée (pas ajoutés / total, bloc courant) + bouton Annuler
  (arrête proprement, garde ce qui est déjà écrit, journal du partiel).
- **Indépendant du simulateur GPS** (task autonome, survit à l'écran Outils).
- fenêtres horaires rétrodatées ? NON : blocs horodatés de façon contiguë
  se terminant « maintenant » (naturel dans Santé).

## D. Vérifications A (à la sortie du build)
- entitlement healthkit PRÉSENT dans le binaire signé de l'IPA (grep signature)
- NSHealthUpdateUsageDescription dans la plist de l'IPA
- marqueurs du writer dans le framework + test device owner (Santé › Sources)

## E. Rappels honnêtes (issus de la recherche owner)
- Pas affichés dans Santé/Fitness + apps lisant HealthKit ; ne trompe NI
  CMPedometer NI l'Apple Watch (impossible sans jailbreak).
- Si assis, l'iPhone ne compte pas : les pas Note's comblent le total.
