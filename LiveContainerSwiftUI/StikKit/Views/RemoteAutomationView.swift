//
//  RemoteAutomationView.swift
//  Note's (StikKit)
//
//  Écran « Contrôle à distance (iCTRL) » de l'onglet Outils.
//  2.9.0 : sonde du socle natif — 2.9.1 : variantes installées —
//  2.9.2 : survie multi-instance — 2.10.0 : moteur, serveur local, macros.
//  2.11.0 : serveur local automatique + interface /remote (Safari) ; la survie
//  multi-instance a son propre écran dans le menu de base d'Outils.
//  3.1.0 : relais vers le moteur iCTRL (runner XCUITest installé à côté) :
//  touchers, glissements, saisie, arbre d'accessibilité ; port du serveur
//  local par variante (8201, 8211, 8221, 8231).
//

import SwiftUI
import UIKit

struct RemoteAutomationView: View {
    @StateObject private var probe = RemoteAutomationProbe.shared
    @StateObject private var server = AutomationServer.shared
    @StateObject private var runner = AutomationMacroRunner.shared
    @StateObject private var ictrl = ICTRLEngine.shared
    @State private var lastCapture: UIImage?
    @State private var actionMessage = ""
    @State private var isWorking = false

    var body: some View {
        List {
            Section(
                header: Text("Moteur iCTRL"),
                footer: Text("Le moteur exécute des commandes natives sur cet iPhone via le tunnel de Note's : capture d'écran, liste des apps et des processus, lancement, arrêt, orientation. Le serveur local démarre tout seul avec Note's, écoute uniquement sur 127.0.0.1 (cet iPhone lui-même, pas depuis un ordinateur) et demande un jeton. Il reste joignable quand tu passes dans Safari (audio silencieux) : l'interface /remote sert à voir l'écran, piloter les apps, toucher, écrire, lire l'arbre d'accessibilité et enregistrer les macros. Les touchers, glissements et l'arbre passent par le moteur iCTRL (section ci-dessous).")
            ) {
                HStack(spacing: 10) {
                    Button {
                        openRemote()
                    } label: {
                        Label("Ouvrir /remote", systemImage: "safari.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    Button {
                        copyRemoteLink()
                    } label: {
                        Label("Copier le lien", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                }
                HStack {
                    Text("Serveur")
                    Spacer()
                    Text(server.isRunning ? "En écoute sur 127.0.0.1:\(server.port) · \(server.requestCount) requête(s)" : "Arrêté")
                        .font(.caption)
                        .foregroundColor(server.isRunning ? .green : .secondary)
                }
                if let error = server.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(.red)
                    Text("Chaque variante Note's a son port (8201 pour Note's, 8211 pour Note's 2, 8221 pour Note's 3, 8231 pour le bundle LiveContainer) et essaie les suivants si le port est pris ; 8200 reste libre pour le moteur iCTRL.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if server.isRunning {
                    Button(role: .destructive) {
                        server.stop()
                    } label: {
                        Label("Arrêter le serveur local", systemImage: "stop.circle.fill")
                    }
                } else {
                    Button {
                        server.start()
                    } label: {
                        Label("Démarrer le serveur local (port \(server.port))", systemImage: "play.circle.fill")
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
                HStack(spacing: 10) {
                    Button {
                        captureScreenshot()
                    } label: {
                        Label("Capture d'écran", systemImage: "camera.viewfinder")
                    }
                    .buttonStyle(.bordered)
                    .disabled(isWorking)
                    Button {
                        listApps()
                    } label: {
                        Label("Apps", systemImage: "square.grid.2x2")
                    }
                    .buttonStyle(.bordered)
                    .disabled(isWorking)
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
                header: Text("Moteur iCTRL (touchers, arbre, saisie)"),
                footer: Text("Les touchers, les glissements, la saisie et l'arbre d'accessibilité sont exécutés par le moteur iCTRL : le runner XCUITest « iCTRLUITests-Runner » (projet iCTRL, OpenMinis), à installer une fois avec SideStore et à démarrer. iOS réserve ces droits au runner (lancé par testmanagerd, avec la DDI montée) : une app normale comme Note's ne peut pas les exécuter elle-même, elle relaie les commandes (ictrl.call, /remote, macros). Appuie sur « Associer » une fois, puis sur « Autoriser » dans la notification affichée sur l'iPhone.")
            ) {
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
                HStack(spacing: 10) {
                    Button {
                        probeRunner()
                    } label: {
                        Label("Chercher", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.bordered)
                    Button {
                        startRunner()
                    } label: {
                        Label("Démarrer le moteur", systemImage: "play.circle.fill")
                    }
                    .buttonStyle(.bordered)
                    Button {
                        pairRunner()
                    } label: {
                        Label("Associer", systemImage: "link")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(ictrl.isPairing)
                }
                if ictrl.isPairing {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Tire la notification du moteur iCTRL sur l'iPhone et appuie sur « Autoriser ».")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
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

            Section(
                header: Text("Macros"),
                footer: Text("Les macros enchaînent des étapes natives (lancer une app, attendre, fermer un processus, capture, et depuis 3.1.0 les étapes iCTRL : toucher, glisser, écrire, maison, arbre) en boucle ou N fois, depuis l'app, depuis l'interface /remote (case « Enregistrer la macro ») ou via POST /rpc (macro.run).")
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
            if !server.isRunning {
                server.start()
            }
            if probe.checks.isEmpty && !probe.isRunning {
                probe.run()
            }
            if ictrl.runner == nil && !ictrl.isPairing {
                probeRunner()
            }
        }
    }

    // MARK: - Moteur iCTRL (runner XCUITest)

    private func probeRunner() {
        DispatchQueue.global(qos: .userInitiated).async {
            let found = ICTRLEngine.shared.probe()
            DispatchQueue.main.async {
                if let found {
                    actionMessage = "Moteur iCTRL trouvé sur 127.0.0.1:\(found.port) (serveur \(found.serverVersion.isEmpty ? "?" : found.serverVersion))."
                } else {
                    actionMessage = "Moteur iCTRL introuvable — installe iCTRLUITests-Runner (iCTRL) avec SideStore, démarre-le, puis « Chercher »."
                }
            }
        }
    }

    private func startRunner() {
        if ICTRLEngine.shared.openRunner() {
            actionMessage = "Ouverture du moteur iCTRL… reviens dans Note's après son démarrage, puis « Chercher »."
        } else {
            actionMessage = "Runner iCTRL absent : installe iCTRLUITests-Runner.ipa (iCTRL) avec SideStore."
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

    // MARK: - Interface /remote

    private var remoteURL: URL? {
        URL(string: "http://127.0.0.1:\(server.port)/remote?token=\(server.token)")
    }

    private func openRemote() {
        if !server.isRunning {
            server.start()
        }
        if let url = remoteURL {
            UIApplication.shared.open(url)
        }
    }

    private func copyRemoteLink() {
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
