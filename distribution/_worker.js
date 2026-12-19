// Mode avancé Pages : sert les fichiers statiques (ASSETS) et relaie
// l'IPA Note's beta depuis la rétention (release) — l'utilisateur ne voit
// que ce domaine. Cache edge 24 h.
const RELEASE_FILES = {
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
};

// D7 — disque invité Android (LineageOS arm64, Husk lineage-v2, public).
// Redirection 302 directe : zéro transfert via le worker (2 Go), l'app
// URLSession suit la redirection et vérifie taille + SHA-256 au download.
const GUEST_FILES = {
  "/guest/vda-v12.qcow2":
    "https://github.com/Leviidev/Husk/releases/download/lineage-v2/vda-v12.qcow2",
  "/guest/vdb-snapshot-v10.qcow2.gz.00":
    "https://github.com/Leviidev/Husk/releases/download/lineage-v2/vdb-snapshot-v10.qcow2.gz.00",
  "/guest/vdb-snapshot-v10.qcow2.gz.01":
    "https://github.com/Leviidev/Husk/releases/download/lineage-v2/vdb-snapshot-v10.qcow2.gz.01",
};

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    const guestURL = GUEST_FILES[pathname];
    if (guestURL) {
      return Response.redirect(guestURL, 302);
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
      headers.set("Cache-Control", "public, max-age=86400");
      const len = upstream.headers.get("content-length");
      if (len) headers.set("Content-Length", len);
      return new Response(upstream.body, { status: 200, headers });
    }
    if (pathname.endsWith(".ipa")) {
      // Fichier statique hébergé sur le site (anciennes versions) sinon 404.
      const asset = await env.ASSETS.fetch(request);
      const type = asset.headers.get("content-type") || "";
      if (asset.ok && !type.includes("text/html")) return asset;
      return new Response("Introuvable.", {
        status: 404,
        headers: { "Content-Type": "text/plain; charset=utf-8" },
      });
    }
    return env.ASSETS.fetch(request);
  },
};
