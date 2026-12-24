//
//  RemoteWebUI.swift
//  Note's (StikKit)
//
//  Interface web « /remote » du serveur local (2.11.0) — servie par
//  AutomationServer sur http://127.0.0.1:<port>/remote (8201 pour Note's ;
//  8211/8221/8231 pour les autres variantes) et, depuis 3.5.3, sur le Wi-Fi
//  pour un ordinateur du même réseau (http://<ip de l'iPhone>:<port>/remote).
//  Page autonome (HTML + CSS + JS, aucun fichier externe) :
//  - capture d'écran en direct (GET /screenshot.png) ;
//  - contrôle : ouvrir une app, fermer un processus, attendre, capture, orientation ;
//  - iCTRL (3.1.0) : touchers, glissements, saisie et arbre d'accessibilité par
//    le moteur iCTRL (runner XCUITest installé à côté), relayé par ictrl.call ;
//    (3.2.0) runner embarqué dans Note's : « Installer le moteur » (ictrl.install
//    → SideStore) et « Monter la DDI » (ictrl.mount → tunnel StikKit) ;
//  - séquences (2.11.0, enrichi 3.9.0) : « ● Enregistrer » puis chaque action
//    (toucher, appui long, glissement, saisie, app, lien, attente, capture…)
//    s'ajoute au brouillon `notes.macro/1` avec la pause écoulée depuis la
//    précédente ; « ■ Arrêter » règle la pause entre répétitions ; « Enregistrer
//    la macro » l'envoie au serveur (macro.save) ; « ▶ Lancer la séquence »
//    répète N fois ou en boucle jusqu'à Stop (macro.run / macro.stop) ;
//    export/import JSON (fichier ou texte).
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
button.recording { background:var(--err); border-color:var(--err); color:#fff; }
input, select, textarea { font:inherit; color:var(--fg); background:var(--bg); border:1px solid var(--line); border-radius:10px; padding:8px 10px; min-width:0; }
textarea { font-family: ui-monospace, Menlo, monospace; font-size:12px; resize:vertical; }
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
.recbar { margin:8px 0 2px; }
#btnTerminate { margin-left:0; }
summary { cursor:pointer; }
/* 3.1.0 : pavé tactile iCTRL */
.pad { touch-action:none; user-select:none; -webkit-user-select:none; height:220px; border:1.5px dashed var(--line); border-radius:12px; display:flex; align-items:center; justify-content:center; text-align:center; color:var(--mut); font-size:13px; padding:8px; margin-top:8px; }
.pad:active { border-color:var(--acc); }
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
    <p class="mut">Chaque bouton agit tout de suite sur l'iPhone. Pendant l'enregistrement d'une séquence, chaque action s'ajoute au brouillon avec la pause écoulée depuis la précédente.</p>
    <div class="row" style="margin:8px 0">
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
    <h2>iCTRL — touchers, arbre, saisie <span id="icPill" class="pill">…</span></h2>
    <p class="mut">Le moteur iCTRL (runner XCUITest « iCTRLUITests-Runner », projet iCTRL, OpenMinis) est INCLUS dans Note's. Au premier lancement, Note's ouvre SideStore tout seul : appuie sur « Install » (iOS impose que le moteur soit une app XCUITest signée à part). Au retour, Note's monte la DDI, démarre le moteur iCTRL et lance l'association automatiquement (appuie sur « Autoriser » dans la notification sur l'iPhone). Mode runner (SP-1) : le moteur tourne déjà dans Note's, rien à installer — appuie sur « Associer » (ou attends l'association automatique) puis « Autoriser ». Les boutons ci-dessous restent là pour recommencer à la main : « Installer le moteur » (SideStore), « Monter la DDI » (tunnel de Note's), « Démarrer le moteur iCTRL », « Associer ». iOS ne donne ces droits qu'à ce runner, jamais à Note's : Note's le relaie par ictrl.call. Dans le cadre : un toucher (appui bref), un appui long (maintiens appuyé) ou un glissement (déplace le doigt) — le geste est envoyé à la même place sur l'écran.</p>
    <div class="row" style="margin:8px 0">
      <button id="btnIcInstall" class="primary">Installer le moteur</button>
      <button id="btnIcMount">Monter la DDI</button>
      <button id="btnIcStart">Démarrer le moteur iCTRL</button>
    </div>
    <div class="row" style="margin:8px 0">
      <button id="btnIcProbe">Chercher le moteur</button>
      <button id="btnIcPair" class="primary">Associer</button>
    </div>
    <p id="icInfo" class="mut"></p>
    <div id="icPad" class="pad">Touchez ici : toucher, appui long (maintiens) ou glissement</div>
    <div class="row" style="margin:8px 0">
      <input id="icText" placeholder="Texte à écrire dans le champ actif" style="flex:1 1 140px" autocapitalize="off" autocomplete="off" spellcheck="false">
      <label class="chk"><input id="icSubmit" type="checkbox"> Entrée</label>
      <button id="btnIcType" class="primary">Écrire</button>
      <button id="btnIcHome">Maison</button>
    </div>
    <div class="row" style="margin:8px 0">
      <input id="icUrl" placeholder="Lien ou URL (https://…, raccourci…)" style="flex:1 1 160px" autocapitalize="off" autocomplete="off" spellcheck="false">
      <button id="btnIcOpenUrl">Ouvrir le lien</button>
    </div>
    <div class="row">
      <button id="btnIcTree">Lire l'arbre d'accessibilité</button>
      <button id="btnIcClearTree">Effacer</button>
    </div>
    <pre id="icTree"></pre>
    <div class="row" style="margin-top:6px"><button id="btnCopyTree">Copier l'arbre</button></div>
  </div>

  <div class="card">
    <h2>Séquence à enregistrer <span id="recDot" class="rec-on hidden">● enregistrement</span></h2>
    <p class="mut">Appuie sur « ● Enregistrer », puis fais ta séquence : touche, maintiens ou glisse dans le pavé tactile, saisis du texte, ouvre une app ou un lien, attends… Chaque action s'ajoute avec la pause écoulée depuis la précédente. « ■ Arrêter » termine l'enregistrement et règle la pause entre répétitions.</p>
    <div class="row recbar">
      <button id="btnRec" class="primary">● Enregistrer</button>
      <button id="btnRecStop" disabled>■ Arrêter</button>
      <span id="recState" class="mut" style="margin:0"></span>
      <span id="recCount" class="mut" style="margin:0"></span>
    </div>
    <div class="row" style="margin:8px 0">
      <input id="macroName" placeholder="Nom de la séquence" style="flex:1 1 150px" autocapitalize="off" autocomplete="off">
    </div>
    <div class="row" style="margin-bottom:8px">
      <label class="mut" for="repeat" style="margin:0">Répéter</label>
      <input id="repeat" type="number" min="1" value="1" style="width:70px"> <span class="mut" style="margin:0">fois</span>
      <label class="chk"><input id="loop" type="checkbox"> en boucle jusqu'à Stop</label>
      <label class="mut" for="loopPause" style="margin:0">pause</label>
      <input id="loopPause" type="number" inputmode="decimal" min="0" max="3600" step="0.1" value="0" style="width:72px"> <span class="mut" style="margin:0">s entre répétitions</span>
    </div>
    <ol id="steps"></ol>
    <p id="stepsEmpty" class="mut">Aucune étape. Appuie sur « ● Enregistrer » puis utilise les boutons de contrôle et le pavé tactile ci-dessus : chaque action s'ajoute ici.</p>
    <div class="row" style="margin-top:8px">
      <button id="btnSave" class="primary">Enregistrer la macro</button>
      <button id="btnRun" class="primary">▶ Lancer la séquence</button>
      <button id="btnStop" class="danger">Arrêter</button>
      <button id="btnNew">Nouvelle</button>
    </div>
    <pre id="log"></pre>
    <div class="row" style="margin-top:6px"><button id="btnCopyLog">Copier le journal</button></div>
  </div>

  <div class="card">
    <h2>Séquences enregistrées</h2>
    <div class="row"><select id="saved" style="flex:1 1 170px"></select></div>
    <div class="row" style="margin-top:8px">
      <button id="btnLoad">Charger</button>
      <button id="btnRunSaved" class="primary">▶ Lancer</button>
      <button id="btnExport">Exporter (.json)</button>
      <button id="btnCopySaved">Copier le JSON</button>
      <button id="btnDeleteSaved" class="danger">Supprimer</button>
    </div>
    <p id="savedInfo" class="mut"></p>
    <details style="margin-top:8px">
      <summary class="mut">Importer un JSON (fichier ou texte)</summary>
      <div class="row" style="margin-top:8px">
        <input id="importFile" type="file" accept=".json,application/json,text/plain" style="flex:1 1 170px">
        <button id="btnImportFile">Importer le fichier</button>
      </div>
      <textarea id="importText" placeholder='{"format":"notes.macro/1","name":"…","repeatCount":1,"loop":false,"steps":[…]}' style="width:100%;min-height:90px;margin-top:8px"></textarea>
      <div class="row" style="margin-top:8px"><button id="btnImportText">Importer le texte</button></div>
    </details>
  </div>

</main>
<div id="toast" class="toast"></div>
<script>
/* NOTES_REMOTE_UI_V1 */
(function () {
  "use strict";
  var q = new URLSearchParams(location.search);
  var token = q.get("token") || localStorage.getItem("notesToken") || "";
  var draft = { name: "", repeatCount: 1, loop: false, pauseBetweenLoops: 0, steps: [] };
  var recording = false;
  var lastActionAt = 0;
  var pollTimer = null;
  var shotTimer = null;
  var retryTimer = null;
  var icPadBusy = false;
  function $(id) { return document.getElementById(id); }
  function toast(msg) {
    var t = $("toast"); t.textContent = msg; t.classList.add("show");
    clearTimeout(toast._t); toast._t = setTimeout(function () { t.classList.remove("show"); }, 2200);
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
  function nowMs() { return (window.performance && performance.now) ? performance.now() : Date.now(); }
  function clamp(v, lo, hi) { return Math.min(hi, Math.max(lo, v)); }
  function round1(v) { return Math.round(v * 10) / 10; }
  function fmtSec(v) {
    var r = round1(v);
    return (r === Math.round(r)) ? String(Math.round(r)) : r.toFixed(1);
  }

  /* ---- Brouillon de séquence (notes.macro/1) ---- */
  function describeStep(s) {
    if (s.action === "launch") return "Ouvrir l'app " + (s.bundleId || "?");
    if (s.action === "terminate") return "Fermer le processus " + (s.pid || "?");
    if (s.action === "wait") return "Attendre " + (s.seconds != null ? s.seconds : "?") + " s";
    if (s.action === "screenshot") return "Capture d'écran";
    if (s.action === "ictrl") {
      var m = s.method || "?";
      var p = {};
      try { p = s.params ? JSON.parse(s.params) : {}; } catch (e) { p = {}; }
      if (m === "tap") return "Toucher " + p.x + ", " + p.y;
      if (m === "double_tap") return "Double toucher " + p.x + ", " + p.y;
      if (m === "long_press") return "Appui long " + p.x + ", " + p.y + (p.duration != null ? " (" + p.duration + " s)" : "");
      if (m === "drag") return "Glisser " + p.from_x + ", " + p.from_y + " → " + p.to_x + ", " + p.to_y + (p.duration != null ? " (" + p.duration + " s)" : "");
      if (m === "type") return "Écrire « " + (p.text || "") + " »" + (p.submit ? " + Entrée" : "");
      if (m === "home") return "Maison";
      if (m === "open_url") return "Ouvrir le lien " + (p.url || "?");
      return "iCTRL " + m + (s.params && s.params !== "{}" ? " " + s.params : "");
    }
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
    $("btnRec").disabled = recording;
    $("btnRecStop").disabled = !recording;
    $("btnRec").classList.toggle("recording", recording);
    if (recording) {
      $("recState").textContent = "enregistrement…";
    } else if (draft.pauseBetweenLoops > 0) {
      $("recState").textContent = "pause entre répétitions : " + fmtSec(draft.pauseBetweenLoops) + " s";
    } else {
      $("recState").textContent = "";
    }
  }
  /* Ajoute une étape au brouillon. startedAt = instant (performance.now) du
     début de l'action : la pause écoulée depuis la fin de l'action précédente
     devient une étape « wait » (0,35 s minimum). */
  function record(step, startedAt) {
    if (!recording) return;
    if (step.action !== "wait" && lastActionAt > 0 && typeof startedAt === "number") {
      var gap = (startedAt - lastActionAt) / 1000;
      if (gap >= 0.35) {
        draft.steps.push({ action: "wait", seconds: round1(clamp(gap, 0, 60)) });
      }
    }
    draft.steps.push(step);
    lastActionAt = nowMs();
    updateDraftUI();
    toast("Étape enregistrée (" + draft.steps.length + ")");
  }
  function startRecording() {
    if (recording) return;
    draft.steps = [];
    draft.pauseBetweenLoops = 0;
    $("loopPause").value = "0";
    recording = true;
    lastActionAt = nowMs();
    updateDraftUI();
    planShot();
    toast("Enregistrement démarré : chaque action s'ajoute avec sa pause");
  }
  function stopRecording() {
    if (!recording) return;
    recording = false;
    var tail = lastActionAt > 0 ? (nowMs() - lastActionAt) / 1000 : 0;
    if (tail >= 0.35) {
      draft.pauseBetweenLoops = round1(clamp(tail, 0, 60));
      $("loopPause").value = fmtSec(draft.pauseBetweenLoops);
    }
    updateDraftUI();
    planShot();
    toast("Enregistrement terminé : " + draft.steps.length + " étape(s)" + (draft.pauseBetweenLoops > 0 ? " · pause " + fmtSec(draft.pauseBetweenLoops) + " s" : ""));
  }

  /* ---- Capture d'écran ---- */
  function takeShot() {
    if (!token) return;
    $("shot").src = "/screenshot.png?token=" + encodeURIComponent(token) + "&t=" + Date.now();
    $("shotInfo").textContent = "Capture demandée…";
  }
  function planShot() {
    if (shotTimer) { clearInterval(shotTimer); shotTimer = null; }
    if ($("autoShot").checked) shotTimer = setInterval(takeShot, recording ? 2000 : 4000);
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
    var startedAt = nowMs();
    rpc("app.launch", { bundle_id: id, kill_existing: $("killFirst").checked }).then(function (r) {
      toast("Lancée (PID " + r.pid + ")"); record({ action: "launch", bundleId: id }, startedAt);
    }).catch(fail);
  }
  function doTerminate() {
    var pid = parseInt($("procs").value, 10); if (!pid) { toast("Choisis un processus"); return; }
    var startedAt = nowMs();
    rpc("app.terminate", { pid: pid }).then(function () {
      toast("Processus " + pid + " fermé"); record({ action: "terminate", pid: pid }, startedAt);
    }).catch(fail);
  }
  function doWait() {
    var s = parseFloat($("waitSec").value);
    if (isNaN(s) || s < 0 || s > 3600) { toast("Durée invalide (0 à 3600 s)"); return; }
    if (!recording) { toast("Appuie d'abord sur « ● Enregistrer » pour ajouter l'attente"); return; }
    draft.steps.push({ action: "wait", seconds: round1(s) });
    lastActionAt = nowMs();
    updateDraftUI(); toast("Attente ajoutée (" + fmtSec(s) + " s)");
  }
  function doShotStep() {
    var startedAt = nowMs();
    rpc("screenshot").then(function (r) {
      toast("Capture " + (r.width || "?") + "×" + (r.height || "?"));
      record({ action: "screenshot" }, startedAt);
    }).catch(fail);
  }
  function doOrient() {
    rpc("orientation.get").then(function (r) { toast("Orientation : " + r.label); }).catch(fail);
  }

  /* ---- iCTRL : touchers, saisie, arbre (relais vers le runner XCUITest) ---- */
  var ic = { found:false, paired:false, pairing:false, port:0, version:"", installed:false, message:"", bundled:false, installer:"", tunnel:false, ddi:false, ddiMounting:false, installMessage:"" };
  var icSize = { w:0, h:0 };
  function icApply(st) {
    if (!st) return;
    ic = { found: !!st.runner_found, paired: !!st.paired, pairing: !!st.pairing, port: st.port || 0,
           version: st.server_version || "", installed: !!st.runner_app_installed, message: st.message || "",
           bundled: !!st.bundled_runner, installer: st.installer || "", tunnel: !!st.tunnel_connected,
           ddi: !!st.ddi_mounted, ddiMounting: !!st.ddi_mounting, installMessage: st.install_message || "" };
    var pill = $("icPill"), info = $("icInfo");
    if (ic.pairing) { pill.textContent = "association…"; pill.className = "pill"; info.textContent = ic.message; return; }
    if (ic.found && ic.paired) {
      pill.textContent = "associé"; pill.className = "pill on";
      info.textContent = "Moteur iCTRL trouvé sur 127.0.0.1:" + ic.port + (ic.version ? " (serveur " + ic.version + ")" : "") + " · associé. Touchers, saisie et arbre prêts.";
      if (!icSize.w) icLoadSize();
    } else if (ic.found) {
      pill.textContent = "à associer"; pill.className = "pill off";
      info.textContent = "Moteur iCTRL trouvé sur 127.0.0.1:" + ic.port + " — appuie sur « Associer » puis sur « Autoriser » dans la notification sur l'iPhone.";
    } else {
      pill.textContent = "introuvable"; pill.className = "pill off";
      if (ic.installed) {
        info.textContent = "Runner iCTRL installé mais pas démarré : appuie sur « Démarrer le moteur iCTRL »" + (ic.ddi ? "." : (ic.tunnel ? " (la DDI n'est pas encore montée : « Monter la DDI »)." : " (monte d'abord la DDI : « Monter la DDI »)."));
      } else if (ic.bundled) {
        info.textContent = "Runner iCTRL pas encore installé (son IPA est incluse dans Note's) : appuie sur « Installer le moteur » (SideStore le signe et l'installe), puis « Monter la DDI » et « Démarrer le moteur iCTRL ».";
      } else {
        info.textContent = "Runner iCTRL absent du bundle de Note's.";
      }
      if (ic.installMessage) info.textContent += " " + ic.installMessage;
    }
  }
  function icLoadSize() {
    if (!ic.found || !ic.paired) return;
    rpc("ictrl.call", { method: "device_info", params: {} }).then(function (r) {
      var d = (r && r.result) || {};
      if (d.point_width && d.point_height) { icSize.w = d.point_width; icSize.h = d.point_height; }
    }).catch(function () {});
  }
  function icCall(method, params) {
    if (!ic.found || !ic.paired) {
      toast(ic.found ? "Associe d'abord le moteur iCTRL" : "Moteur iCTRL introuvable");
      return Promise.reject(new Error("moteur iCTRL non associé"));
    }
    return rpc("ictrl.call", { method: method, params: params || {} }).then(function (r) { return (r && r.result) || {}; });
  }
  function icRefresh() {
    return rpc("ictrl.status").then(function (st) { icApply(st); return st; }).catch(function () {});
  }
  function icProbe() {
    icRefresh().then(function (st) { if (st && st.runner_found) toast("Moteur iCTRL trouvé sur 127.0.0.1:" + st.port); else toast("Moteur iCTRL introuvable"); });
  }
  function icStart() {
    rpc("ictrl.start").then(function () { toast("Ouverture du moteur iCTRL — reviens dans /remote après son démarrage"); })
      .catch(function (e) { toast((e && e.message) || "Runner iCTRL absent"); });
  }
  function icInstall() {
    rpc("ictrl.install").then(function (r) { toast((r && r.message) || "Ouverture de SideStore pour installer le moteur iCTRL"); })
      .catch(function (e) { toast((e && e.message) || "Installation impossible (SideStore introuvable ?)"); });
  }
  function icMount() {
    rpc("ictrl.mount").then(function (r) { toast((r && r.message) || "Montage de la DDI lancé"); setTimeout(icRefresh, 5000); return icRefresh(); })
      .catch(function (e) { toast((e && e.message) || "Montage de la DDI impossible"); });
  }
  function icPair() {
    rpc("ictrl.pair", { client_name: "Note's /remote" }).then(function () { toast("Demande envoyée — autorise sur l'iPhone"); return icRefresh(); })
      .catch(function (e) { toast((e && e.message) || "Association impossible"); });
  }
  function icScreenSize() {
    var w = icSize.w, h = icSize.h;
    if (!w || !h) { w = window.screen.width; h = window.screen.height; }
    return { w: w, h: h };
  }
  function icPadEvent(ev) {
    var r = $("icPad").getBoundingClientRect();
    var fx = Math.min(1, Math.max(0, (ev.clientX - r.left) / r.width));
    var fy = Math.min(1, Math.max(0, (ev.clientY - r.top) / r.height));
    var size = icScreenSize();
    return { x: Math.round(fx * size.w), y: Math.round(fy * size.h), px: fx * r.width, py: fy * r.height };
  }
  function icSendGesture(start, end, heldSeconds) {
    if (!ic.found || !ic.paired) { toast(ic.found ? "Associe d'abord le moteur iCTRL" : "Moteur iCTRL introuvable"); return; }
    if (icPadBusy) { toast("Geste précédent en cours…"); return; }
    icPadBusy = true;
    function done() { icPadBusy = false; }
    var dist = Math.hypot(end.px - start.px, end.py - start.py);
    var hold = isFinite(heldSeconds) ? heldSeconds : 0;
    if (dist < 10) {
      if (hold >= 0.55) {
        var lp = { x: start.x, y: start.y, duration: round1(clamp(hold, 0.5, 5)) };
        icCall("long_press", lp).then(function (r) {
          done();
          toast("Appui long " + lp.x + "," + lp.y + " (" + lp.duration + " s)" + (r.message ? " — " + r.message : ""));
          record({ action: "ictrl", method: "long_press", params: JSON.stringify(lp) }, start.t);
        }).catch(function (e) { done(); fail(e); });
      } else {
        var tp = { x: start.x, y: start.y };
        icCall("tap", tp).then(function (r) {
          done();
          toast("Toucher " + tp.x + "," + tp.y + (r.message ? " — " + r.message : ""));
          record({ action: "ictrl", method: "tap", params: JSON.stringify(tp) }, start.t);
        }).catch(function (e) { done(); fail(e); });
      }
    } else {
      var dp = { from_x: start.x, from_y: start.y, to_x: end.x, to_y: end.y, duration: round1(clamp(hold, 0.1, 3)) };
      icCall("drag", dp).then(function (r) {
        done();
        toast("Glissement " + start.x + "," + start.y + " → " + end.x + "," + end.y + (r.message ? " — " + r.message : ""));
        record({ action: "ictrl", method: "drag", params: JSON.stringify(dp) }, start.t);
      }).catch(function (e) { done(); fail(e); });
    }
  }
  function icType() {
    var text = $("icText").value || "";
    if (!text) { toast("Texte vide"); return; }
    var startedAt = nowMs();
    var params = { text: text };
    if ($("icSubmit") && $("icSubmit").checked) params.submit = true;
    icCall("type", params).then(function (r) {
      toast("Texte écrit" + (r.message ? " — " + r.message : "")); $("icText").value = "";
      record({ action: "ictrl", method: "type", params: JSON.stringify(params) }, startedAt);
    }).catch(fail);
  }
  function icHome() {
    var startedAt = nowMs();
    icCall("home", {}).then(function (r) {
      toast("Maison" + (r.message ? " — " + r.message : ""));
      record({ action: "ictrl", method: "home", params: "{}" }, startedAt);
    }).catch(fail);
  }
  function icOpenUrl() {
    var url = ($("icUrl").value || "").trim();
    if (!url) { toast("Lien vide"); return; }
    if (!/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(url)) url = "https://" + url;
    var startedAt = nowMs();
    icCall("open_url", { url: url }).then(function (r) {
      toast("Lien ouvert" + (r.message ? " — " + r.message : ""));
      $("icUrl").value = "";
      record({ action: "ictrl", method: "open_url", params: JSON.stringify({ url: url }) }, startedAt);
    }).catch(fail);
  }
  function icTree() {
    $("icTree").textContent = "Lecture de l'arbre d'accessibilité…";
    icCall("page_source", { max_elements: 400 }).then(function (r) {
      $("icTree").textContent = r.source || JSON.stringify(r);
    }).catch(function (e) { $("icTree").textContent = ""; fail(e); });
  }

  /* ---- Séquences : enregistrement, répétition, import/export ---- */
  function refreshSaved(select) {
    return rpc("macro.list").then(function (res) {
      var sel = $("saved"), cur = select || sel.value; sel.innerHTML = "";
      (res.macros || []).forEach(function (m) {
        var o = document.createElement("option"); o.value = m.name;
        o.textContent = m.name + " · " + m.steps + " étape(s) · " + (m.loop ? "boucle" : "×" + m.repeat); sel.appendChild(o);
      });
      if (cur) sel.value = cur;
      $("savedInfo").textContent = res.count ? (res.count + " séquence(s) enregistrée(s).") : "Aucune séquence enregistrée.";
    });
  }
  function readDraftFromInputs() {
    draft.name = ($("macroName").value || "").trim();
    draft.repeatCount = Math.max(1, parseInt($("repeat").value, 10) || 1);
    draft.loop = $("loop").checked;
    var p = parseFloat($("loopPause").value);
    if (isNaN(p) || p < 0) p = 0;
    draft.pauseBetweenLoops = round1(clamp(p, 0, 3600));
  }
  function macroObject() {
    readDraftFromInputs();
    return {
      format: "notes.macro/1", name: draft.name,
      repeatCount: draft.repeatCount, loop: draft.loop,
      pauseBetweenLoops: draft.pauseBetweenLoops, steps: draft.steps
    };
  }
  function saveMacro() {
    return new Promise(function (resolve, reject) {
      var name = ($("macroName").value || "").trim();
      if (!name) { toast("Donne un nom à la séquence"); reject(new Error("nom vide")); return; }
      if (!draft.steps.length) { toast("Aucune étape : appuie sur « ● Enregistrer » puis fais ta séquence"); reject(new Error("aucune étape")); return; }
      var macro = macroObject();
      macro.name = name;
      rpc("macro.save", { macro: macro }).then(function (r) {
        draft.name = r.saved; $("macroName").value = r.saved;
        toast("Séquence « " + r.saved + " » enregistrée");
        refreshSaved(r.saved).then(function () { resolve(r.saved); }, function () { resolve(r.saved); });
      }).catch(function (e) { fail(e); reject(e); });
    });
  }
  function loadSaved() {
    var name = $("saved").value; if (!name) return;
    rpc("macro.get", { name: name }).then(function (r) {
      var m = r.macro || {};
      draft = {
        name: m.name || name, repeatCount: m.repeatCount || 1, loop: !!m.loop,
        pauseBetweenLoops: (typeof m.pauseBetweenLoops === "number") ? m.pauseBetweenLoops : 0,
        steps: (m.steps || []).map(function (s) { return Object.assign({}, s); })
      };
      recording = false;
      $("macroName").value = draft.name; $("repeat").value = draft.repeatCount; $("loop").checked = draft.loop;
      $("loopPause").value = fmtSec(draft.pauseBetweenLoops || 0);
      updateDraftUI(); toast("Séquence « " + draft.name + " » chargée dans l'éditeur");
    }).catch(fail);
  }
  function newMacro() {
    if (recording) recording = false;
    draft = { name: "", repeatCount: 1, loop: false, pauseBetweenLoops: 0, steps: [] };
    $("macroName").value = ""; $("repeat").value = 1; $("loop").checked = false; $("loopPause").value = "0";
    updateDraftUI();
  }
  function deleteSaved() {
    var name = $("saved").value; if (!name) return;
    rpc("macro.delete", { name: name }).then(function () { toast("Séquence « " + name + " » supprimée"); return refreshSaved(); }).catch(fail);
  }
  function runNamed(name) {
    if (!name) { toast("Aucune séquence"); return; }
    rpc("macro.run", { name: name }).then(function (r) { toast("Séquence « " + r.started + " » lancée"); }).catch(fail);
  }
  function runDraft() {
    if (recording) stopRecording();
    saveMacro().then(function (name) {
      rpc("macro.run", { name: name }).then(function (r) { toast("Séquence « " + r.started + " » lancée"); }).catch(fail);
    }).catch(function () {});
  }
  function exportSaved() {
    var name = $("saved").value; if (!name) { toast("Aucune séquence"); return; }
    rpc("macro.get", { name: name }).then(function (r) {
      var m = r.macro || {};
      var blob = new Blob([JSON.stringify(m, null, 2)], { type: "application/json" });
      var url = URL.createObjectURL(blob);
      var a = document.createElement("a");
      a.href = url; a.download = String(m.name || name).replace(/[\/:*?"<>| ]+/g, "_") + ".json";
      document.body.appendChild(a); a.click(); document.body.removeChild(a);
      setTimeout(function () { URL.revokeObjectURL(url); }, 2000);
      toast("Séquence exportée en JSON");
    }).catch(fail);
  }
  function copySaved() {
    var name = $("saved").value; if (!name) { toast("Aucune séquence"); return; }
    rpc("macro.get", { name: name }).then(function (r) {
      copyText(JSON.stringify(r.macro || {}, null, 2), "JSON de la séquence");
    }).catch(fail);
  }
  function importText(text) {
    var value = (text || "").trim();
    if (!value) { toast("JSON vide"); return; }
    var obj;
    try { obj = JSON.parse(value); } catch (e) { toast("JSON invalide : " + e.message); return; }
    if (!obj || typeof obj !== "object" || Array.isArray(obj)) { toast("JSON invalide : un objet notes.macro/1 est attendu"); return; }
    rpc("macro.save", { macro: obj }).then(function (r) {
      toast("Séquence « " + r.saved + " » importée");
      $("importText").value = "";
      return refreshSaved(r.saved);
    }).catch(fail);
  }
  function importFile() {
    var input = $("importFile");
    var file = input.files && input.files[0];
    if (!file) { toast("Choisis un fichier .json"); return; }
    var reader = new FileReader();
    reader.onload = function () { importText(String(reader.result || "")); };
    reader.onerror = function () { toast("Lecture du fichier impossible"); };
    reader.readAsText(file);
  }

  /* ---- État (journal + iCTRL) ---- */
  function poll() {
    if (!token) return;
    rpc("macro.status").then(function (st) {
      var head = "";
      if (st.running) {
        head = "▶ " + (st.name || "") + " — itération " + st.iteration + (st.total > 0 ? "/" + st.total : " (boucle)") + "\n";
      }
      var tail = (st.log_tail || []).slice(-6).join("\n");
      $("log").textContent = head + tail;
      return rpc("ictrl.status");
    }).then(function (st) {
      icApply(st);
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
  $("btnRec").onclick = startRecording;
  $("btnRecStop").onclick = function () { stopRecording(); };
  $("btnLaunch").onclick = doLaunch;
  $("btnApps").onclick = function () { loadApps().then(function () { toast("Apps chargées"); }).catch(fail); };
  $("btnProcs").onclick = function () { loadProcesses().then(function () { toast("Processus chargés"); }).catch(fail); };
  $("btnTerminate").onclick = doTerminate;
  $("btnWait").onclick = doWait;
  $("btnShotStep").onclick = doShotStep;
  $("btnOrient").onclick = doOrient;
  $("btnSave").onclick = function () { saveMacro().catch(function () {}); };
  $("btnNew").onclick = newMacro;
  $("btnRun").onclick = runDraft;
  $("btnStop").onclick = function () { rpc("macro.stop").then(function () { toast("Arrêt demandé"); }).catch(fail); };
  $("btnLoad").onclick = loadSaved;
  $("btnRunSaved").onclick = function () { runNamed($("saved").value); };
  $("btnDeleteSaved").onclick = deleteSaved;
  $("btnExport").onclick = exportSaved;
  $("btnCopySaved").onclick = copySaved;
  $("btnImportFile").onclick = importFile;
  $("btnImportText").onclick = function () { importText($("importText").value); };
  $("loop").onchange = function () { draft.loop = $("loop").checked; };
  $("repeat").onchange = function () {
    draft.repeatCount = Math.max(1, parseInt($("repeat").value, 10) || 1);
    $("repeat").value = draft.repeatCount;
  };
  $("loopPause").onchange = function () {
    var p = parseFloat($("loopPause").value);
    draft.pauseBetweenLoops = isNaN(p) ? 0 : round1(clamp(p, 0, 3600));
    $("loopPause").value = fmtSec(draft.pauseBetweenLoops);
    updateDraftUI();
  };

  /* ---- iCTRL : pavé tactile + boutons ---- */
  var icPadDown = null;
  $("icPad").addEventListener("pointerdown", function (ev) {
    ev.preventDefault();
    icPadDown = icPadEvent(ev);
    icPadDown.t = nowMs();
    try { $("icPad").setPointerCapture(ev.pointerId); } catch (e) {}
  });
  $("icPad").addEventListener("pointerup", function (ev) {
    if (!icPadDown) return;
    var start = icPadDown; icPadDown = null;
    var end = icPadEvent(ev);
    icSendGesture(start, end, (nowMs() - start.t) / 1000);
  });
  $("icPad").addEventListener("pointercancel", function () { icPadDown = null; });
  $("btnIcProbe").onclick = icProbe;
  $("btnIcInstall").onclick = icInstall;
  $("btnIcMount").onclick = icMount;
  $("btnIcStart").onclick = icStart;
  $("btnIcPair").onclick = icPair;
  $("btnIcType").onclick = icType;
  $("btnIcHome").onclick = icHome;
  $("btnIcOpenUrl").onclick = icOpenUrl;
  $("btnIcTree").onclick = icTree;
  $("btnIcClearTree").onclick = function () { $("icTree").textContent = ""; };

  /* ---- Copier : arbre, journal de séquence ---- */
  function copyText(text, label) {
    var value = (text || "").trim();
    if (!value) { toast("Rien à copier"); return; }
    function fallback() {
      var ta = document.createElement("textarea");
      ta.value = value; ta.style.position = "fixed"; ta.style.opacity = "0";
      document.body.appendChild(ta); ta.select();
      try { document.execCommand("copy"); toast("Copié : " + label); } catch (e) { toast("Copie impossible"); }
      document.body.removeChild(ta);
    }
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(value).then(function () { toast("Copié : " + label); }).catch(fallback);
    } else { fallback(); }
  }
  $("btnCopyTree").onclick = function () { copyText($("icTree").textContent, "arbre d'accessibilité"); };
  $("btnCopyLog").onclick = function () { copyText($("log").textContent, "journal"); };

  updateDraftUI();
  connect();
})();
</script>
</body>
</html>
"""#
}
