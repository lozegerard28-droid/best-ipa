//
//  LocationLinkGuideView.swift
//  Note's (StikKit)
//
//  Assistant « Créer la liaison » : explique comment ouvrir la liaison DVT de
//  localisation quand la 5G est allumée sans mode avion (iOS refuse alors une
//  nouvelle liaison), et affiche en direct l'état du réseau, du VPN de boucle
//  locale et de la liaison. Dès que les conditions le permettent, Note's crée
//  la liaison tout seul.
//

import SwiftUI

struct LocationLinkGuideView: View {
    @ObservedObject var center: LocationLinkCenter
    let pendingMessage: String?
    let onClose: () -> Void

    @State private var showVPNSetup = false

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statusCard
                    if center.linkOpen {
                        successCard
                    } else {
                        if center.needsVPN {
                            vpnCard
                        }
                        methodsCard
                        if let pendingMessage {
                            infoCard(pendingMessage)
                        }
                        attemptCard
                    }
                }
                .padding(16)
            }
            .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Créer la liaison")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fermer", action: onClose)
                }
            }
            .sheet(isPresented: $showVPNSetup) {
                LoopbackVPNSetupView()
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - Cartes

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("État en direct")
                .font(.subheadline.weight(.semibold))
            statusRow("Wi-Fi", value: center.wifi ? "connecté" : "coupé",
                      color: center.wifi ? .green : .secondary)
            statusRow("Données cellulaires", value: center.cellular ? "actives" : "coupées",
                      color: center.cellular ? .primary : .orange)
            statusRow("VPN de boucle locale", value: center.vpnActive ? "actif" : "inactif",
                      color: center.vpnActive ? .green : .orange)
            statusRow("Liaison", value: center.linkOpen ? "créée" : "en attente",
                      color: center.linkOpen ? .green : .orange)
            if !center.linkOpen, center.isCellularOnly {
                Text("Tu es en 5G seule, sans mode avion : iOS refuse de créer une nouvelle liaison. Utilise une des méthodes ci-dessous ; Note's essaie tout seul dès que c'est possible.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var successCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Liaison créée", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundColor(.green)
            Text("Tu peux maintenant remettre les données cellulaires, couper le Wi-Fi ou désactiver le mode avion : la 5G reste allumée et la simulation continue.")
                .font(.footnote)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var vpnCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("VPN de boucle locale inactif", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.orange)
            Text("Active LocalDevVPN (ou Clash Mi avec loopback.yaml). Sans ce VPN, la liaison ne peut pas être créée.")
                .font(.footnote)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showVPNSetup = true
            } label: {
                Label("Ouvrir l'assistant VPN", systemImage: "shield.lefthalf.filled")
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var methodsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Comment ouvrir la liaison")
                .font(.subheadline.weight(.semibold))
            methodRow(
                number: "1",
                title: "Avec le Wi-Fi (le plus simple)",
                detail: "Connecte-toi à un Wi-Fi, même sans Internet, ou active ton partage de connexion. Dès que « Liaison : créée » apparaît, tu peux couper le Wi-Fi : la 5G reste allumée et la simulation continue."
            )
            Divider()
            methodRow(
                number: "2",
                title: "Sans Wi-Fi : coupe les données cellulaires 2 à 3 secondes",
                detail: "Ouvre le Centre de contrôle et touche « Données cellulaires » pour les couper. Dès que la liaison est créée, rallume-les : la 5G revient et la liaison reste active."
            )
            Divider()
            methodRow(
                number: "3",
                title: "Ou active le mode avion 3 secondes",
                detail: "Active le mode avion, attends que la liaison soit créée, puis désactive-le : la 5G revient et la liaison reste active."
            )
            Text("Garde le VPN de boucle locale actif pendant toute l'opération.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func infoCard(_ message: String) -> some View {
        Text(message)
            .font(.footnote)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var attemptCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                if center.isAttempting {
                    ProgressView()
                        .controlSize(.small)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(attemptTitle)
                        .font(.footnote.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    if let code = center.lastFailureCode, !center.linkOpen {
                        Text("Dernière erreur (\(code)) : \(LocationSimulationErrorText.message(for: code))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            Button {
                center.retryNow()
            } label: {
                Label("Réessayer maintenant", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(center.isAttempting)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Aides

    private var attemptTitle: String {
        if center.isAttempting {
            return "Tentative d'ouverture en cours…"
        }
        if center.needsVPN {
            return "En attente du VPN de boucle locale."
        }
        if !center.canOpenNow {
            return "En attente : connecte un Wi-Fi, coupe les données cellulaires 2 à 3 s ou active le mode avion 3 s."
        }
        return "Ouverture possible : Note's essaie automatiquement."
    }

    private func statusRow(_ title: String, value: String, color: Color) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(color)
        }
    }

    private func methodRow(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.footnote.weight(.bold))
                .foregroundColor(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
