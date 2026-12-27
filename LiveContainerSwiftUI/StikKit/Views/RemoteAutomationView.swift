//
//  RemoteAutomationView.swift
//  Note's (StikKit)
//
//  Écran « Contrôle à distance (iCTRL) » de l'onglet Outils.
//  2.9.0 : sonde du socle natif — 2.9.1 : variantes installées —
//  2.10.0 : moteur, serveur local, macros.
//  2.11.0 : serveur local automatique + interface /remote (Safari).
//  3.1.0 : relais vers le moteur iCTRL (runner XCUITest installé à côté) :
//  touchers, glissements, saisie, arbre d'accessibilité ; port du serveur
//  local par variante (8201, 8211, 8221, 8231).
//  3.2.0 : runner iCTRL embarqué (IPA incluse, servie sur 127.0.0.1, installée
//  par SideStore en un bouton) + montage de la DDI par le tunnel de Note's.
//  3.3.0 : boutons refaits (tuiles pleine largeur / grille 2 colonnes, libellés
//  sur une ligne, plus de texte cassé verticalement) ; « Arrêter le serveur
//  local » fiable (serveur à écouteur unique) ; « Ouvrir /remote » et
//  « Installer le moteur iCTRL » attendent que le port écoute vraiment.
//  3.4.0 : installation automatique (ICTRLAutoSetup) — au premier lancement
//  Note's ouvre SideStore tout seul pour le runner embarqué, puis monte la
//  DDI, démarre le moteur et lance l'association dès qu'il est installé.
//  3.5.0 (SP-1, essai sans publication) : « Mode runner (SP-1) » — Note's
//  héberge lui-même le moteur iCTRL (session XCTest in-process + .xctest
//  officiel dans PlugIns/iCTRLUITests.xctest), une seule installation.
//  3.5.3 : accès depuis le réseau local (Wi-Fi) — /remote joignable depuis un
//  ordinateur du même réseau (lien affiché + « Copier le lien PC ») ; le port
//  de /remote (8201 pour Note's) est distingué de 8200 (moteur iCTRL).
//

import Combine
import SwiftUI
import UIKit

// MARK: - Boutons de l'écran (tuiles et barres pleine largeur)

/// Tuile carrée (icône au-dessus, libellé sur une ligne) pour la grille à 2 colonnes.
private struct AutomationTile: View {
    let title: String
    let systemImage: String
    var prominent = false
    var destructive = false
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .semibold))
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 62)
            .padding(.horizontal, 6)
            .foregroundColor(foreground)
            .background(background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
    }

    private var foreground: Color {
        if prominent { return .white }
        if destructive { return .red }
        return .accentColor
    }

    private var background: Color {
        if prominent { return .accentColor }
        if destructive { return Color.red.opacity(0.12) }
        return Color(.secondarySystemFill)
    }
}

/// Barre pleine largeur (icône + libellé à gauche) pour une action seule.
private struct AutomationBar: View {
    let title: String
    let systemImage: String
    var prominent = false
    var destructive = false
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .semibold))
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundColor(foreground)
            .background(background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
    }

    private var foreground: Color {
        if prominent { return .white }
        if destructive { return .red }
        return .accentColor
    }

    private var background: Color {
        if prominent { return .accentColor }
        if destructive { return Color.red.opacity(0.12) }
        return Color(.secondarySystemFill)
    }
}

private let automationGridColumns = [
    GridItem(.flexible(), spacing: 10),
    GridItem(.flexible(), spacing: 10),
]

private extension ICTRLRunnerMode.Phase {
    var color: Color {
        switch self {
        case .running: return .green
        case .failed: return .red
        case .idle: return .gray
        default: return .orange
        }
    }
}

// MARK: - Écran

struct RemoteAutomationView: View {
    @StateObject private var probe = RemoteAutomationProbe.shared
    @StateObject private var server = AutomationServer.shared
    @StateObject private var runner = AutomationMacroRunner.shared
    @StateObject private var integrated = NotesUIAutomation.shared
    @StateObject private var tunnel = TunnelManager.shared
    @StateObject private var mounting = MountingProgress.shared
    @State private var lastCapture: UIImage?
    @State private var actionMessage = ""
    @State private var isWorking = false

