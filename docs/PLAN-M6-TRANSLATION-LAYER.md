# Plan M6 — Translation Layer (2.7.0/264) — SPEC D'IMPLÉMENTATION

> Recherche : docs/RESEARCH-TRANSLATION-LAYER-M6.md (ordre permanent owner).
> Vendoré : branche `feat/m6-tl-vendor` @ `bf05165` — Dependencies/HuskTL/
> (translation-layer-next 126 fichiers + translation-layer 22 fichiers + docs
> 00/04 + NOTICE.md, GPL-2.0-or-later). Squelette Swift honnête :
> LiveContainerSwiftUI/StikKit/Services/AndroidTranslationLayerEngine.swift.

## Étapes (B sous bâton, ou A sur ordre)
1. **Build wiring** : compiler les sources C du TL dans la cible LiveContainerSwiftUI
   (exceptions du PBXFileSystemSynchronizedRootGroup ou cible dédiée + lib static).
   Reproduire les flags Husk (meson) : includes TL, -DHUSK_TL..., -fno-objc-arc pour les .c.
   Preuve : CI verte avec symboles TL dans le framework (marqueurs "husk-tl").
2. **JIT arena one-shot** : adapter husk-tl-xmem pour consommer la région externe
   (rx/rw + taille) accordée par le flux helper existant (2.5.11, prouvé 664 ms) —
   PAS de nouveau brk : sous-allocation interne uniquement (contrainte one-shot).
3. **Lancement APK via TL** : importer APK (T10 déjà là) → charger les .so arm64-v8a
   via le chargeur TL → interpréteur DEX + pont JNI → boucle d'affichage (ANGLE/MoltenVK
   déjà embarqués) → écran Metal (réutiliser la surface M4) + tactile/clavier.
4. **Picker** : runtimeRaw "translation layer" → TL ; Java-only/32-bit → Moteur APK
   avec message honnête (contraintes arm64-v8a, moteurs supportés).
5. **Garde CI** : marqueurs "husk-tl" dans le framework ; LICENSES.md à jour à la fusion.
6. **Version** : 2.7.0/264 à la première release TL (jamais de réutilisation).
