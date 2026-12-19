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

Pour mettre à jour : modifier une copie des sources Husk 3.4, régénérer le diff avec les chemins
`a/translation-layer-next/...` `b/translation-layer-next/...`, et vérifier que le marqueur
`notes.tl.text.v2` reste présent dans le framework (garde CI).
