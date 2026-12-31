// Mode avancé Pages : sert les fichiers statiques (ASSETS) et relaie
// l'IPA Note's beta depuis la rétention (release) — l'utilisateur ne voit
// que ce domaine. Cache edge 24 h.
//
// Pivot produit 19/12 : moteur APK abandonné — les routes /guest/* sont
// supprimées (réponse 404 explicite). Les secrets du proxy Tigris ont
// été retirés des secrets Pages. Relay IPA + ASSETS uniquement.

const RELEASE_FILES = {
  "/notes-3.10.5.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.10.5/Notes-3.10.5.ipa",
  "/notes-2-3.10.5.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.10.5/Notes-2-3.10.5.ipa",
  "/notes-3-3.10.5.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.10.5/Notes-3-3.10.5.ipa",
  "/notes-ios15-3.10.5.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.10.5/Notes-iOS15-3.10.5.ipa",
  "/notes-3.10.4.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.10.4/Notes-3.10.4.ipa",
  "/notes-2-3.10.4.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.10.4/Notes-2-3.10.4.ipa",
  "/notes-3-3.10.4.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.10.4/Notes-3-3.10.4.ipa",
  "/notes-3.10.3.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.10.3/Notes-3.10.3.ipa",
  "/notes-2-3.10.3.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.10.3/Notes-2-3.10.3.ipa",
  "/notes-3-3.10.3.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.10.3/Notes-3-3.10.3.ipa",
  "/notes-3.9.9.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.9/Notes-3.9.9.ipa",
  "/notes-2-3.9.9.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.9/Notes-2-3.9.9.ipa",
  "/notes-3-3.9.9.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.9/Notes-3-3.9.9.ipa",
  "/notes-3.9.8.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.8/Notes-3.9.8.ipa",
  "/notes-2-3.9.8.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.8/Notes-2-3.9.8.ipa",
  "/notes-3-3.9.8.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.8/Notes-3-3.9.8.ipa",
  "/notes-3.9.7.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.7/Notes-3.9.7.ipa",
  "/notes-2-3.9.7.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.7/Notes-2-3.9.7.ipa",
  "/notes-3-3.9.7.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.7/Notes-3-3.9.7.ipa",
  "/notes-3.9.6.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.6/Notes-3.9.6.ipa",
  "/notes-2-3.9.6.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.6/Notes-2-3.9.6.ipa",
  "/notes-3-3.9.6.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.6/Notes-3-3.9.6.ipa",
  "/notes-3.9.5.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.5/Notes-3.9.5.ipa",
  "/notes-2-3.9.5.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.5/Notes-2-3.9.5.ipa",
  "/notes-3-3.9.5.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.5/Notes-3-3.9.5.ipa",
  "/notes-3.9.4.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.4/Notes-3.9.4.ipa",
  "/notes-2-3.9.4.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.4/Notes-2-3.9.4.ipa",
  "/notes-3-3.9.4.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.4/Notes-3-3.9.4.ipa",
  "/notes-3.9.3.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.3/Notes-3.9.3.ipa",
  "/notes-2-3.9.3.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.3/Notes-2-3.9.3.ipa",
  "/notes-3-3.9.3.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.3/Notes-3-3.9.3.ipa",
  "/notes-3.9.2.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.2/Notes-3.9.2.ipa",
  "/notes-2-3.9.2.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.2/Notes-2-3.9.2.ipa",
  "/notes-3-3.9.2.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.2/Notes-3-3.9.2.ipa",
  "/notes-3.9.1.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.1/Notes-3.9.1.ipa",
  "/notes-2-3.9.1.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.1/Notes-2-3.9.1.ipa",
  "/notes-3-3.9.1.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.1/Notes-3-3.9.1.ipa",
  "/notes-3.9.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.0/Notes-3.9.0.ipa",
  "/notes-2-3.9.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.0/Notes-2-3.9.0.ipa",
  "/notes-3-3.9.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.9.0/Notes-3-3.9.0.ipa",
  "/notes-3.8.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.8.0/Notes-3.8.0.ipa",
  "/notes-2-3.8.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.8.0/Notes-2-3.8.0.ipa",
  "/notes-3-3.8.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.8.0/Notes-3-3.8.0.ipa",
  "/notes-3.7.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.7.0/Notes-3.7.0.ipa",
  "/notes-2-3.7.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.7.0/Notes-2-3.7.0.ipa",
  "/notes-3-3.7.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.7.0/Notes-3-3.7.0.ipa",
  "/notes-3.6.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.6.0/Notes-3.6.0.ipa",
  "/notes-2-3.6.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.6.0/Notes-2-3.6.0.ipa",
  "/notes-3-3.6.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.6.0/Notes-3-3.6.0.ipa",
  "/notes-3.5.9.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.9/Notes-3.5.9.ipa",
  "/notes-2-3.5.9.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.9/Notes-2-3.5.9.ipa",
  "/notes-3-3.5.9.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.9/Notes-3-3.5.9.ipa",
  "/notes-3.5.8.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.8/Notes-3.5.8.ipa",
  "/notes-2-3.5.8.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.8/Notes-2-3.5.8.ipa",
  "/notes-3-3.5.8.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.8/Notes-3-3.5.8.ipa",
  "/notes-3.5.7.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.7/Notes-3.5.7.ipa",
  "/notes-2-3.5.7.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.7/Notes-2-3.5.7.ipa",
  "/notes-3-3.5.7.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.7/Notes-3-3.5.7.ipa",
  "/notes-3.5.6.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.6/Notes-3.5.6.ipa",
  "/notes-2-3.5.6.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.6/Notes-2-3.5.6.ipa",
  "/notes-3-3.5.6.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.6/Notes-3-3.5.6.ipa",
  "/notes-3.5.5.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.5/Notes-3.5.5.ipa",
  "/notes-2-3.5.5.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.5/Notes-2-3.5.5.ipa",
  "/notes-3-3.5.5.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.5/Notes-3-3.5.5.ipa",
  "/notes-3.5.3.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.3/Notes-3.5.3.ipa",
  "/notes-2-3.5.3.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.3/Notes-2-3.5.3.ipa",
  "/notes-3-3.5.3.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.3/Notes-3-3.5.3.ipa",
  "/notes-3.5.2.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.2/Notes-3.5.2.ipa",
  "/notes-2-3.5.2.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.2/Notes-2-3.5.2.ipa",
  "/notes-3-3.5.2.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.2/Notes-3-3.5.2.ipa",
  "/notes-3.5.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.0/Notes-3.5.0.ipa",
  "/notes-2-3.5.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.0/Notes-2-3.5.0.ipa",
  "/notes-3-3.5.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.5.0/Notes-3-3.5.0.ipa",
  "/notes-3.4.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.4.0/Notes-3.4.0.ipa",
  "/notes-2-3.4.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.4.0/Notes-2-3.4.0.ipa",
  "/notes-3-3.4.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.4.0/Notes-3-3.4.0.ipa",
  "/notes-3.3.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.3.0/Notes-3.3.0.ipa",
  "/notes-2-3.3.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.3.0/Notes-2-3.3.0.ipa",
  "/notes-3-3.3.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.3.0/Notes-3-3.3.0.ipa",
  "/notes-3.2.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.2.0/Notes-3.2.0.ipa",
  "/notes-2-3.2.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.2.0/Notes-2-3.2.0.ipa",
  "/notes-3-3.2.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.2.0/Notes-3-3.2.0.ipa",
  "/notes-3.1.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.1.0/Notes-3.1.0.ipa",
  "/notes-2-3.1.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.1.0/Notes-2-3.1.0.ipa",
  "/notes-3-3.1.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.1.0/Notes-3-3.1.0.ipa",
  "/notes-3.0.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.0.0/Notes-3.0.0.ipa",
  "/notes-2-3.0.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.0.0/Notes-2-3.0.0.ipa",
  "/notes-3-3.0.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v3.0.0/Notes-3-3.0.0.ipa",
  "/notes-2.11.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.11.0/Notes-2.11.0.ipa",
  "/notes-2-2.11.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.11.0/Notes-2-2.11.0.ipa",
  "/notes-3-2.11.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.11.0/Notes-3-2.11.0.ipa",
  "/notes-2.10.1.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.10.1/Notes-2.10.1.ipa",
  "/notes-2-2.10.1.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.10.1/Notes-2-2.10.1.ipa",
  "/notes-3-2.10.1.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.10.1/Notes-3-2.10.1.ipa",
  "/notes-2.10.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.10.0/Notes-2.10.0.ipa",
  "/notes-2-2.10.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.10.0/Notes-2-2.10.0.ipa",
  "/notes-3-2.10.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.10.0/Notes-3-2.10.0.ipa",
  "/notes-2.9.2.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.9.2/Notes-2.9.2.ipa",
  "/notes-2-2.9.2.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.9.2/Notes-2-2.9.2.ipa",
  "/notes-3-2.9.2.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.9.2/Notes-3-2.9.2.ipa",
  "/notes-2-2.9.1.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.9.1/Notes-2-2.9.1.ipa",
  "/notes-3-2.9.1.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.9.1/Notes-3-2.9.1.ipa",
  "/notes-2.9.1.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.9.1/Notes-2.9.1.ipa",
  "/notes-2.9.0.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.9.0/Notes-2.9.0.ipa",
  "/notes-2.8.8.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.8.8/Notes-2.8.8.ipa",
  "/notes-2.8.7.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/v2.8.7/Notes-2.8.7.ipa",
  "/notes-2.8.6.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.8.6/Notes-2.8.6.ipa",
  "/notes-2.8.5.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.8.5/Notes-2.8.5.ipa",
  "/notes-2.8.4.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.8.4/Notes-2.8.4.ipa",
  "/notes-2.8.3.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.8.3/Notes-2.8.3.ipa",
  "/notes-2.8.2.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.8.2/Notes-2.8.2.ipa",
  "/notes-2.8.1.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.8.1/Notes-2.8.1.ipa",
  "/notes-2.8.0.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.8.0/Notes-2.8.0.ipa",
  "/notes-2.7.1.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.7.1/Notes-2.7.1.ipa",
  "/notes-2.7.0.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.7.0/Notes-2.7.0.ipa",
  "/notes-2.6.0.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.6.0/Notes-2.6.0.ipa",
  "/notes-2.5.11.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.5.11/Notes-2.5.11.ipa",
  "/notes-2.5.10.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.5.10/Notes-2.5.10.ipa",
  "/notes-2.5.9.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.5.9/Notes-2.5.9.ipa",
  "/notes-2.5.8.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.5.8/Notes-2.5.8.ipa",
  "/notes-2.5.7.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.5.7/Notes-2.5.7.ipa",
  "/notes-2.5.6.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.5.6/Notes-2.5.6.ipa",
  "/notes-2.5.5.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.5.5/Notes-2.5.5.ipa",
  "/notes-2.5.4.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.5.4/Notes-2.5.4.ipa",
  "/notes-2.5.3.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.5.3/Notes-2.5.3.ipa",
  "/notes-2.5.0-beta.1.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.5.0-beta.1/Notes.ipa",
  "/notes-2.5.2.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.5.2/Notes-2.5.2.ipa",
  "/notes-2.5.1.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.5.1/Notes-2.5.1.ipa",
  "/notes-2.5.0-beta.2.ipa":
    "https://github.com/lozegerard28-droid/notes_app/releases/download/v2.5.0-beta.2/Notes.ipa",
  // calcul'ette : nouvelle version relayee depuis la release GitHub.
  "/calcul-ette-4.6.19.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/calcul-ette-4.6.19.ipa",
  // calcul'ette : nouvelle version relayee depuis la release GitHub.
  "/calcul-ette-4.6.20.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/calcul-ette-4.6.20.ipa",
  // calcul'ette : nouvelle version relayee depuis la release GitHub.
  "/calcul-ette-4.6.21.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/calcul-ette-4.6.21.ipa",
  // calcul'ette : nouvelle version relayee depuis la release GitHub.
  "/calcul-ette-4.6.22.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/calcul-ette-4.6.22.ipa",
  // calcul'ette : nouvelle version relayee depuis la release GitHub.
  "/calcul-ette-4.6.23.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/calcul-ette-4.6.23.ipa",
  // calcul'ette : nouvelle version relayee depuis la release GitHub.
  "/calcul-ette-4.6.24.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/calcul-ette-4.6.24.ipa",
  // Applis « loose » (BitLife, EveeSpotify, …) — relais des releases du dépôt.
  "/bitlife.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/sidegames-2412/bitlife.ipa",
  "/eveespotify.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/EveeSpotify.ipa",
  "/magictiles3.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/MagicTiles3.ipa",
  "/blockblast.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/sidegames-2412/blockblast.ipa",
  "/the-final-earth-2.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/The-Final-Earth-2-adfree3-1.0.73.ipa",
  "/the-final-earth-2-1.0.73.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/The-Final-Earth-2-adfree3-1.0.73.ipa",
  "/the-final-earth-2-1.0.72.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/The-Final-Earth-2-adfree3-1.0.72.ipa",
  "/the-final-earth-2-1.0.71.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/The-Final-Earth-2-adfree3-1.0.71.ipa",
  "/the-final-earth-2-1.0.70.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/The-Final-Earth-2-adfree3-1.0.70.ipa",
  "/the-final-earth-2-1.0.69.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/The-Final-Earth-2-adfree3-1.0.69.ipa",
  "/the-final-earth-2-1.0.68.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/The-Final-Earth-2-adfree2-1.0.68.ipa",
  "/the-final-earth-2-1.0.67.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/The-Final-Earth-2-adfree-1.0.67.ipa",
  "/the-final-earth-2-1.0.66.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/sidegames-2412/the-final-earth-2.ipa",
  "/towerwar.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/TowerWar-clean7-1332.ipa",
  "/towerwar-1.31.7.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/TowerWar-clean7-1332.ipa",
  "/towerwar-1.31.6.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/TowerWar-adfree6-1331.ipa",
  "/towerwar-1.31.5.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/TowerWar-adfree6-1331.ipa",
  "/towerwar-1.31.3.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/TowerWar-adfree4-1328.ipa",
  "/towerwar-1.31.2.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/TowerWar-adfree3-1327.ipa",
  "/stateio.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/State.io-adfree8-214.ipa",
  "/stateio-4.6.8.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/State.io-adfree8-214.ipa",
  "/stateio-4.6.7.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/State.io-clean7-213.ipa",
  "/stateio-4.6.6.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/State.io-adfree6-212.ipa",
  "/stateio-4.6.5.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/State.io-adfree6-212.ipa",
  "/stateio-4.6.3.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/State.io-adfree4-209.ipa",
  "/stateio-4.6.2.ipa":
    "https://github.com/lozegerard28-droid/best-ipa/releases/download/loose-apps-v1/State.io-adfree3-208.ipa",
};

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);

    // Pivot produit 19/12 : moteur abandonné — routes /guest/* supprimées.
    if (pathname.startsWith("/guest/")) {
      return new Response("Route retirée (moteur APK abandonné).", {
        status: 404,
        headers: { "Content-Type": "text/plain; charset=utf-8" },
      });
    }

    const releaseURL = RELEASE_FILES[pathname];
    if (releaseURL) {
      const upstream = await fetch(releaseURL, {
        redirect: "follow",
        cf: { cacheTtl: 86400, cacheEverything: true },
      });
      if (!upstream.ok) {
        return new Response("IPA indisponible pour le moment.", {
          status: 502,
          headers: { "Content-Type": "text/plain; charset=utf-8" },
        });
      }      const headers = new Headers();
      headers.set("Content-Type", "application/octet-stream");
      headers.set("Content-Disposition", 'attachment; filename="Notes.ipa"');
      headers.set("Cache-Control", "no-store");
      const len = upstream.headers.get("content-length");
      if (len) headers.set("Content-Length", len);
      return new Response(upstream.body, { status: 200, headers });
    }
    if (pathname.endsWith(".ipa")) {
      // Fichier statique hébergé sur le site (anciennes versions) sinon 404.
      // NB : ASSETS sert index.html en repli pour les chemins inconnus —
      // la garde considère une réponse HTML comme une absence (404).
      const asset = await env.ASSETS.fetch(request);
      const ct = asset.headers.get("content-type") || "";
      if (asset.status === 200 && !ct.includes("text/html")) return asset;
      return new Response("IPA inconnue (garde anti-suppression).", {
        status: 404,
        headers: { "Content-Type": "text/plain; charset=utf-8" },
      });
    }
    return env.ASSETS.fetch(request);
  },
};
