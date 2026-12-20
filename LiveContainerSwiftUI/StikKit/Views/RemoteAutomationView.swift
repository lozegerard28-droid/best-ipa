//
//  RemoteAutomationView.swift
//  Note's (StikKit)
//
//  Écran « Contrôle à distance (iCTRL) » de l'onglet Outils.
//  2.9.0 : sonde du socle natif — 2.9.1 : variantes installées —
//  2.9.2 : survie multi-instance — 2.10.0 : moteur, serveur local, macros.
//

import SwiftUI
import UIKit

struct RemoteAutomationView: View {
    @StateObject private var probe = RemoteAutomationProbe.shared
    @StateObject private var survie = SurvieCoordinator.shared
    @StateObject private var server = AutomationServer.shared
    @StateObject private var runner = AutomationMacroRunner.shared
    @State private var detectedVariants: [String] = []
    @State private var lastCapture: UIImage?
    @State private var actionMessage = ""
    @State private var isWorking = false

    var body: some View {
        List {
            Section(
                header: Text("Moteur iCTRL"),
                footer: Text("Le moteur exécute des commandes natives sur cet iPhone via le tunnel de Note's : capture d'écran, liste des apps et des processus, lancement, arrêt, orientation. Le serveur local écoute uniquement sur 127.0.0.1:8200 (cet iPhone lui-même) et demande un jeton. Les gestes (touchers HID) et la lecture de l'arbre d'accessibilité ne sont pas encore branchés : la sonde ci-dessous vérifie leurs services.")
            ) {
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
                        Label("Démarrer le serveur local (port 8200)", systemImage: "play.circle.fill")
                    }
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
                header: Text("Macros"),
                footer: Text("Les macros enchaînent des étapes natives (lancer une app, attendre, fermer un processus, capture) en boucle ou N fois, depuis l'app ou via POST /rpc (macro.run).")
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

            Section(
                header: Text("Note's installés"),
                footer: Text("Pour que le GPS simulé continue quand tu tues une app, Note's lance la même tâche sur tous les Note's installés (Note's, Note's 2, Note's 3) : si l'un s'arrête, les autres tiennent la session. Cette liste détecte les variantes présentes sur l'iPhone.")
            ) {
                if detectedVariants.isEmpty {
                    Text("Aucune variante détectée.")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(detectedVariants, id: \.self) { name in
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text(name)
                        }
                    }
                }
            }

            Section(
                header: Text("Survie multi-instance"),
                footer: Text("Dès que tu démarres le GPS simulé (position tenue ou itinéraire), Note's partage la tâche avec les autres Note's installés. Chaque variante surveille la session : si celle qui pilote est tuée, une autre reprend au même endroit (même position, ou l'itinéraire depuis le dernier point atteint). Appuie sur « Arrêter » dans l'écran GPS pour tout arrêter.")
            ) {
                HStack {
                    Text("Variante courante")
                    Spacer()
                    Text(SurvieCoordinator.ownLabel)
                        .foregroundColor(.secondary)
                }
                if survie.isSessionActive {
                    HStack {
                        Text("Tâche en cours")
                        Spacer()
                        Text(SurvieCoordinator.kindLabel(survie.activeKind ?? ""))
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Text("Pilote")
                        Spacer()
                        Text(SurvieCoordinator.variantLabel(survie.ownerVariant ?? "—"))
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Text("Rôle de cette app")
                        Spacer()
                        Text(survie.isExecutingTask ? "Reprise en cours" : (survie.isOwner ? "Propriétaire" : "Secours"))
                            .foregroundColor(.secondary)
                    }
                    if !survie.connectedPeers.isEmpty {
                        HStack(alignment: .top) {
                            Text("Secours actifs")
                            Spacer()
                            Text(survie.connectedPeers.joined(separator: ", "))
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                } else {
                    Text("Aucune session en cours.")
                        .foregroundColor(.secondary)
                }
                if !survie.lastEvent.isEmpty {
                    Text(survie.lastEvent)
                        .font(.caption)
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
            detectInstalledVariants()
            if probe.checks.isEmpty && !probe.isRunning {
                probe.run()
            }
        }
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

    private func detectInstalledVariants() {
        let candidates: [(name: String, scheme: String)] = [
            ("Note's", "livecontainer"),
            ("Note's 2", "notes2"),
            ("Note's 3", "notes3")
        ]
        var found: [String] = []
        for candidate in candidates {
            if let url = URL(string: candidate.scheme + "://"), UIApplication.shared.canOpenURL(url) {
                found.append(candidate.name)
            }
        }
        detectedVariants = found
    }
}
