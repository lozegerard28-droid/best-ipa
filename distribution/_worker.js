// Worker Cloudflare Pages - telechargements directs des dernieres versions.
// Les IPAs sont decoupees en morceaux heberges comme fichiers statiques (cdn-chunks/)
// et reassemblees a la demande (GET, HEAD, Range). Aucune dependance externe.

const CHUNK_SIZE = 16777216;
const IPA_FILES = {
  "/calcul-ette-4.6.24.ipa": {
    "size": 3147421,
    "filename": "calcul-ette-4.6.24.ipa",
    "chunks": [
      "/cdn-chunks/calcul-ette-4.6.24/000.bin"
    ]
  },
  "/snapfill-2.0.0.ipa": {
    "size": 1726133,
    "filename": "snapfill-2.0.0.ipa",
    "chunks": [
      "/cdn-chunks/snapfill-2.0.0/000.bin"
    ]
  },
  "/notes-3.10.8.ipa": {
    "size": 108811813,
    "filename": "notes-3.10.8.ipa",
    "chunks": [
      "/cdn-chunks/notes-3.10.8/000.bin",
      "/cdn-chunks/notes-3.10.8/001.bin",
      "/cdn-chunks/notes-3.10.8/002.bin",
      "/cdn-chunks/notes-3.10.8/003.bin",
      "/cdn-chunks/notes-3.10.8/004.bin",
      "/cdn-chunks/notes-3.10.8/005.bin",
      "/cdn-chunks/notes-3.10.8/006.bin"
    ]
  },
  "/notes-2-3.10.8.ipa": {
    "size": 108795167,
    "filename": "notes-2-3.10.8.ipa",
    "chunks": [
      "/cdn-chunks/notes-2-3.10.8/000.bin",
      "/cdn-chunks/notes-2-3.10.8/001.bin",
      "/cdn-chunks/notes-2-3.10.8/002.bin",
      "/cdn-chunks/notes-2-3.10.8/003.bin",
      "/cdn-chunks/notes-2-3.10.8/004.bin",
      "/cdn-chunks/notes-2-3.10.8/005.bin",
      "/cdn-chunks/notes-2-3.10.8/006.bin"
    ]
  },
  "/notes-3-3.10.8.ipa": {
    "size": 108795858,
    "filename": "notes-3-3.10.8.ipa",
    "chunks": [
      "/cdn-chunks/notes-3-3.10.8/000.bin",
      "/cdn-chunks/notes-3-3.10.8/001.bin",
      "/cdn-chunks/notes-3-3.10.8/002.bin",
      "/cdn-chunks/notes-3-3.10.8/003.bin",
      "/cdn-chunks/notes-3-3.10.8/004.bin",
      "/cdn-chunks/notes-3-3.10.8/005.bin",
      "/cdn-chunks/notes-3-3.10.8/006.bin"
    ]
  },
  "/notes-ios15-3.10.8.ipa": {
    "size": 96734689,
    "filename": "notes-ios15-3.10.8.ipa",
    "chunks": [
      "/cdn-chunks/notes-ios15-3.10.8/000.bin",
      "/cdn-chunks/notes-ios15-3.10.8/001.bin",
      "/cdn-chunks/notes-ios15-3.10.8/002.bin",
      "/cdn-chunks/notes-ios15-3.10.8/003.bin",
      "/cdn-chunks/notes-ios15-3.10.8/004.bin",
      "/cdn-chunks/notes-ios15-3.10.8/005.bin"
    ]
  },
  "/bitlife.ipa": {
    "size": 246279322,
    "filename": "bitlife.ipa",
    "chunks": [
      "/cdn-chunks/bitlife/000.bin",
      "/cdn-chunks/bitlife/001.bin",
      "/cdn-chunks/bitlife/002.bin",
      "/cdn-chunks/bitlife/003.bin",
      "/cdn-chunks/bitlife/004.bin",
      "/cdn-chunks/bitlife/005.bin",
      "/cdn-chunks/bitlife/006.bin",
      "/cdn-chunks/bitlife/007.bin",
      "/cdn-chunks/bitlife/008.bin",
      "/cdn-chunks/bitlife/009.bin",
      "/cdn-chunks/bitlife/010.bin",
      "/cdn-chunks/bitlife/011.bin",
      "/cdn-chunks/bitlife/012.bin",
      "/cdn-chunks/bitlife/013.bin",
      "/cdn-chunks/bitlife/014.bin"
    ]
  },
  "/eveespotify.ipa": {
    "size": 141997931,
    "filename": "eveespotify.ipa",
    "chunks": [
      "/cdn-chunks/eveespotify/000.bin",
      "/cdn-chunks/eveespotify/001.bin",
      "/cdn-chunks/eveespotify/002.bin",
      "/cdn-chunks/eveespotify/003.bin",
      "/cdn-chunks/eveespotify/004.bin",
      "/cdn-chunks/eveespotify/005.bin",
      "/cdn-chunks/eveespotify/006.bin",
      "/cdn-chunks/eveespotify/007.bin",
      "/cdn-chunks/eveespotify/008.bin"
    ]
  },
  "/magictiles3.ipa": {
    "size": 309010081,
    "filename": "magictiles3.ipa",
    "chunks": [
      "/cdn-chunks/magictiles3/000.bin",
      "/cdn-chunks/magictiles3/001.bin",
      "/cdn-chunks/magictiles3/002.bin",
      "/cdn-chunks/magictiles3/003.bin",
      "/cdn-chunks/magictiles3/004.bin",
      "/cdn-chunks/magictiles3/005.bin",
      "/cdn-chunks/magictiles3/006.bin",
      "/cdn-chunks/magictiles3/007.bin",
      "/cdn-chunks/magictiles3/008.bin",
      "/cdn-chunks/magictiles3/009.bin",
      "/cdn-chunks/magictiles3/010.bin",
      "/cdn-chunks/magictiles3/011.bin",
      "/cdn-chunks/magictiles3/012.bin",
      "/cdn-chunks/magictiles3/013.bin",
      "/cdn-chunks/magictiles3/014.bin",
      "/cdn-chunks/magictiles3/015.bin",
      "/cdn-chunks/magictiles3/016.bin",
      "/cdn-chunks/magictiles3/017.bin",
      "/cdn-chunks/magictiles3/018.bin"
    ]
  },
  "/blockblast.ipa": {
    "size": 90867618,
    "filename": "blockblast.ipa",
    "chunks": [
      "/cdn-chunks/blockblast/000.bin",
      "/cdn-chunks/blockblast/001.bin",
      "/cdn-chunks/blockblast/002.bin",
      "/cdn-chunks/blockblast/003.bin",
      "/cdn-chunks/blockblast/004.bin",
      "/cdn-chunks/blockblast/005.bin"
    ]
  },
  "/the-final-earth-2-1.0.73.ipa": {
    "size": 24985748,
    "filename": "the-final-earth-2-1.0.73.ipa",
    "chunks": [
      "/cdn-chunks/the-final-earth-2-1.0.73/000.bin",
      "/cdn-chunks/the-final-earth-2-1.0.73/001.bin"
    ]
  },
  "/towerwar-1.31.7.ipa": {
    "size": 204186860,
    "filename": "towerwar-1.31.7.ipa",
    "chunks": [
      "/cdn-chunks/towerwar-1.31.7/000.bin",
      "/cdn-chunks/towerwar-1.31.7/001.bin",
      "/cdn-chunks/towerwar-1.31.7/002.bin",
      "/cdn-chunks/towerwar-1.31.7/003.bin",
      "/cdn-chunks/towerwar-1.31.7/004.bin",
      "/cdn-chunks/towerwar-1.31.7/005.bin",
      "/cdn-chunks/towerwar-1.31.7/006.bin",
      "/cdn-chunks/towerwar-1.31.7/007.bin",
      "/cdn-chunks/towerwar-1.31.7/008.bin",
      "/cdn-chunks/towerwar-1.31.7/009.bin",
      "/cdn-chunks/towerwar-1.31.7/010.bin",
      "/cdn-chunks/towerwar-1.31.7/011.bin",
      "/cdn-chunks/towerwar-1.31.7/012.bin"
    ]
  },
  "/stateio-4.6.8.ipa": {
    "size": 135988683,
    "filename": "stateio-4.6.8.ipa",
    "chunks": [
      "/cdn-chunks/stateio-4.6.8/000.bin",
      "/cdn-chunks/stateio-4.6.8/001.bin",
      "/cdn-chunks/stateio-4.6.8/002.bin",
      "/cdn-chunks/stateio-4.6.8/003.bin",
      "/cdn-chunks/stateio-4.6.8/004.bin",
      "/cdn-chunks/stateio-4.6.8/005.bin",
      "/cdn-chunks/stateio-4.6.8/006.bin",
      "/cdn-chunks/stateio-4.6.8/007.bin",
      "/cdn-chunks/stateio-4.6.8/008.bin"
    ]
  },
  "/notes-livecontainer-3.10.8.ipa": {
    "size": 108811676,
    "filename": "notes-livecontainer-3.10.8.ipa",
    "chunks": [
      "/cdn-chunks/notes-livecontainer-3.10.8/000.bin",
      "/cdn-chunks/notes-livecontainer-3.10.8/001.bin",
      "/cdn-chunks/notes-livecontainer-3.10.8/002.bin",
      "/cdn-chunks/notes-livecontainer-3.10.8/003.bin",
      "/cdn-chunks/notes-livecontainer-3.10.8/004.bin",
      "/cdn-chunks/notes-livecontainer-3.10.8/005.bin",
      "/cdn-chunks/notes-livecontainer-3.10.8/006.bin"
    ]
  },
  "/purio-1.0.0.ipa": {
    "size": 1729167,
    "filename": "purio-1.0.0.ipa",
    "chunks": [
      "/cdn-chunks/purio-1.0.0/000.bin"
    ]
  },
  "/calcul-ette-4.6.25.ipa": {
    "size": 3115346,
    "filename": "calcul-ette-4.6.25.ipa",
    "chunks": [
      "/cdn-chunks/calcul-ette-4.6.25/000.bin"
    ]
  },
  "/purio-1.1.0.ipa": {
    "size": 4995240,
    "filename": "purio-1.1.0.ipa",
    "chunks": [
      "/cdn-chunks/purio-1.1.0/000.bin"
    ]
  },
  "/purio-1.2.0.ipa": {
    "size": 4304654,
    "filename": "purio-1.2.0.ipa",
    "chunks": [
      "/cdn-chunks/purio-1.2.0/000.bin"
    ]
  },
  "/calcul-ette-4.6.26.ipa": {
    "size": 3138022,
    "filename": "calcul-ette-4.6.26.ipa",
    "chunks": [
      "/cdn-chunks/calcul-ette-4.6.26/000.bin"
    ]
  },
  "/purio-1.3.0.ipa": {
    "size": 4395793,
    "filename": "purio-1.3.0.ipa",
    "chunks": [
      "/cdn-chunks/purio-1.3.0/000.bin"
    ]
  },
  "/calcul-ette-5.0.0.ipa": {
    "size": 3365400,
    "filename": "calcul-ette-5.0.0.ipa",
    "chunks": [
      "/cdn-chunks/calcul-ette-5.0.0/000.bin"
    ]
  },
  "/purio-1.4.0.ipa": {
    "size": 4411909,
    "filename": "purio-1.4.0.ipa",
    "chunks": [
      "/cdn-chunks/purio-1.4.0/000.bin"
    ]
  },
  "/calcul-ette-5.1.0.ipa": {
    "size": 3473745,
    "filename": "calcul-ette-5.1.0.ipa",
    "chunks": [
      "/cdn-chunks/calcul-ette-5.1.0/000.bin"
    ]
  },
  "/purio-1.5.0.ipa": {
    "size": 4421868,
    "filename": "purio-1.5.0.ipa",
    "chunks": [
      "/cdn-chunks/purio-1.5.0/000.bin"
    ]
  },
  "/calcul-ette-5.2.0.ipa": {
    "size": 3537905,
    "filename": "calcul-ette-5.2.0.ipa",
    "chunks": [
      "/cdn-chunks/calcul-ette-5.2.0/000.bin"
    ]
  },
  "/purio-1.6.0.ipa": {
    "size": 4435570,
    "filename": "purio-1.6.0.ipa",
    "chunks": [
      "/cdn-chunks/purio-1.6.0/000.bin"
    ]
  },
  "/calcul-ette-5.3.0.ipa": {
    "size": 3683651,
    "filename": "calcul-ette-5.3.0.ipa",
    "chunks": [
      "/cdn-chunks/calcul-ette-5.3.0/000.bin"
    ]
  },
  "/purio-1.7.0.ipa": {
    "size": 4469747,
    "filename": "purio-1.7.0.ipa",
    "chunks": [
      "/cdn-chunks/purio-1.7.0/000.bin"
    ]
  },
  "/calcul-ette-5.4.0.ipa": {
    "size": 3688121,
    "filename": "calcul-ette-5.4.0.ipa",
    "chunks": [
      "/cdn-chunks/calcul-ette-5.4.0/000.bin"
    ]
  },
  "/purio-1.7.1.ipa": {
    "size": 4469730,
    "filename": "purio-1.7.1.ipa",
    "chunks": [
      "/cdn-chunks/purio-1.7.1/000.bin"
    ]
  },
  "/calcul-ette-5.5.0.ipa": {
    "size": 3718263,
    "filename": "calcul-ette-5.5.0.ipa",
    "chunks": [
      "/cdn-chunks/calcul-ette-5.5.0/000.bin"
    ]
  },
  "/calcul-ette-5.6.0.ipa": {
    "size": 3780130,
    "filename": "calcul-ette-5.6.0.ipa",
    "chunks": [
      "/cdn-chunks/calcul-ette-5.6.0/000.bin"
    ]
  },
  "/purio-1.8.0.ipa": {
    "size": 4502862,
    "filename": "purio-1.8.0.ipa",
    "chunks": [
      "/cdn-chunks/purio-1.8.0/000.bin"
    ]
  }
};

