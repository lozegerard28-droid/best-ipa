//
//  RemoteWebUI.swift
//  Note's (StikKit)
//
//  Interface web « /remote » du serveur local (2.11.0) — servie par
//  AutomationServer sur http://127.0.0.1:8200/remote (cet iPhone uniquement).
//  Page autonome (HTML + CSS + JS, aucun fichier externe) :
//  - capture d'écran en direct (GET /screenshot.png) ;
//  - contrôle : ouvrir une app, fermer un processus, attendre, capture, orientation ;
//  - enregistrement de macro : la case « Enregistrer la macro » ajoute chaque
//    action au brouillon (notes.macro/1), puis « Enregistrer la macro » l'envoie
//    au serveur (macro.save) ; lancer / arrêter (macro.run / macro.stop) ;
//  - état de la survie multi-instance (survie.state).
//
//  Le jeton se lit dans l'URL (?token=…) ou se saisit une fois (mémorisé dans
//  le stockage local de Safari). Toutes les requêtes /rpc et /screenshot.png
//  l'envoient dans l'en-tête X-Notes-Token.
//

import Foundation

enum RemoteWebUI {
    /// Marqueur vérifié par la CI (présence dans le binaire du framework).
    static let marker = "NOTES_REMOTE_UI_V1"

    static let html: String = #"""
<!doctype html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="robots" content="noindex">
<title>Note's — /remote</title>
<style>
:root { color-scheme: light dark; --bg:#0f1115; --card:#181b22; --line:#2a2f3a; --fg:#eef1f6; --mut:#9aa4b2; --acc:#ff8f0f; --ok:#3ecf6b; --err:#ff5d5d; }
@media (prefers-color-scheme: light) { :root { --bg:#f4f5f7; --card:#ffffff; --line:#dfe3ea; --fg:#141821; --mut:#5b6573; } }
* { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
body { margin:0 auto; max-width:720px; padding:12px 12px 44px; font:15px/1.4 -apple-system, system-ui, sans-serif; background:var(--bg); color:var(--fg); }
header { display:flex; align-items:center; justify-content:space-between; margin:4px 2px 12px; }
h1 { font-size:20px; margin:0; } h1 small { color:var(--acc); font-weight:600; }
h2 { font-size:15px; margin:0 0 8px; }
.card { background:var(--card); border:1px solid var(--line); border-radius:14px; padding:12px; margin-bottom:12px; }
.row { display:flex; gap:8px; align-items:center; flex-wrap:wrap; }
button { font:inherit; font-weight:600; border-radius:10px; border:1px solid var(--line); background:transparent; color:var(--fg); padding:9px 12px; cursor:pointer; }
button.primary { background:var(--acc); border-color:var(--acc); color:#1a1206; }
button.danger { color:var(--err); border-color:var(--err); }
button:disabled { opacity:.45; }
input, select { font:inherit; color:var(--fg); background:var(--bg); border:1px solid var(--line); border-radius:10px; padding:8px 10px; min-width:0; }
label.chk { display:flex; gap:6px; align-items:center; color:var(--mut); }
#shot { display:block; width:100%; border-radius:10px; border:1px solid var(--line); background:#000; margin-top:8px; min-height:48px; }
.mut { color:var(--mut); font-size:13px; margin:6px 0 0; }
.pill { font-size:12px; padding:2px 8px; border-radius:999px; border:1px solid var(--line); color:var(--mut); white-space:nowrap; }
.pill.on { color:var(--ok); border-color:var(--ok); }
.pill.off { color:var(--err); border-color:var(--err); }
ol#steps { margin:8px 0 0; padding-left:22px; } ol#steps li { margin:3px 0; } ol#steps button { padding:1px 7px; font-size:12px; margin-left:6px; }
pre { white-space:pre-wrap; word-break:break-word; font-size:12px; margin:8px 0 0; color:var(--mut); font-family: ui-monospace, Menlo, monospace; }
.toast { position:fixed; left:50%; bottom:18px; transform:translateX(-50%); background:#222; color:#fff; padding:8px 14px; border-radius:10px; opacity:0; transition:opacity .2s; pointer-events:none; font-size:13px; max-width:90vw; text-align:center; }
.toast.show { opacity:.95; }
.hidden { display:none !important; }
.rec-on { color:var(--err); }
#btnTerminate { margin-left:0; }
</style>
</head>
<body>
<header><h1>Note's <small>iCTRL · /remote</small></h1><span id="state" class="pill">…</span></header>

<section id="auth" class="card hidden">
  <h2>Jeton du serveur local</h2>
  <p class="mut">Le jeton est affiché dans Note's : Outils › Contrôle à distance (iCTRL) › Jeton local. Il est mémorisé sur cet appareil après la première connexion.</p>
  <div class="row" style="margin-top:8px"><input id="tokenIn" type="password" placeholder="jeton" autocomplete="off" autocapitalize="off" spellcheck="false" style="flex:1 1 160px"><button id="tokenGo" class="primary">Ouvrir</button></div>
</section>

<main id="main" class="hidden">
  <div class="card">
    <div class="row"><h2 style="flex:1;margin:0">Écran</h2><label class="chk"><input id="autoShot" type="checkbox" checked> direct</label><button id="btnShot">Rafraîchir</button></div>
    <img id="shot" alt="Capture de l'écran">
    <p id="shotInfo" class="mut"></p>
  </div>

  <div class="card">
    <h2>Contrôle de l'iPhone</h2>
    <p class="mut">Chaque bouton agit tout de suite sur l'iPhone. Coche « Enregistrer la macro » pour que chaque action s'ajoute à la macro en cours.</p>
    <div class="row" style="margin:8px 0">
      <label class="chk"><input id="rec" type="checkbox"> <b>Enregistrer la macro</b></label>
      <span id="recCount" class="mut" style="margin:0"></span>
    </div>
    <div class="row" style="margin-bottom:8px">
      <select id="apps" aria-label="Applications" style="flex:1 1 160px"></select>
      <button id="btnLaunch" class="primary">Ouvrir l'app</button>
      <label class="chk"><input id="killFirst" type="checkbox"> relancer si ouverte</label>
      <button id="btnApps">Lister les apps</button>
    </div>
    <div class="row" style="margin-bottom:8px">
      <select id="procs" aria-label="Processus" style="flex:1 1 160px"></select>
      <button id="btnProcs">Actualiser</button>
      <button id="btnTerminate" class="danger">Fermer le processus</button>
    </div>
    <div class="row">
      <input id="waitSec" type="number" inputmode="decimal" min="0" max="3600" step="0.5" value="2" style="width:84px"> <span class="mut" style="margin:0">secondes</span>
      <button id="btnWait">Ajouter « attendre »</button>
      <button id="btnShotStep">Prendre une capture</button>
      <button id="btnOrient">Orientation</button>
    </div>
  </div>

  <div class="card">
    <h2>Macro <span id="recDot" class="rec-on hidden">● enregistrement</span></h2>
    <div class="row" style="margin-bottom:8px">
      <input id="macroName" placeholder="Nom de la macro" style="flex:1 1 150px" autocapitalize="off" autocomplete="off">
      <input id="repeat" type="number" min="1" value="1" style="width:70px"> <span class="mut" style="margin:0">fois</span>
      <label class="chk"><input id="loop" type="checkbox"> en boucle</label>
    </div>
    <ol id="steps"></ol>
    <p id="stepsEmpty" class="mut">Aucune étape. Coche « Enregistrer la macro » puis utilise les boutons de contrôle ci-dessus : chaque action s'ajoute ici.</p>
    <div class="row" style="margin-top:8px">
      <button id="btnSave" class="primary">Enregistrer la macro</button>
      <button id="btnNew">Nouvelle</button>
      <button id="btnRun">Lancer la macro</button>
      <button id="btnStop" class="danger">Arrêter</button>
    </div>
    <pre id="log"></pre>
  </div>

  <div class="card">
    <h2>Macros enregistrées</h2>
    <div class="row"><select id="saved" style="flex:1 1 170px"></select><button id="btnLoad">Charger</button><button id="btnRunSaved">Lancer</button><button id="btnDeleteSaved" class="danger">Supprimer</button></div>
    <p id="savedInfo" class="mut"></p>
  </div>

  <div class="card">
    <h2>Survie multi-instance</h2>
    <pre id="survie"></pre>
  </div>
</main>
<div id="toast" class="toast"></div>
<script>
/* NOTES_REMOTE_UI_V1 */
(function () {
  "use strict";
  var q = new URLSearchParams(location.search);
  var token = q.get("token") || localStorage.getItem("notesToken") || "";
  var draft = { name: "", repeatCount: 1, loop: false, steps: [] };
  var recording = false;
  var pollTimer = null;
  var shotTimer = null;
  var retryTimer = null;
  function $(id) { return document.getElementById(id); }
  function toast(msg) {
    var t = $("toast"); t.textContent = msg; t.classList.add("show");
    clearTimeout(toast._t); toast._t = setTimeout(function () { t.classList.remove("show"); }, 1900);
  }
  function setState(on, text) {
    var s = $("state"); s.textContent = text || (on ? "en ligne" : "hors ligne");
    s.className = "pill " + (on ? "on" : "off");
  }
  function rpc(method, params) {
    return fetch("/rpc", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Notes-Token": token },
      body: JSON.stringify({ id: Date.now(), method: method, params: params || {} })
    }).then(function (r) {
      return r.json().then(function (j) { return { status: r.status, body: j }; });
    }).then(function (x) {
      if (x.status === 401) { throw new Error("jeton invalide"); }
      if (x.body && x.body.error) { throw new Error((x.body.error && x.body.error.message) || "erreur"); }
      if (!x.body || !("result" in x.body)) { throw new Error("réponse invalide"); }
      return x.body.result;
    });
  }
  function fail(e) {
    var msg = (e && e.message) ? e.message : "erreur";
    toast("Erreur : " + msg);
    if (msg.indexOf("jeton") >= 0) { setState(false, "jeton refusé"); showAuth(); }
  }
  function showAuth() {
    $("auth").classList.remove("hidden"); $("main").classList.add("hidden"); $("tokenIn").value = token;
    if (!retryTimer) { setState(false, "jeton requis"); }
  }
  function showMain() { $("auth").classList.add("hidden"); $("main").classList.remove("hidden"); }

  /* ---- Brouillon de macro ---- */
  function describeStep(s) {
    if (s.action === "launch") return "Ouvrir l'app " + (s.bundleId || "?");
    if (s.action === "terminate") return "Fermer le processus " + (s.pid || "?");
    if (s.action === "wait") return "Attendre " + (s.seconds != null ? s.seconds : "?") + " s";
    if (s.action === "screenshot") return "Capture d'écran";
    return String(s.action || "?");
  }
  function updateDraftUI() {
    var ol = $("steps"); ol.innerHTML = "";
    draft.steps.forEach(function (s, i) {
      var li = document.createElement("li"); li.textContent = describeStep(s);
      var b = document.createElement("button"); b.type = "button"; b.textContent = "retirer";
      b.onclick = function () { draft.steps.splice(i, 1); updateDraftUI(); };
      li.appendChild(b); ol.appendChild(li);
    });
    $("stepsEmpty").classList.toggle("hidden", draft.steps.length > 0);
    $("recCount").textContent = draft.steps.length ? (draft.steps.length + " étape(s)") : "";
    $("recDot").classList.toggle("hidden", !recording);
    $("rec").checked = recording;
  }
  function record(step) {
    if (!recording) return;
    draft.steps.push(step); updateDraftUI(); toast("Étape enregistrée (" + draft.steps.length + ")");
  }

  /* ---- Capture d'écran ---- */
  function takeShot() {
    if (!token) return;
    $("shot").src = "/screenshot.png?token=" + encodeURIComponent(token) + "&t=" + Date.now();
    $("shotInfo").textContent = "Capture demandée…";
  }
  function planShot() {
    if (shotTimer) { clearInterval(shotTimer); shotTimer = null; }
    if ($("autoShot").checked) shotTimer = setInterval(takeShot, 4000);
  }

  /* ---- Listes ---- */
  function loadApps() {
    return rpc("apps.list").then(function (res) {
      var sel = $("apps"), cur = sel.value; sel.innerHTML = "";
      (res.apps || []).forEach(function (a) {
        var o = document.createElement("option"); o.value = a.bundle_id;
        o.textContent = (a.name || a.bundle_id) + (a.system ? " (système)" : ""); sel.appendChild(o);
      });
      if (cur) sel.value = cur;
    });
  }
  function loadProcesses() {
    return rpc("processes.list").then(function (res) {
      var sel = $("procs"), cur = sel.value; sel.innerHTML = "";
      (res.processes || []).forEach(function (p) {
        var o = document.createElement("option"); o.value = String(p.pid);
        var parts = String(p.executable || "").split("/");
        o.textContent = parts[parts.length - 1] + " · " + p.pid; sel.appendChild(o);
      });
      if (cur) sel.value = cur;
    });
  }

  /* ---- Actions de contrôle ---- */
  function doLaunch() {
    var id = $("apps").value; if (!id) { toast("Choisis une app"); return; }
    rpc("app.launch", { bundle_id: id, kill_existing: $("killFirst").checked }).then(function (r) {
      toast("Lancée (PID " + r.pid + ")"); record({ action: "launch", bundleId: id });
    }).catch(fail);
  }
  function doTerminate() {
    var pid = parseInt($("procs").value, 10); if (!pid) { toast("Choisis un processus"); return; }
    rpc("app.terminate", { pid: pid }).then(function () {
      toast("Processus " + pid + " fermé"); record({ action: "terminate", pid: pid });
    }).catch(fail);
  }
  function doWait() {
    var s = parseFloat($("waitSec").value);
    if (isNaN(s) || s < 0 || s > 3600) { toast("Durée invalide (0 à 3600 s)"); return; }
    if (!recording) { toast("Coche « Enregistrer la macro » pour ajouter l'attente"); return; }
    record({ action: "wait", seconds: s });
  }
  function doShotStep() {
    rpc("screenshot").then(function (r) {
      toast("Capture " + (r.width || "?") + "×" + (r.height || "?"));
      record({ action: "screenshot" });
    }).catch(fail);
  }
  function doOrient() {
    rpc("orientation.get").then(function (r) { toast("Orientation : " + r.label); }).catch(fail);
  }

  /* ---- Macros ---- */
  function refreshSaved(select) {
    return rpc("macro.list").then(function (res) {
      var sel = $("saved"), cur = select || sel.value; sel.innerHTML = "";
      (res.macros || []).forEach(function (m) {
        var o = document.createElement("option"); o.value = m.name;
        o.textContent = m.name + " · " + m.steps + " étape(s) · " + (m.loop ? "boucle" : "×" + m.repeat); sel.appendChild(o);
      });
      if (cur) sel.value = cur;
      $("savedInfo").textContent = res.count ? (res.count + " macro(s) enregistrée(s).") : "Aucune macro enregistrée.";
    });
  }
  function saveMacro() {
    var name = ($("macroName").value || "").trim();
    if (!name) { toast("Donne un nom à la macro"); return; }
    if (!draft.steps.length) { toast("Aucune étape : active Enregistrer puis utilise les boutons"); return; }
    var macro = {
      format: "notes.macro/1", name: name,
      repeatCount: Math.max(1, parseInt($("repeat").value, 10) || 1),
      loop: $("loop").checked, steps: draft.steps
    };
    rpc("macro.save", { macro: macro }).then(function (r) {
      draft.name = r.saved; toast("Macro « " + r.saved + " » enregistrée"); return refreshSaved(r.saved);
    }).catch(fail);
  }
  function loadSaved() {
    var name = $("saved").value; if (!name) return;
    rpc("macro.get", { name: name }).then(function (r) {
      var m = r.macro || {};
      draft = {
        name: m.name || name, repeatCount: m.repeatCount || 1, loop: !!m.loop,
        steps: (m.steps || []).map(function (s) { return Object.assign({}, s); })
      };
      $("macroName").value = draft.name; $("repeat").value = draft.repeatCount; $("loop").checked = draft.loop;
      updateDraftUI(); toast("Macro « " + draft.name + " » chargée dans l'éditeur");
    }).catch(fail);
  }
  function newMacro() {
    draft = { name: "", repeatCount: 1, loop: false, steps: [] };
    $("macroName").value = ""; $("repeat").value = 1; $("loop").checked = false;
    updateDraftUI();
  }
  function deleteSaved() {
    var name = $("saved").value; if (!name) return;
    rpc("macro.delete", { name: name }).then(function () { toast("Macro « " + name + " » supprimée"); return refreshSaved(); }).catch(fail);
  }
  function runNamed(name) {
    if (!name) { toast("Aucune macro"); return; }
    rpc("macro.run", { name: name }).then(function (r) { toast("Macro « " + r.started + " » lancée"); }).catch(fail);
  }
  function runDraft() {
    var name = ($("macroName").value || "").trim();
    if (!name) { toast("Nomme et enregistre d'abord la macro"); return; }
    runNamed(name);
  }

  /* ---- État (journal + survie) ---- */
  function poll() {
    if (!token) return;
    rpc("macro.status").then(function (st) {
      var tail = (st.log_tail || []).slice(-6).join("\n");
      $("log").textContent = (st.running ? ("▶ " + (st.name || "") + " — itération " + st.iteration + "\n") : "") + tail;
      return rpc("survie.state");
    }).then(function (sv) {
      var lines = [];
      lines.push("Variante : " + (sv.variant_label || sv.variant));
      lines.push("Registre : " + (sv.registry || "?"));
      if (sv.active) {
        lines.push("Session : " + (sv.kind || "?") + " — pilote " + (sv.owner || "?") + " — rôle " + (sv.role || "?"));
      } else {
        lines.push("Session : aucune");
      }
      if (sv.peers && sv.peers.length) lines.push("Secours actifs : " + sv.peers.join(", "));
      if (sv.last_event) lines.push(sv.last_event);
      $("survie").textContent = lines.join("\n");
    }).catch(function (e) { fail(e); });
  }

  /* ---- Connexion ---- */
  function connect() {
    if (!token) { showAuth(); return; }
    if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
    rpc("device.status").then(function (st) {
      localStorage.setItem("notesToken", token);
      showMain();
      setState(true, "en ligne · " + (st.variant_label || st.variant || "") + " " + (st.version || "") + " (" + (st.build || "") + ")");
      $("macroName").value = draft.name; updateDraftUI();
      loadApps().catch(function () {});
      loadProcesses().catch(function () {});
      refreshSaved().catch(function () {});
      takeShot(); planShot();
      if (!pollTimer) pollTimer = setInterval(poll, 2500);
      poll();
    }).catch(function (e) {
      if (e && /jeton/.test(e.message || "")) { showAuth(); return; }
      setState(false, "hors ligne — Note's est-il ouvert ?");
      retryTimer = setTimeout(connect, 2500);
    });
  }

  /* ---- Événements ---- */
  $("tokenGo").onclick = function () {
    token = ($("tokenIn").value || "").trim();
    if (!token) { toast("Jeton vide"); return; }
    connect();
  };
  $("btnShot").onclick = takeShot;
  $("autoShot").onchange = planShot;
  $("shot").onload = function () {
    $("shotInfo").textContent = "Capture " + $("shot").naturalWidth + "×" + $("shot").naturalHeight + " px — " + new Date().toLocaleTimeString();
  };
  $("shot").onerror = function () { $("shotInfo").textContent = "Capture impossible (serveur arrêté ou jeton refusé)."; };
  $("rec").onchange = function () { recording = $("rec").checked; updateDraftUI(); if (recording) toast("Enregistrement activé"); };
  $("btnLaunch").onclick = doLaunch;
  $("btnApps").onclick = function () { loadApps().then(function () { toast("Apps chargées"); }).catch(fail); };
  $("btnProcs").onclick = function () { loadProcesses().then(function () { toast("Processus chargés"); }).catch(fail); };
  $("btnTerminate").onclick = doTerminate;
  $("btnWait").onclick = doWait;
  $("btnShotStep").onclick = doShotStep;
  $("btnOrient").onclick = doOrient;
  $("btnSave").onclick = saveMacro;
  $("btnNew").onclick = newMacro;
  $("btnRun").onclick = runDraft;
  $("btnStop").onclick = function () { rpc("macro.stop").then(function () { toast("Arrêt demandé"); }).catch(fail); };
  $("btnLoad").onclick = loadSaved;
  $("btnRunSaved").onclick = function () { runNamed($("saved").value); };
  $("btnDeleteSaved").onclick = deleteSaved;

  updateDraftUI();
  connect();
})();
</script>
</body>
</html>
"""#
}
