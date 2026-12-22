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

Pour mettre à jour : modifier une copie des sources Husk 3.4, régénérer le diff avec les chemins
`a/translation-layer-next/...` `b/translation-layer-next/...`, et vérifier que les marqueurs
`notes.tl.text.v2`, `notes.tl.view.v3` et `notes.tl.view.v4` restent présents dans le framework (garde CI).