    var body: some View {
        List {
            Section(
                header: Text("Moteur intégré (tout dans Note's)"),
                footer: Text("Tout est intégré à Note's : aucune autre app à installer, ni SideStore, ni runner séparé. Note's ouvre lui-même la session d'automatisation auprès d'iOS (la DDI doit être montée : « Monter la DDI »), puis exécute les touchers, le double toucher, l'appui long, le glissement (par points ou par direction), le défilement page par page, la saisie, le bouton Maison, le lancement d'apps, l'ouverture de liens, l'arbre d'accessibilité et la capture. Au premier démarrage, iOS demande le code de l'iPhone (une fois par redémarrage) et affiche « Automation Running » : c'est normal — reste dans Note's pour répondre, puis ouvre /remote. Les attentes internes de XCTest sont bornées (état 2 s, accessibilité 10 s) et l'attente de quiescence est désactivée, comme dans iCTRL : un arbre lent ne bloque plus les gestes. Les gestes sont synthétisés par testmanagerd directement depuis Note's, sans XCUIApplication : le blocage « Limite connue (3.8.0) » du mode runner est contourné. L'interface /remote, les séquences et les macros utilisent ce moteur automatiquement (il démarre au premier geste). L'ancien moteur séparé (SideStore + runner) n'est plus nécessaire : il reste rangé dans « Ancien moteur séparé » pour compatibilité.")
            ) {
                HStack {
                    Text("État")
                    Spacer()
                    Text(integrated.phase.title)
                        .font(.caption)
                        .foregroundColor(integratedColor)
                        .multilineTextAlignment(.trailing)
                }
                HStack {
                    Text("Processus")
                    Spacer()
                    Text("Note's (cette app) · PID \(String(getpid()))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                HStack {
                    Text("Tunnel et DDI")
                    Spacer()
                    Text(ddiStatusText())
                        .font(.caption)
                        .foregroundColor(mounting.coolisMounted ? .green : .secondary)
                }
                if !integrated.lastError.isEmpty {
                    Text(integrated.lastError)
                        .font(.caption)
                        .foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                AutomationBar(title: "Démarrer le moteur intégré", systemImage: "bolt.fill", prominent: true, disabled: integrated.isBusy) {
                    integrated.start()
                }
                if integrated.isBusy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Session testmanagerd / autorisation iOS (code de l'iPhone)…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                if !mounting.coolisMounted {
                    AutomationBar(title: "Monter la DDI", systemImage: "externaldrive.badge.plus") {
                        mountDDI()
                    }
                }
                NavigationLink(destination: ConsoleLogsView()) {
                    Label("Ouvrir la console (diagnostic)", systemImage: "terminal")
                }
                if !integrated.lines.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Diagnostic du moteur intégré (mêmes lignes dans Console › App)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        ForEach(Array(integrated.lines.suffix(14).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(.primary.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        DiagnosticActionsRow(text: integrated.diagnosticText, name: "moteur-integre")
                    }
                }
                NavigationLink(destination: LegacyEngineView()) {
                    Label("Ancien moteur séparé (optionnel, plus nécessaire)", systemImage: "archivebox")
                }
            }

            Section(
                header: Text("Serveur local et interface /remote"),
                footer: Text("Le serveur local démarre tout seul avec Note's et demande un jeton pour agir. L'interface /remote est sur le port 8201 pour Note's (8211, 8221, 8231 pour les autres variantes) : 8200 est le serveur interne du moteur iCTRL, pas /remote. Sur l'iPhone, « Ouvrir /remote » lance Safari sur 127.0.0.1:<port>/remote. Depuis un ordinateur du même Wi-Fi, active « Accès depuis le réseau local » puis ouvre le lien affiché (http://<ip de l'iPhone>:8201/remote) : le jeton est exigé pour toutes les actions. L'audio silencieux garde Note's joignable quand tu passes dans Safari ; l'interface sert à voir l'écran, piloter les apps, toucher, écrire, lire l'arbre d'accessibilité et enregistrer les macros.")
            ) {
                LazyVGrid(columns: automationGridColumns, spacing: 10) {
                    AutomationTile(title: "Ouvrir /remote", systemImage: "safari.fill", prominent: true) {
                        openRemote()
                    }
                    AutomationTile(title: server.lanEnabled && server.lanAddress != nil ? "Copier le lien PC" : "Copier le lien", systemImage: "doc.on.doc") {
                        copyRemoteLink()
                    }
                }
                Toggle(isOn: Binding(get: { server.lanEnabled }, set: { server.setLANEnabled($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Accès depuis le réseau local (Wi-Fi)")
                            .font(.subheadline.weight(.semibold))
                        Text("Ouvre /remote depuis un ordinateur du même Wi-Fi (jeton exigé).")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                HStack {
                    Text("Serveur")
                    Spacer()
                    Text(serverStatusText)
                        .font(.caption)
                        .foregroundColor(server.isRunning ? .green : .secondary)
                        .multilineTextAlignment(.trailing)
                }
                if server.isRunning {
                    if server.lanEnabled {
                        if let ip = server.lanAddress {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Lien /remote depuis un ordinateur du même Wi-Fi")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text("http://\(ip):\(server.port)/remote")
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                Text("Jeton : celui ci-dessous, ou « Copier le lien PC » (lien complet avec le jeton).")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            Text("Wi-Fi introuvable — connecte l'iPhone au même Wi-Fi que l'ordinateur.")
                                .font(.caption)
                                .foregroundColor(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if let error = server.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Chaque variante Note's a son port (8201 pour Note's, 8211 pour Note's 2, 8221 pour Note's 3, 8231 pour le bundle LiveContainer) et essaie les suivants si le port est pris ; 8200 reste le serveur interne du moteur iCTRL.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if server.isRunning {
                    AutomationBar(title: "Arrêter le serveur local", systemImage: "stop.circle.fill", destructive: true) {
                        server.stop()
                        actionMessage = "Serveur local arrêté."
                    }
                } else {
                    AutomationBar(title: "Démarrer le serveur local", systemImage: "play.circle.fill", prominent: true) {
                        startServer()
                    }
                }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Jeton local")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(server.token)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button("Copier") {
                        UIPasteboard.general.string = server.token
                        actionMessage = "Jeton copié."
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                LazyVGrid(columns: automationGridColumns, spacing: 10) {
                    AutomationTile(title: "Capture", systemImage: "camera.viewfinder", disabled: isWorking) {
                        captureScreenshot()
                    }
                    AutomationTile(title: "Apps", systemImage: "square.grid.2x2", disabled: isWorking) {
                        listApps()
                    }
                }
                if isWorking {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Commande en cours…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                if let lastCapture {
                    Image(uiImage: lastCapture)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 180)
                        .cornerRadius(10)
                }
                if !actionMessage.isEmpty {
                    Text(actionMessage)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section(
                header: Text("Macros"),
                footer: Text("Séquences (macros) : enchaîne des étapes natives (ouvrir une app, attendre, fermer un processus, capture) et des gestes iCTRL (toucher, appui long, glisser, écrire, maison, lien), répétées N fois ou en boucle jusqu'à Stop, avec une pause entre répétitions. Enregistrement : « Ouvrir /remote » (Safari sur l'iPhone, ou un ordinateur du même Wi-Fi), « ● Enregistrer », fais ta séquence (pavé tactile, texte, app, lien…) — chaque action s'ajoute avec la pause écoulée depuis la précédente — puis « ■ Arrêter », nomme et « ▶ Lancer la séquence ». Ici : liste, lancement, édition JSON, export/import.")
            ) {
                NavigationLink(destination: AutomationMacrosView()) {
                    Label("Macros iCTRL", systemImage: "record.circle")
                }
                if runner.isRunning {
                    HStack {
                        ProgressView()
                        Text("\(runner.runningName ?? "Macro") — itération \(runner.iteration)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }

            Section(
                header: Text("Diagnostic du socle natif"),
                footer: Text("Le contrôle à distance de Note's (iCTRL) utilise les services natifs de l'appareil : arbre d'accessibilité, touchers HID, capture d'écran, presse-papiers, affichage et lancement d'apps. Ce diagnostic vérifie qu'ils sont présents et joignables depuis le tunnel de Note's. Aucune commande n'est envoyée à tes apps.")
            ) {
                Button {
                    probe.run()
                } label: {
                    HStack {
                        Label("Lancer le diagnostic", systemImage: "waveform.path.ecg")
                        if probe.isRunning {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(probe.isRunning)

                if !probe.summary.isEmpty {
                    Text(probe.summary)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !probe.summary.isEmpty || !probe.checks.isEmpty {
                    DiagnosticActionsRow(text: probe.diagnosticText, name: "socle-natif")
                }
            }

            if !probe.checks.isEmpty {
                Section(header: Text("Résultats")) {
                    ForEach(probe.checks) { check in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: check.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundColor(check.ok ? .green : .red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(check.title)
                                    .font(.subheadline.weight(.semibold))
                                Text(check.detail)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Contrôle à distance")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Le serveur démarre tout seul au lancement de Note's (AppDelegate).
            // Ici on ne le relance pas : s'il a été arrêté exprès, il reste arrêté.
            if probe.checks.isEmpty && !probe.isRunning {
                probe.run()
            }
        }
    }

    // MARK: - Serveur local

    private var serverStatusText: String {
        guard server.isRunning else { return "Arrêté" }
        if server.lanEnabled {
            return "En écoute sur 127.0.0.1:\(server.port) et le Wi-Fi · \(server.requestCount) requête(s)"
        }
        return "En écoute sur 127.0.0.1:\(server.port) (Wi-Fi coupé) · \(server.requestCount) requête(s)"
    }

    private func startServer() {
        actionMessage = "Démarrage du serveur local…"
        server.start { ok in
            if ok {
                if server.lanEnabled, let ip = server.lanAddress {
                    actionMessage = "Serveur local en écoute sur 127.0.0.1:\(server.port) et http://\(ip):\(server.port)/remote."
                } else {
                    actionMessage = "Serveur local en écoute sur 127.0.0.1:\(server.port)."
                }
            } else {
                actionMessage = server.lastError ?? "Impossible de démarrer le serveur local."
            }
        }
    }

    // MARK: - Moteur intégré (DDI)

    private var integratedColor: Color {
        switch integrated.phase {
        case .ready: return .green
        case .failed: return .red
        case .idle: return .gray
        default: return .orange
        }
    }

    private func ddiStatusText() -> String {
        if mounting.coolisMounted { return "DDI montée — prêt" }
        if mounting.isMounting { return "Montage de la DDI…" }
        if tunnel.isConnected { return "Tunnel connecté, DDI non montée" }
        if tunnel.isStarting { return "Connexion au tunnel…" }
        return "Non montée"
    }

    private func mountDDI() {
        if ICTRLEngine.shared.prepareDDI() {
            actionMessage = "DDI déjà montée — appuie sur « Démarrer le moteur intégré »."
        } else if TunnelManager.shared.isConnected {
            actionMessage = "Montage de la DDI en cours…"
        } else {
            actionMessage = "Connexion au tunnel de Note's puis montage de la DDI (LocalDevVPN connecté et fichier d'appairage importé dans Note's)…"
        }
    }

    // MARK: - Interface /remote

    private var remoteURL: URL? {
        URL(string: "http://127.0.0.1:\(server.port)/remote?token=\(server.token)")
    }

    private func openRemote() {
        server.start { ok in
            guard ok else {
                actionMessage = server.lastError ?? "Le serveur local n'est pas en écoute : appuie sur « Démarrer le serveur local »."
                return
            }
            if let url = remoteURL {
                UIApplication.shared.open(url)
            }
        }
    }

    private func copyRemoteLink() {
        if server.lanEnabled, let url = server.lanRemoteURL {
            UIPasteboard.general.string = url.absoluteString
            actionMessage = "Lien /remote pour l'ordinateur copié (http://\(url.host ?? ""):\(server.port)/remote avec le jeton) — colle-le dans le navigateur du PC sur le même Wi-Fi."
            return
        }
        guard let url = remoteURL else { return }
        UIPasteboard.general.string = url.absoluteString
        actionMessage = "Lien /remote copié — à ouvrir dans Safari sur cet iPhone."
    }

    // MARK: - Actions du moteur

    private func captureScreenshot() {
        guard !isWorking else { return }
        isWorking = true
        actionMessage = "Capture en cours…"
        AutomationEngine.shared.queue.async {
            let result = Result { try AutomationEngine.shared.screenshotPNG() }
            DispatchQueue.main.async {
                isWorking = false
                switch result {
                case .success(let data):
                    if let image = UIImage(data: data) {
                        lastCapture = image
                        actionMessage = "Capture OK — \(Int(image.size.width))×\(Int(image.size.height)) pt, \(data.count) octets."
                    } else {
                        actionMessage = "Capture reçue (\(data.count) octets) mais illisible."
                    }
                case .failure(let error):
                    actionMessage = "Capture impossible : \(error.localizedDescription)"
                }
            }
        }
    }

    private func listApps() {
        guard !isWorking else { return }
        isWorking = true
        actionMessage = "Lecture des applications…"
        AutomationEngine.shared.queue.async {
            let result = Result { try AutomationEngine.shared.listApps() }
            DispatchQueue.main.async {
                isWorking = false
                switch result {
                case .success(let apps):
                    actionMessage = "\(apps.count) application(s) listée(s)."
                case .failure(let error):
                    actionMessage = "Liste des apps impossible : \(error.localizedDescription)"
                }
            }
        }
    }

}

// MARK: - Ancien moteur séparé (conservé pour compatibilité, plus nécessaire)

private struct LegacyEngineView: View {
    @StateObject private var server = AutomationServer.shared
    @StateObject private var ictrl = ICTRLEngine.shared
    @StateObject private var runnerMode = ICTRLRunnerMode.shared
    @StateObject private var tunnel = TunnelManager.shared
    @StateObject private var mounting = MountingProgress.shared
    @State private var actionMessage = ""

    var body: some View {
        List {
            Section(
                header: Text("Mode runner (SP-1) — Note's est le moteur iCTRL"),
                footer: Text("Ancien mode runner (SP-1) : Note's ouvrait la session XCTest, chargeait le module iCTRL embarqué (PlugIns/iCTRLUITests.xctest) et son serveur 8200. Conservé pour compatibilité ; le moteur intégré (écran précédent) le remplace. Limite connue (3.8.0) : dans ce mode, XCUIApplication.state bloquait l'automatisation d'interface ; le moteur intégré ne passe pas par XCUIApplication et n'a plus ce blocage.")
            ) {
                HStack {
                    Text("État")
                    Spacer()
                    Text(runnerMode.phase.title)
                        .font(.caption)
                        .foregroundColor(runnerMode.phase.color)
                        .multilineTextAlignment(.trailing)
                }
                HStack {
                    Text("Processus")
                    Spacer()
                    Text("Note's (cette app) · PID \(runnerMode.pidText)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                HStack {
                    Text("Port 127.0.0.1:8200")
                    Spacer()
                    Text(runnerMode.port8200OK ? "Répond (GET /whoami)" : (runnerMode.phase == .failed ? "Pas de réponse" : "En attente"))
                        .font(.caption)
                        .foregroundColor(runnerMode.port8200OK ? .green : .secondary)
                }
                if !runnerMode.sessionID.isEmpty {
                    HStack {
                        Text("Session id")
                        Spacer()
                        Text(runnerMode.sessionID)
                            .font(.caption2.monospaced())
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                AutomationBar(title: "Démarrer le mode runner (SP-1)", systemImage: "figure.run", prominent: true, disabled: runnerMode.isStarting) {
                    runnerMode.start()
                }
                if runnerMode.isStarting {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Session XCTest / chargement du module iCTRL…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                NavigationLink(destination: ConsoleLogsView()) {
                    Label("Ouvrir la console (diagnostic)", systemImage: "terminal")
                }
                if !runnerMode.lines.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Diagnostic du mode runner (mêmes lignes dans Console › App)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        ForEach(Array(runnerMode.lines.suffix(14).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(.primary.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        DiagnosticActionsRow(text: runnerMode.diagnosticText, name: "mode-runner")
                    }
                }
            }

            Section(
                header: Text("Moteur iCTRL (touchers, arbre, saisie)"),
                footer: Text("Ancien moteur séparé (runner XCUITest « iCTRLUITests-Runner », OpenMinis, Apache-2.0, IPA incluse dans Note's) : plus nécessaire depuis le moteur intégré (tout dans Note's, aucune app séparée). Boutons conservés pour compatibilité : « Installer le moteur iCTRL » (SideStore), « Monter la DDI », « Démarrer le moteur », « Associer », « Partager l'IPA du moteur ».")
            ) {
                HStack {
                    Text("Runner embarqué")
                    Spacer()
                    Text(ictrl.runnerIPAURL() != nil ? "Inclus (v1.98.16)" : "Absent")
                        .font(.caption)
                        .foregroundColor(ictrl.runnerIPAURL() != nil ? .green : .red)
                }
                HStack {
                    Text("Runner installé")
                    Spacer()
                    Text(ictrl.runnerInstalled() ? "Installé" : "Pas encore installé")
                        .font(.caption)
                        .foregroundColor(ictrl.runnerInstalled() ? .green : .orange)
                }
                HStack {
                    Text("Tunnel et DDI")
                    Spacer()
                    Text(ddiStatusText())
                        .font(.caption)
                        .foregroundColor(mounting.coolisMounted ? .green : .secondary)
                }
                HStack {
                    Text("Runner iCTRL")
                    Spacer()
                    Text(ictrl.runner.map { "127.0.0.1:\($0.port)" + ($0.serverVersion.isEmpty ? "" : " · serveur \($0.serverVersion)") } ?? "Introuvable")
                        .font(.caption)
                        .foregroundColor(ictrl.runner != nil ? .green : .secondary)
                }
                HStack {
                    Text("Association")
                    Spacer()
                    Text(ictrl.isPairing ? "En attente d'autorisation…" : (ictrl.isPaired ? "Associé" : "Non associé"))
                        .font(.caption)
                        .foregroundColor(ictrl.isPaired ? .green : (ictrl.isPairing ? .orange : .secondary))
                }
                AutomationBar(title: "Installer le moteur iCTRL", systemImage: "arrow.down.app.fill", prominent: true) {
                    installRunner()
                }
                LazyVGrid(columns: automationGridColumns, spacing: 10) {
                    AutomationTile(title: "Monter la DDI", systemImage: "externaldrive.badge.plus") {
                        mountDDI()
                    }
                    AutomationTile(title: "Démarrer le moteur", systemImage: "play.fill") {
                        startRunner()
                    }
                    AutomationTile(title: "Associer", systemImage: "link", prominent: true, disabled: ictrl.isPairing) {
                        pairRunner()
                    }
                    AutomationTile(title: "Chercher", systemImage: "magnifyingglass") {
                        probeRunner()
                    }
                }
                AutomationBar(title: "Partager l'IPA du moteur", systemImage: "square.and.arrow.up") {
                    shareRunner()
                }
                if ictrl.isPairing {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Tire la notification du moteur iCTRL sur l'iPhone et appuie sur « Autoriser ».")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if (tunnel.isStarting || mounting.isMounting) && !mounting.coolisMounted {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(mounting.isMounting ? "Montage de la DDI…" : "Connexion au tunnel de Note's…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                if let tunnelError = tunnel.lastError?.localizedDescription, !tunnelError.isEmpty, !tunnel.isConnected, !mounting.coolisMounted {
                    Text("Tunnel : \(tunnelError)")
                        .font(.caption)
                        .foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !ictrl.installMessage.isEmpty {
                    Text(ictrl.installMessage)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !ictrl.pairMessage.isEmpty {
                    Text(ictrl.pairMessage)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error = ictrl.lastError, !error.isEmpty {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .navigationTitle("Ancien moteur séparé")
        .navigationBarTitleDisplayMode(.inline)
    }


    private func ddiStatusText() -> String {
        if mounting.coolisMounted { return "DDI montée — prêt" }
        if mounting.isMounting { return "Montage de la DDI…" }
        if tunnel.isConnected { return "Tunnel connecté, DDI non montée" }
        if tunnel.isStarting { return "Connexion au tunnel…" }
        return "Non montée"
    }

    private func installRunner() {
        // Le serveur doit écouter pour servir l'IPA du runner à SideStore :
        // on attend qu'il soit prêt avant d'ouvrir SideStore.
        server.start { ok in
            guard ok else {
                actionMessage = "Le serveur local n'a pas pu démarrer : \(server.lastError ?? "port indisponible"). Réessaie."
                return
            }
            if !ICTRLEngine.shared.beginInstall(serverPort: server.port) {
                actionMessage = ictrl.installMessage.isEmpty ? "Installation impossible." : ictrl.installMessage
            }
        }
    }

    private func shareRunner() {
        guard let url = ICTRLEngine.shared.runnerIPAURL() else {
            actionMessage = "IPA du moteur iCTRL absente de cette version de Note's."
            return
        }
        stikPresentShareSheet(items: [url])
    }

    private func mountDDI() {
        if ICTRLEngine.shared.prepareDDI() {
            actionMessage = "DDI déjà montée — appuie sur « Démarrer le moteur »."
        } else if TunnelManager.shared.isConnected {
            actionMessage = "Montage de la DDI en cours…"
        } else {
            actionMessage = "Connexion au tunnel de Note's puis montage de la DDI (LocalDevVPN connecté et fichier d'appairage importé dans Note's)…"
        }
    }

    private func probeRunner() {
        DispatchQueue.global(qos: .userInitiated).async {
            let found = ICTRLEngine.shared.probe()
            DispatchQueue.main.async {
                if let found {
                    actionMessage = "Moteur iCTRL trouvé sur 127.0.0.1:\(found.port) (serveur \(found.serverVersion.isEmpty ? "?" : found.serverVersion))."
                } else {
                    actionMessage = "Moteur iCTRL introuvable pour l'instant — suis les 3 étapes ci-dessus (Installer → Monter la DDI → Démarrer), puis « Chercher »."
                }
            }
        }
    }

    private func startRunner() {
        guard ICTRLEngine.shared.runnerInstalled() else {
            actionMessage = "Le moteur n'est pas encore installé : appuie sur « Installer le moteur iCTRL » (SideStore le signe et l'installe), puis reviens ici."
            return
        }
        if !MountingProgress.shared.coolisMounted {
            _ = ICTRLEngine.shared.prepareDDI()
            actionMessage = TunnelManager.shared.isConnected ? "La DDI doit être montée avant le moteur : montage en cours… appuie de nouveau sur « Démarrer le moteur » dans quelques secondes." : "Connexion au tunnel et montage de la DDI en cours… appuie de nouveau sur « Démarrer le moteur » quand la DDI est montée."
            return
        }
        if ICTRLEngine.shared.openRunner() {
            actionMessage = "Ouverture du moteur iCTRL… reviens dans Note's après son démarrage, puis « Chercher »."
        } else {
            actionMessage = "Runner iCTRL absent."
        }
    }

    private func pairRunner() {
        guard !ictrl.isPairing else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            guard ICTRLEngine.shared.probe() != nil else {
                DispatchQueue.main.async {
                    actionMessage = "Moteur iCTRL introuvable — démarre-le d'abord (bouton « Démarrer le moteur »)."
                }
                return
            }
            DispatchQueue.main.async {
                ICTRLEngine.shared.beginPairing(clientName: "Note's")
            }
        }
    }
}