function parseRange(header, total) {
  if (!header) return null;
  const m = /^bytes=(\d*)-(\d*)$/.exec(header.trim());
  if (!m) return "invalid";
  if (m[1] === "" && m[2] === "") return "invalid";
  let start, end;
  if (m[1] === "") {
    const suffix = Number(m[2]);
    if (!Number.isFinite(suffix) || suffix <= 0) return "invalid";
    start = Math.max(0, total - suffix);
    end = total - 1;
  } else {
    start = Number(m[1]);
    end = m[2] === "" ? total - 1 : Math.min(Number(m[2]), total - 1);
  }
  if (!Number.isFinite(start) || !Number.isFinite(end) || start < 0 || start > end || start >= total) return "invalid";
  return { start, end };
}

function textResponse(status, text, extra) {
  const headers = { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" };
  if (extra) for (const k of Object.keys(extra)) headers[k] = extra[k];
  return new Response(text, { status, headers });
}

async function serveIpa(request, env, meta) {
  if (request.method !== "GET" && request.method !== "HEAD") {
    return textResponse(405, "Methode non autorisee\n", { "Allow": "GET, HEAD" });
  }
  const total = meta.size;
  const range = parseRange(request.headers.get("Range"), total);
  if (range === "invalid") {
    return textResponse(416, "Plage invalide\n", { "Content-Range": "bytes */" + total, "Accept-Ranges": "bytes" });
  }
  const start = range ? range.start : 0;
  const end = range ? range.end : total - 1;
  const status = range ? 206 : 200;
  const headers = {
    "Content-Type": "application/octet-stream",
    "Content-Disposition": 'attachment; filename="' + meta.filename + '"',
    "Accept-Ranges": "bytes",
    "Content-Length": String(end - start + 1),
    "Cache-Control": "public, max-age=3600"
  };
  if (range) headers["Content-Range"] = "bytes " + start + "-" + end + "/" + total;
  if (request.method === "HEAD") return new Response(null, { status, headers });
  const chunks = meta.chunks;
  const first = Math.floor(start / CHUNK_SIZE);
  const last = Math.floor(end / CHUNK_SIZE);
  let index = first;
  const stream = new ReadableStream({
    async pull(controller) {
      if (index > last) { controller.close(); return; }
      const i = index++;
      try {
        const chunkUrl = new URL(chunks[i], request.url).toString();
        const res = await env.ASSETS.fetch(new Request(chunkUrl, { method: "GET" }));
        if (!res.ok) throw new Error("chunk " + i + " HTTP " + res.status);
        const buf = new Uint8Array(await res.arrayBuffer());
        const chunkBase = i * CHUNK_SIZE;
        const from = Math.max(0, start - chunkBase);
        const to = Math.min(buf.length, end + 1 - chunkBase);
        if (to > from) controller.enqueue(buf.slice(from, to));
        if (index > last) controller.close();
      } catch (err) {
        controller.error(err);
      }
    }
  });
  return new Response(stream, { status, headers });
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const pathname = url.pathname;
    if (pathname.startsWith("/cdn-chunks/")) {
      return textResponse(404, "Not found\n");
    }
    if (pathname.startsWith("/guest/")) {
      return textResponse(404, "Not found\n");
    }
    if (Object.prototype.hasOwnProperty.call(IPA_FILES, pathname)) {
      return serveIpa(request, env, IPA_FILES[pathname]);
    }
    if (pathname.endsWith(".ipa")) {
      return textResponse(404, "IPA inconnue : seules les dernieres versions sont hebergees ici.\n");
    }
    return env.ASSETS.fetch(request);
  }
};
