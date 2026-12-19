// Mode avancé Pages : sert les fichiers statiques (ASSETS) et relaie
// l'IPA Note's beta depuis la rétention (release) — l'utilisateur ne voit
// que ce domaine. Cache edge 24 h.
//
// D7 (depuis 19/12) : /guest/* est servi depuis le bucket S3-compatible
// PROPRIÉTAIRE (Tigris, org loze.gerard28) via un proxy SIGNÉ à la volée
// (SigV4 en-têtes, WebCrypto). Les clés vivent dans les SECRETS Pages
// (TIG_AK / TIG_SK) — jamais dans ce fichier ni le repo. Si les secrets
// sont absents, repli : redirection 302 vers les assets publics Husk.
const RELEASE_FILES = {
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
};

// Repli (secrets absents uniquement) : assets publics du projet Husk.
const GUEST_FALLBACK = {
  "/guest/vda-v12.qcow2":
    "https://github.com/Leviidev/Husk/releases/download/lineage-v2/vda-v12.qcow2",
  "/guest/vdb-snapshot-v10.qcow2.gz.00":
    "https://github.com/Leviidev/Husk/releases/download/lineage-v2/vdb-snapshot-v10.qcow2.gz.00",
  "/guest/vdb-snapshot-v10.qcow2.gz.01":
    "https://github.com/Leviidev/Husk/releases/download/lineage-v2/vdb-snapshot-v10.qcow2.gz.01",
};

// Bucket propriétaire (org loze.gerard28) — clés dans les secrets Pages.
const GUEST_BUCKET = "notes-guest-gerard28";
const GUEST_ALLOWED = new Set([
  "manifest.json",
  "vda-v12.qcow2",
  "vdb-snapshot-v10.qcow2.gz.00",
  "vdb-snapshot-v10.qcow2.gz.01",
]);

// ── SigV4 (en-têtes) via WebCrypto — port du prototype validé ──
const te = new TextEncoder();
const hexOf = (b) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
async function hmac(keyBytes, data) {
  const k = await crypto.subtle.importKey(
    "raw", keyBytes, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return new Uint8Array(await crypto.subtle.sign("HMAC", k, te.encode(data)));
}
async function shaHex(data) {
  const d = await crypto.subtle.digest("SHA-256", data);
  return hexOf(d);
}
function amzDates() {
  const d = new Date().toISOString();
  const amzDate = d.replace(/[-:]/g, "").replace(/\.\d{3}/, "");
  return { amzDate, date: amzDate.slice(0, 8) };
}
async function signedGuestFetch(request, env, key) {
  const AK = env.TIG_AK, SK = env.TIG_SK;
  if (!AK || !SK) return null; // secrets absents → repli GitHub
  const host = `${GUEST_BUCKET}.t3.storage.dev`;
  const { amzDate, date } = amzDates();
  const EMPTY = await shaHex(new Uint8Array(0));
  const hdrs = {
    host,
    "x-amz-content-sha256": EMPTY,
    "x-amz-date": amzDate,
  };
  const range = request.headers.get("range");
  if (range) hdrs["range"] = range;
  const sorted = Object.keys(hdrs).sort();
  const canonHeaders = sorted.map((h) => `${h}:${String(hdrs[h]).trim()}\n`).join("");
  const signedList = sorted.join(";");
  const canonicalRequest = ["GET", `/${key}`, "", canonHeaders, signedList, EMPTY].join("\n");
  const scope = `${date}/auto/s3/aws4_request`;
  const sts = ["AWS4-HMAC-SHA256", amzDate, scope, await shaHex(te.encode(canonicalRequest))].join("\n");
  let k = await hmac(te.encode("AWS4" + SK), date);
  k = await hmac(k, "auto");
  k = await hmac(k, "s3");
  k = await hmac(k, "aws4_request");
  // ⚠️ la signature EST l'HMAC hex — ne jamais la re-hasher.
  const sig = hexOf(await hmac(k, sts));
  const authorization = `AWS4-HMAC-SHA256 Credential=${AK}/${scope}, SignedHeaders=${signedList}, Signature=${sig}`;
  const upstreamHeaders = {
    Authorization: authorization,
    "x-amz-content-sha256": EMPTY,
    "x-amz-date": amzDate,
  };
  if (range) upstreamHeaders["Range"] = range;
  // Pas de directive cf cache : les requêtes signées ne doivent jamais
  // être mises en cache (Tigris : egress gratuit, le proxy direct suffit).
  return fetch(`https://${host}/${key}`, {
    headers: upstreamHeaders,
    redirect: "follow",
  });
}

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);

    // D7 — disque invité depuis le stockage PROPRIÉTAIRE (proxy signé).
    // NOTE produit 19/12 : le moteur est abandonné — ces routes ne servent
    // plus que les versions déjà installées. Si le proxy (Tigris) échoue,
    // repli 302 vers l'asset public GitHub.
    if (pathname.startsWith("/guest/")) {
      const key = pathname.slice("/guest/".length);
      if (GUEST_ALLOWED.has(key)) {
        const fallback = GUEST_FALLBACK[pathname];
        let upstream = await signedGuestFetch(request, env, key);
        if (!upstream) {
          if (fallback) return Response.redirect(fallback, 302);
          return env.ASSETS.fetch(request);
        }
        if (!(upstream.ok || upstream.status === 206)) {
          // Bucket absent/supprimé → repli public plutôt qu'une erreur sèche.
          if (fallback) return Response.redirect(fallback, 302);
        }
        if (upstream.ok || upstream.status === 206) {
          const headers = new Headers();
          headers.set("Content-Type",
            key.endsWith(".json") ? "application/json" : "application/octet-stream");
          if (key.endsWith(".json")) headers.set("Content-Disposition", 'attachment; filename="manifest.json"');
          headers.set("Cache-Control", "public, max-age=86400");
          const len = upstream.headers.get("content-length");
          if (len) headers.set("Content-Length", len);
          const cr = upstream.headers.get("content-range");
          if (cr) headers.set("Content-Range", cr);
          headers.set("Accept-Ranges", "bytes");
          return new Response(upstream.body, { status: upstream.status, headers });
        }
        return new Response("Disque invité indisponible.", {
          status: upstream.status === 404 ? 404 : 502,
          headers: { "Content-Type": "text/plain; charset=utf-8" },
        });
      }
      // clé non autorisée : on continue (statique 404 géré plus bas)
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
