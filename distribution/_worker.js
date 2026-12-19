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

// D7 — disque invité Android (LineageOS arm64) hébergé sur le stockage du
// propriétaire : bucket Tigris privé « notes-guest-gerard28 » (t3.storage.dev).
// Le bucket n'est pas public (vérification de paiement exigée par Tigris pour
// les buckets publics) : le worker signe donc une URL S3 SigV4 à la volée
// (clés dans les secrets du projet Pages : TIGRIS_ACCESS_KEY_ID et
// TIGRIS_SECRET_ACCESS_KEY, jamais dans le repo) et redirige en 302.
// Repli : si les secrets manquent, redirection vers la release publique de
// Husk (l'app vérifie taille + SHA-256 au téléchargement dans tous les cas).
const TIGRIS_HOST = "t3.storage.dev";
const TIGRIS_BUCKET = "notes-guest-gerard28";
const TIGRIS_REGION = "auto";
const TIGRIS_KEYS = {
  "/guest/vda-v12.qcow2": "vda-v12.qcow2",
  "/guest/vdb-snapshot-v10.qcow2.gz.00": "vdb-snapshot-v10.qcow2.gz.00",
  "/guest/vdb-snapshot-v10.qcow2.gz.01": "vdb-snapshot-v10.qcow2.gz.01",
};
const GUEST_FILES = {
  "/guest/vda-v12.qcow2":
    "https://github.com/Leviidev/Husk/releases/download/lineage-v2/vda-v12.qcow2",
  "/guest/vdb-snapshot-v10.qcow2.gz.00":
    "https://github.com/Leviidev/Husk/releases/download/lineage-v2/vdb-snapshot-v10.qcow2.gz.00",
  "/guest/vdb-snapshot-v10.qcow2.gz.01":
    "https://github.com/Leviidev/Husk/releases/download/lineage-v2/vdb-snapshot-v10.qcow2.gz.01",
};

function hex(u8) {
  let out = "";
  for (const b of u8) out += b.toString(16).padStart(2, "0");
  return out;
}

async function hmacSha256(key, data) {
  const raw = typeof key === "string" ? new TextEncoder().encode(key) : key;
  const k = await crypto.subtle.importKey("raw", raw, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return new Uint8Array(await crypto.subtle.sign("HMAC", k, new TextEncoder().encode(data)));
}

async function sha256Hex(text) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return hex(new Uint8Array(d));
}

// URL GET présignée SigV4 (AWS4-HMAC-SHA256) pour un objet du bucket Tigris.
// Vérifié : signature identique à botocore (boto3 generate_presigned_url)
// pour le même horodatage ; charge utile « UNSIGNED-PAYLOAD ».
export async function presignTigris(accessKey, secretKey, bucket, key, expires = 3600) {
  const amzdate = new Date().toISOString().replace(/\.\d{3}Z$/, "Z").replace(/[-:]/g, "");
  const date = amzdate.slice(0, 8);
  const scope = `${date}/${TIGRIS_REGION}/s3/aws4_request`;
  const query = {
    "X-Amz-Algorithm": "AWS4-HMAC-SHA256",
    "X-Amz-Credential": `${accessKey}/${scope}`,
    "X-Amz-Date": amzdate,
    "X-Amz-Expires": String(expires),
    "X-Amz-SignedHeaders": "host",
  };
  const canonicalQuery = Object.keys(query)
    .sort()
    .map((k) => `${encodeURIComponent(k)}=${encodeURIComponent(query[k])}`)
    .join("&");
  const canonicalUri = ("/" + bucket + "/" + key).split("/").map(encodeURIComponent).join("/");
  const canonicalRequest = [
    "GET",
    canonicalUri,
    canonicalQuery,
    `host:${TIGRIS_HOST}\n`,
    "host",
    "UNSIGNED-PAYLOAD",
  ].join("\n");
  const stringToSign = [
    "AWS4-HMAC-SHA256",
    amzdate,
    scope,
    await sha256Hex(canonicalRequest),
  ].join("\n");
  const kDate = await hmacSha256("AWS4" + secretKey, date);
  const kRegion = await hmacSha256(kDate, TIGRIS_REGION);
  const kService = await hmacSha256(kRegion, "s3");
  const kSigning = await hmacSha256(kService, "aws4_request");
  const signature = hex(await hmacSha256(kSigning, stringToSign));
  return `https://${TIGRIS_HOST}${canonicalUri}?${canonicalQuery}&X-Amz-Signature=${signature}`;
}

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    const tigrisKey = TIGRIS_KEYS[pathname];
    if (tigrisKey && env.TIGRIS_ACCESS_KEY_ID && env.TIGRIS_SECRET_ACCESS_KEY) {
      const signed = await presignTigris(
        env.TIGRIS_ACCESS_KEY_ID,
        env.TIGRIS_SECRET_ACCESS_KEY,
        TIGRIS_BUCKET,
        tigrisKey,
        3600
      );
      return Response.redirect(signed, 302);
    }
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
