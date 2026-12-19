# SPEC — Simulateur GPS v2 : trajet complet vers destination, vitesse variable réaliste

> Demandes owner 19/12 (verbatim structuré). La vitesse moyenne est un OBJECTIF
> SUR L'ENSEMBLE du trajet, jamais une vitesse constante.

## 1. Configuration de l'itinéraire (écran de configuration)
| Paramètre | Valeurs | Notes |
|---|---|---|
| Destination | choix du point d'arrivée (recherche + tap carte) | arrivée = fin du trajet |
| Vitesse moyenne | km/h OU allure (min'sec"/km) OU **Auto** | conversion bidirectionnelle ; allure ⇔ km/h : v = 60/(min+sec/60) |
| Distance minimale | km (la simulation doit parcourir au moins cette distance avant d'atteindre la destination — si le trajet est plus court, allonger par boucles/détours jusqu'à la distance min) | |
| Type de déplacement | À pied / En voiture | |
| Type d'itinéraire | Routes uniquement / Routes et chemins | filtre le graphe routier (highway=motorway…residential vs + tracks/paths/footways) |
| Vitesse min / max | bornes de variation | utilisées par le générateur de bruit ; cohérence imposée avec la moyenne (min ≤ moy ≤ max) |

## 2. Vitesse variable (cœur du simulateur)
- La moyenne demandée = moyenne sur le TRAJET ENTIER. Le simulateur anticipe :
  contrôleur d'écart (type proportionnel) qui compare distance-parcourue /
  temps-écoulé à la cible et décale doucement la vitesse de base pour converger
  vers la moyenne demandée (si on est « en retard » sur la moyenne, la base
  remonte légèrement, et inversement).
- **À pied** : bruit lent et borné entre vitesse min et max (processus à
  correlation ~30-90 s, amplitude réglée par les bornes) ; variations
  naturelles : micro-ralentissements, légères accélérations ; JAMAIS de
  constant. La convergence vers la moyenne est lissée (fenêtre glissante).
- **En voiture** : la vitesse suit la **limitation de la portion courante**
  (OSM maxspeed si disponible ; défauts réalistes sinon : ville 50, route 80,
  autoroute 130) avec variations aléatoires ±5-15 % AUTOUR de la limitation,
  bornées par min/max utilisateur ; transitions douces aux changements de
  portion (accélération/freinage plausibles, pas de téléportation de vitesse) ;
  ajustement continu pour converger vers la moyenne demandée.

## 3. Mode Auto
- **Voiture** : aucune moyenne demandée — le simulateur suit les limitations
  avec légères variations ; la moyenne émergente est celle du profil routier.
- **À pied** : demander le sous-mode : Marche lente / Marche normale /
  Marche rapide / Course → moyennes et plages prédéfinies cohérentes
  (indicatif : lente ~3 km/h [2-4], normale ~5 km/h [4-6,5], rapide ~6,5 km/h
  [5,5-8], course ~11 km/h [8-15]) — valeurs ajustables dans le code, la spec
  fixe le PRINCIPE (auto = plage prédéfinie cohérente avec le sous-mode).

## 4. Trajet & itinéraire
- Routage réel vers la destination (graphe OSM hors ligne déjà embarqué pour
  les cartes — utiliser le même graphe que l'affichage) ; respecter le filtre
  routes/chemins ; si distance réelle < distance minimale : étendre par
  boucles supplémentaires (tourner en boucle vers des rues voisines) jusqu'à
  couvrir la distance min, puis rejoindre la destination.
- La simulation publie la position le long du polyline à dt fixe (ex. 1 s),
  vitesse instantanée = base(controller) + bruit(mode), intégrée sur la
  géométrie (avance = v·dt le long de l'arc courant).

## 5. Critères d'acceptation
1. Trajet complet destination choisie, avec distance min respectée.
2. Vitesse JAMAIS constante ; variations dans [min,max] ; réalistes par mode.
3. |moyenne finale − moyenne demandée| ≤ ~5 % sur le trajet.
4. Auto voiture : suit les limitations ± variations ; Auto pied : sous-mode demandé.
5. Type d'itinéraire respecté (pas de chemins en « routes uniquement »).
6. Marche : affichage allure en plus de km/h.
