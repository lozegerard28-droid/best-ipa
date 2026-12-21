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
    <h2>iCTRL — touchers, arbre, saisie <span id="icPill" class="pill">…</span></h2>
    <p class="mut">Le moteur iCTRL (runner XCUITest « iCTRLUITests-Runner », projet iCTRL, OpenMinis) est INCLUS dans Note's. Au premier lancement, Note's ouvre SideStore tout seul : appuie sur « Install » (iOS impose que le moteur soit une app XCUITest signée à part). Au retour, Note's monte la DDI, démarre le moteur iCTRL et lance l'association automatiquement (appuie sur « Autoriser » dans la notification sur l'iPhone). Mode runner (SP-1) : le moteur tourne déjà dans Note's, rien à installer — appuie sur « Associer » (ou attends l'association automatique) puis « Autoriser ». Les boutons ci-dessous restent là pour recommencer à la main : « Installer le moteur » (SideStore), « Monter la DDI » (tunnel de Note's), « Démarrer le moteur iCTRL », « Associer ». iOS ne donne ces droits qu'à ce runner, jamais à Note's : Note's le relaie par ictrl.call. Touche ou glisse dans le cadre : le geste est envoyé à la même place sur l'écran.</p>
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
    <div id="icPad" class="pad">Touchez ici : un toucher, ou glissez pour un glissement</div>
    <div class="row" style="margin:8px 0">
      <input id="icText" placeholder="Texte à écrire dans le champ actif" style="flex:1 1 140px" autocapitalize="off" autocomplete="off" spellcheck="false">
      <button id="btnIcType" class="primary">Écrire</button>
      <button id="btnIcHome">Maison</button>
    </div>
    <div class="row">
      <button id="btnIcTree">Lire l'arbre d'accessibilité</button>
      <button id="btnIcClearTree">Effacer</button>
    </div>
    <pre id="icTree"></pre>
    <div class="row" style="margin-top:6px"><button id="btnCopyTree">Copier l'arbre</button></div>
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
    <div class="row" style="margin-top:6px"><button id="btnCopyLog">Copier le journal</button></div>
  </div>

  <div class="card">
    <h2>Macros enregistrées</h2>
    <div class="row"><select id="saved" style="flex:1 1 170px"></select><button id="btnLoad">Charger</button><button id="btnRunSaved">Lancer</button><button id="btnDeleteSaved" class="danger">Supprimer</button></div>
    <p id="savedInfo" class="mut"></p>
  </div>

  <div class="card">
    <h2>Survie multi-instance</h2>
    <pre id="survie"></pre>
    <div class="row" style="margin-top:6px"><button id="btnCopySurvie">Copier l'état</button></div>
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
    if (s.action === "ictrl") return "iCTRL " + (s.method || "?") + (s.params && s.params !== "{}" ? " " + s.params : "");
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
  function icSendGesture(start, end) {
    var dist = Math.hypot(end.px - start.px, end.py - start.py);
    if (dist < 10) {
      var tp = { x: start.x, y: start.y };
      icCall("tap", tp).then(function (r) {
        toast("Toucher " + tp.x + "," + tp.y + (r.message ? " — " + r.message : ""));
        record({ action: "ictrl", method: "tap", params: JSON.stringify(tp) });
      }).catch(fail);
    } else {
      var dp = { from_x: start.x, from_y: start.y, to_x: end.x, to_y: end.y, duration: 0.4 };
      icCall("drag", dp).then(function (r) {
        toast("Glissement " + start.x + "," + start.y + " → " + end.x + "," + end.y + (r.message ? " — " + r.message : ""));
        record({ action: "ictrl", method: "drag", params: JSON.stringify(dp) });
      }).catch(fail);
    }
  }
  function icType() {
    var text = $("icText").value || "";
    if (!text) { toast("Texte vide"); return; }
    icCall("type", { text: text }).then(function (r) {
      toast("Texte écrit" + (r.message ? " — " + r.message : "")); $("icText").value = "";
      record({ action: "ictrl", method: "type", params: JSON.stringify({ text: text }) });
    }).catch(fail);
  }
  function icHome() {
    icCall("home", {}).then(function (r) {
      toast("Maison" + (r.message ? " — " + r.message : ""));
      record({ action: "ictrl", method: "home", params: "{}" });
    }).catch(fail);
  }
  function icTree() {
    $("icTree").textContent = "Lecture de l'arbre d'accessibilité…";
    icCall("page_source", { max_elements: 400 }).then(function (r) {
      $("icTree").textContent = r.source || JSON.stringify(r);
      record({ action: "ictrl", method: "page_source", params: "{}" });
    }).catch(function (e) { $("icTree").textContent = ""; fail(e); });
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

  /* ---- iCTRL : pavé tactile + boutons ---- */
  var icPadDown = null;
  $("icPad").addEventListener("pointerdown", function (ev) {
    ev.preventDefault();
    icPadDown = icPadEvent(ev);
    try { $("icPad").setPointerCapture(ev.pointerId); } catch (e) {}
  });
  $("icPad").addEventListener("pointerup", function (ev) {
    if (!icPadDown) return;
    var start = icPadDown; icPadDown = null;
    icSendGesture(start, icPadEvent(ev));
  });
  $("icPad").addEventListener("pointercancel", function () { icPadDown = null; });
  $("btnIcProbe").onclick = icProbe;
  $("btnIcInstall").onclick = icInstall;
  $("btnIcMount").onclick = icMount;
  $("btnIcStart").onclick = icStart;
  $("btnIcPair").onclick = icPair;
  $("btnIcType").onclick = icType;
  $("btnIcHome").onclick = icHome;
  $("btnIcTree").onclick = icTree;
  $("btnIcClearTree").onclick = function () { $("icTree").textContent = ""; };

  /* ---- Copier : arbre, journal de macro, état de survie ---- */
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
  $("btnCopySurvie").onclick = function () { copyText($("survie").textContent, "état de survie"); };

  updateDraftUI();
  connect();
})();
</script>
</body>
</html>
"""#
}
