// Mode avancé Pages : sert les fichiers statiques (ASSETS) et relaie
// l'IPA Note's beta depuis la rétention (release) — l'utilisateur ne voit
// que ce domaine. Cache edge 24 h.
const RELEASE_FILES = {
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
};

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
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
      headers.set("Cache-Control", "public, max-age=86400");
      const len = upstream.headers.get("content-length");
      if (len) headers.set("Content-Length", len);
      return new Response(upstream.body, { status: 200, headers });
    }
    // Sert d'abord les assets statiques (les anciennes IPA 2.4.x y sont) ;
    // un .ipa inconnu renvoie un vrai 404 texte, jamais la page HTML du portail.
    const asset = await env.ASSETS.fetch(request);
    if (pathname.endsWith(".ipa")) {
      if (asset.status === 200 && !(asset.headers.get("content-type") ?? "").includes("text/html")) {
        return asset;
      }
      return new Response("Introuvable.", {
        status: 404,
        headers: { "Content-Type": "text/plain; charset=utf-8" },
      });
    }
    return asset;
  },
};
