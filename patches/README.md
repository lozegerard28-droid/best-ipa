# Correctifs Note's sur le runtime Husk 3.4

`husk-tl-3.4-notes.patch` s'applique (via `git apply --directory=LiveContainerSwiftUI/StikKit/TL`)
sur les sources extraites du tarball Husk 3.4 (sha256 `d7b0be3a…cab98efc4`) dans le workflow
`Build Note's IPA`, après leur copie dans `LiveContainerSwiftUI/StikKit/TL/`.

Contenu (GPL-2.0-or-later, comme Husk ; sources modifiées distribuées ici pour Note's) :

1. `translation-layer-next/husk-tl-dvm-graphics.c` — rendu du texte des apps Java :
   - polices variables : axes `wght` **et** `ital` (Roboto-Regular.ttf de Husk a les deux) ;
     avant, l'italique était perdue et les graisses figées ;
   - police sans gras : gras synthétique par contour (`synth_bold`, comme Skia) ;
   - `txBreak` : retour à la ligne calculé avec le même `letterSpacing` (kerning) que `make_line` ;
   - marqueur CI `notes.tl.text.v2`.
2. `translation-layer-next/husk-tl-bionic-io.c` — `readdir_r` et `readdir64_r` manquants
   (reprise de la PR amont Leviidev/Husk#316, non fusionnée dans Husk 3.4).
3. `translation-layer-next/husk-tl-bionic-str.c` — `strerror_r` : les numéros d'erreur Linux
   inconnus de Darwin ne font plus échouer OpenSSL (reprise de la PR amont Leviidev/Husk#259).
4. `translation-layer-next/husk-tl-dvm-android.c` — compositeur du moteur Java (Note's 2.10.1) :
   `tl_javaapp_set_view(w, h)` (appelé par Note's à chaque passe de layout) donne la taille réelle
   de la vue en pixels ; la frame de l'app (Flutter, WebView…) et le bitmap des vues Java sont
   dessinés dans cette taille, mis à l'échelle de l'écran Java `A.cfg` s'il diffère. Avant, le
   viewport restait celui du lancement : une taille de lancement périmée laissait une bande non
   peinte au bord (barre blanche au lancement). Journal unique `notes.tl.view.v3` en cas d'écart.
   Note's 3.0.0 : en plus, `ov_scan_hole` relève le rectangle du trou de la SurfaceView dans le
   bitmap des vues Java (les pixels transparents, par où la frame de l'app se voit) ; dans
   `ov_draw`, quand la frame de l'app couvre tout l'écran Java (`app_frame_full`) et que ce trou
   traverse toute la hauteur mais s'arrête avant un bord, le shader de l'overlay (`uniform vec4
   u_cut`, `discard`) efface la bande opaque qui reste (fond de fenêtre blanc de Android) : la
   frame de l'app prend sa place. Rien n'est effacé sans trou, pour un trou partiel (barres
   haut/bas) ou si du vrai contenu Java couvre moins de la moitié de l'overlay. Trace unique
   `notes.tl.view.v4` (vue, écran Java, frame de l'app, overlay, trou, bande effacée).
   Note's 3.6.0 : `ov_edge_band` relève pour chaque bord de l'overlay la largeur de la bande unie
   opaque qui part du bord (minimum sur cinq rangées échantillonnées), sa largeur à mi-hauteur et
   la couleur du pixel de bord ; `notes.tl.view.v4` donne aussi les insets reçus de l'hôte
   (`insets hote l/t/r/b`) et ces bords (`bords overlay gauche … px #RRGGBB (mi-hauteur …), droite …`).
5. `translation-layer-next/husk-tl-xmem.c` — région JIT placée bas (Note's 3.7.0) puis région JIT choisie
   par l'app (Note's 3.8.0) :
   - 3.7.0 (journal 3.6.0 : `xmem: the writable view is 452903 MiB from the executable one and no address
     near it is free`, puis `ld: the writable and executable views are … too far for adrp`, libcore sans
     natives et `java.lang.System` en échec). Après la grille de 16 Mio, `near_alias()` parcourt la carte
     mémoire (`vm_region_recurse_64`) à ±2 Gio de la région, garde les 24 plus grands trous libres
     (≥ 16 Mio) et remap la région dans le plus grand (16 Kio par page, `vm_remap(VM_FLAGS_FIXED)`), aussi
     courte soit-elle (≥ 16 Mio) : `g_x.size` est réduite d'autant (« xmem: the region is used as X MiB of
     its Y »), journal « xmem: the writable view was … a new one (in a gap, shorter) at … is … MiB from it ».
   - 3.8.0 (journal 3.7.0 pour QuartHeureMaths : la région `_M` est cernée par un garde de 16 Kio et le cache
     partagé, l'alias inscriptible atterrit à 448 Gio, « too far for adrp » ×3, libcore sans natives,
     `java.lang.System` NPE). `open_platform()` essaie d'abord la région que Note's alloue elle-même
     (`SelfJITMemory.c`, `notes_tl_jit_prepare` : deux vues adjacentes RX puis RW à +256 Mio, bénies par le
     débogueur sur l'adresse de l'app) via `dlsym("notes_tl_jit_rx"/"notes_tl_jit_rw"/"notes_tl_jit_size")`,
     avec `g_x.shared = false` et le journal `xmem: own pair rx … rw … size … MiB (région JIT choisie par
     l'app)` ; sinon ancien chemin (`_M` + `near_alias`). Le parcours des trous descend dans les sous-cartes
     (`info.is_submap`, même adresse avec une profondeur d'entrée croissante, < 8 niveaux, 65 536 entrées
     max, trous réels `a > scan`) et journalise `xmem: near scan: N entries, larger hole … KiB (… MiB),
     M holes >= 16 MiB, K kept`.
   Hors Husk, côté Note's (3.8.0) : `SelfJITMemory.c` (`notes_tl_jit_prepare` : `vm_allocate` 512 Mio,
   `vm_protect` RX sur la première moitié, brk #0xf00d x16=1 x0=adresse x1=taille pour la bénédiction par
   `prepare_memory_region`, `vm_remap` FIXED|OVERWRITE de la seconde moitié en RW, auto-test
   `movz w0,#0x5a5a; ret` dans la première ET la dernière page sous garde signaux, échec → libération),
   `AndroidTranslationJIT.swift` (préfère la région de l'app, repli `_M`), `JITHelper/JITHelperMain.swift`
   (paquets `$M<adresse>,1:69#cksum` sur 16 chiffres hexadécimaux, 26 octets : 9 chiffres tronquaient toute
   adresse ≥ 64 Gio) et `Resources/universal.js` (`P0=` sur 8 octets).
   Testé hors appareil : harnais gcc (stubs Mach, `vm_region_recurse_64` avec sous-cartes) exécutant le vrai
   `open_platform()`/`near_alias()` — carte du journal 3.6.0 (39 Mio), trou avant la région (48 Mio), trou
   dans une sous-carte après la région (56 Mio), sous-cartes imbriquées (le plus grand trou retenu : 56 Mio
   parmi 20/20/20/44/56), trou après préféré à un trou avant plus petit, aucun trou (échec inchangé),
   sous-carte vide, chaîne de sous-cartes > 8 niveaux (sautée, pas de boucle), paire de l'app (aucun
   `near_alias`), paire trop lointaine (repli) ; ASan/UBSan propres ; `SelfJITMemory.c` passe
   `gcc -fsyntax-only -Wall -Wextra` avec stubs Mach (branche brk).

Pour mettre à jour : modifier une copie des sources Husk 3.4, régénérer le diff avec les chemins
`a/translation-layer-next/...` `b/translation-layer-next/...`, et vérifier que les marqueurs
`notes.tl.text.v2`, `notes.tl.view.v3`, `notes.tl.view.v4`, `in a gap, shorter`, `xmem: own pair` et
`xmem: near scan` restent présents dans le framework (garde CI).
