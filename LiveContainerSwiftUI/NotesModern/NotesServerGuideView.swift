//
//  NotesServerGuideView.swift
//  Note's
//
//  Guide d'installation du serveur de synchronisation Note's.
//  Affiché depuis Réglages › Sauvegarde, serveur & stockage quand le serveur
//  n'est pas connecté. Donne une commande unique (interactive ou 100 %
//  automatique) qui installe le serveur, demande le nom de domaine, active
//  HTTPS si besoin et affiche l'adresse + le code d'accès à recopier.
//

import Security
import SwiftUI
import UIKit

struct NotesServerGuideView: View {
    @Environment(\.dismiss) private var dismiss

    enum InstallMode: String, CaseIterable, Identifiable {
        case interactive
        case automatic

        var id: String { rawValue }

        var title: String {
            switch self {
            case .interactive: return "Interactive"
            case .automatic: return "100 % automatique"
            }
        }

        var icon: String {
            switch self {
            case .interactive: return "questionmark.bubble.fill"
            case .automatic: return "wand.and.stars"
            }
        }
    }

    /// Script d'installation en une commande, hébergé directement sur Cloudflare.
    static let installerURL = "https://notes-sync-server.pages.dev/server/install-notes-sync.sh"

    @State private var mode: InstallMode = .automatic
    @State private var domain: String = ""
    @State private var email: String = ""
    @State private var httpsEnabled: Bool = true
    @State private var cloudflareTunnel: Bool = false
    @State private var port: String = "8787"
    @State private var token: String = NotesServerGuideView.makeToken()
    @State private var copied = false
    @State private var showShareSheet = false

    private var trimmedDomain: String {
        domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var trimmedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedPort: String {
        port.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedToken: String {
        token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var usesHTTPS: Bool {
        !trimmedDomain.isEmpty && (httpsEnabled || cloudflareTunnel)
    }

    private var validationMessage: String? {
        if mode == .automatic {
            if !trimmedDomain.isEmpty && !Self.isValidDomain(trimmedDomain) {
                return "Nom de domaine invalide. Exemple : sync.exemple.com"
            }
            if !trimmedEmail.isEmpty && !Self.isValidEmail(trimmedEmail) {
                return "Adresse e-mail invalide."
            }
            if let value = Int(trimmedPort), value >= 1, value <= 65535 {
                // Port valide.
            } else if !(!trimmedDomain.isEmpty && (httpsEnabled || cloudflareTunnel)) {
                return "Port invalide. Choisis un nombre entre 1 et 65535."
            }
            if trimmedToken.isEmpty {
                return "Le code d'accès ne peut pas être vide."
            }
            if !Self.isValidToken(trimmedToken) {
                return "Le code d'accès doit faire au moins 16 caractères (lettres, chiffres, points, tirets et tirets bas)."
            }
        }
        return nil
    }

    private var command: String {
        if mode == .interactive {
            return "curl -fsSL \(Self.installerURL) | sudo bash"
        }
        var parts: [String] = ["curl -fsSL \(Self.installerURL) | sudo bash -s -- --auto"]
        if trimmedDomain.isEmpty {
            parts.append("--no-https")
            if trimmedPort != "8787" { parts.append("--port \(trimmedPort)") }
        } else {
            parts.append("--domain \(trimmedDomain)")
            if cloudflareTunnel {
                parts.append("--cloudflare-tunnel")
                if trimmedPort != "8787" { parts.append("--port \(trimmedPort)") }
            } else if httpsEnabled {
                parts.append("--https")
                if !trimmedEmail.isEmpty { parts.append("--email \(trimmedEmail)") }
            } else {
                parts.append("--no-https")
                if trimmedPort != "8787" { parts.append("--port \(trimmedPort)") }
            }
        }
        parts.append("--token \(trimmedToken)")
        return parts.joined(separator: " ")
    }

    var body: some View {
        NavigationView {
            ZStack {
                NotesAmbientWallpaper()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        headerCard
                        requirementsCard
                        modeCard
                        commandCard
                        afterCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Guide d'installation serveur")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fermer") { dismiss() }
                        .font(.system(size: 16, weight: .semibold))
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .sheet(isPresented: $showShareSheet) {
            ActivityViewController(activityItems: [command])
        }
    }

    // MARK: - Cartes

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "server.rack")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 46, height: 46)
                    .background(
                        LinearGradient(
                            colors: [Color(red: 0.16, green: 0.52, blue: 1.0), Color(red: 0.36, green: 0.28, blue: 0.94)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Serveur de synchronisation Note's")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                    Text("Tes données restent sur ton serveur.")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
                Spacer()
            }
            Text("Installe le serveur sur un ordinateur ou un VPS allumé en permanence (Linux : Ubuntu, Debian, etc.). Chaque appareil Note's envoie et récupère ensuite ses fichiers avec l'adresse du serveur et un code d'accès.")
                .font(.system(size: 14))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notesGlass(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var requirementsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardTitle(icon: "checklist", color: .green, title: "Ce qu'il faut")
            bullet("Un serveur Linux avec un accès administrateur (sudo).")
            bullet("Fortement conseillé : un nom de domaine (ex. sync.exemple.com) qui pointe vers l'adresse IP du serveur, pour activer HTTPS automatiquement.")
            bullet("Ports 80 et 443 ouverts sur le serveur et le routeur pour HTTPS avec Let's Encrypt. Avec Cloudflare Tunnel, aucun port entrant n'est nécessaire. Sans domaine, le serveur utilise HTTP sur le port \(trimmedPort.isEmpty ? "8787" : trimmedPort) : à réserver à ton réseau local.")
            Text("Le script installe Python et le serveur, crée un utilisateur système dédié et un service isolé qui redémarre tout seul, active HTTPS avec un certificat gratuit Let's Encrypt (Caddy) ou avec Cloudflare Tunnel quand un domaine est donné, puis affiche l'adresse et le code d'accès.")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            bullet("Démarrage automatique : le service démarre automatiquement avec le serveur (systemd, ou cron @reboot si systemd est absent).")
            bullet("Sécurité : service durci (utilisateur dédié, disque en lecture seule sauf les données), en-têtes de sécurité, essais de code limités et code d'accès d'au moins 16 caractères généré aléatoirement.")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notesGlass(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var modeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardTitle(icon: "slider.horizontal.3", color: .orange, title: "Mode d'installation")
            Picker("Mode", selection: $mode) {
                ForEach(InstallMode.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)

            if mode == .interactive {
                Text("Le script pose toutes les questions une par une : nom de domaine, mode HTTPS (Let's Encrypt ou Cloudflare Tunnel), e-mail, port et code d'accès. Réponds simplement dans le terminal.")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Aucune question : le script utilise les valeurs ci-dessous et installe tout d'un coup.")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                fieldRow(icon: "globe", title: "Nom de domaine", placeholder: "sync.exemple.com", text: $domain, keyboard: .URL)
                Text("Laisse vide pour installer sans domaine (HTTP simple sur l'adresse IP du serveur).")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                if !trimmedDomain.isEmpty {
                    Toggle(isOn: $cloudflareTunnel) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Cloudflare Tunnel")
                                .font(.system(size: 15, weight: .semibold))
                            Text(cloudflareTunnel ? "HTTPS Cloudflare automatique, sans port à ouvrir ni certificat" : "Désactivé : HTTPS par Let's Encrypt (Caddy) ou HTTP")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                    }
                    .tint(NotesPalette.accent)

                    if cloudflareTunnel {
                        Text("Le domaine doit être géré par Cloudflare. Le script installe cloudflared, ouvre une page d'autorisation Cloudflare dans le navigateur, crée le tunnel et pointe le domaine automatiquement.")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Toggle(isOn: $httpsEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Activer HTTPS")
                                    .font(.system(size: 15, weight: .semibold))
                                Text(usesHTTPS ? "Certificat gratuit Let's Encrypt automatique" : "Connexion HTTP non chiffrée")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            }
                        }
                        .tint(NotesPalette.accent)

                        if httpsEnabled {
                            fieldRow(icon: "envelope", title: "E-mail (facultatif)", placeholder: "moi@exemple.com", text: $email, keyboard: .emailAddress)
                            Text("Sert seulement à Let's Encrypt pour prévenir si le certificat expire.")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                    }
                }

                if trimmedDomain.isEmpty || (!httpsEnabled && !cloudflareTunnel) || cloudflareTunnel {
                    fieldRow(icon: "number", title: "Port", placeholder: "8787", text: $port, keyboard: .numberPad)
                }

                HStack {
                    NotesSettingsIconLabel(icon: "key.fill", color: .blue, title: "Code d'accès")
                    Spacer()
                    Button {
                        token = Self.makeToken()
                        copied = false
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .accessibilityLabel("Nouveau code d'accès")
                }
                TextField("Code d'accès", text: $token)
                    .font(.system(size: 14, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text("Note's le demandera pour se connecter au serveur. 16 caractères minimum, garde-le secret.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                if let message = validationMessage {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.orange)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notesGlass(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var commandCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardTitle(icon: "terminal.fill", color: .purple, title: "Commande unique")
            Text("Copie cette commande ou partage-la (AirDrop, Messages…) vers ton serveur, puis colle-la dans son terminal (en administrateur) :")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(command)
                    .font(.system(size: 12.5, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = command
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.easeInOut(duration: 0.2)) { copied = true }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc.fill")
                        Text(copied ? "Commande copiée" : "Copier la commande")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(
                        LinearGradient(
                            colors: copied
                                ? [Color.green.opacity(0.85), Color.green.opacity(0.65)]
                                : [Color(red: 1.0, green: 0.62, blue: 0.10), Color(red: 0.94, green: 0.44, blue: 0.02)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                }
                .buttonStyle(.plain)

                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    showShareSheet = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.arrow.up.fill")
                        Text("Partager la commande")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(
                        LinearGradient(
                            colors: [Color(red: 0.16, green: 0.52, blue: 1.0), Color(red: 0.36, green: 0.28, blue: 0.94)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Partager la commande d'installation")
            }
            .disabled(validationMessage != nil)
            .opacity(validationMessage == nil ? 1 : 0.5)

            Text("Le partage envoie la commande via AirDrop, Messages, Mail ou Notes, pour l'envoyer directement sur ton serveur.")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notesGlass(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var afterCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardTitle(icon: "checkmark.seal.fill", color: .blue, title: "Après l'installation")
            bullet("Le script affiche l'adresse du serveur (https://\(trimmedDomain.isEmpty ? "ton-domaine" : trimmedDomain) ou http://IP:port) et le code d'accès.")
            bullet("Reviens dans Réglages › Sauvegarde, serveur & stockage, ouvre « Connexion & synchronisation », entre cette adresse et ce code, puis appuie sur « Tester la connexion ».")
            bullet("Une fois connecté, la sauvegarde et la synchronisation se font immédiatement, puis uniquement quand les données changent ; à chaque ouverture, Note's vérifie si le dossier de données est à jour et ne fait rien s'il l'est.")
            bullet("Le serveur redémarre tout seul et se relance automatiquement avec la machine : aucun entretien n'est nécessaire.")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .notesGlass(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - Petits éléments

    private func cardTitle(icon: String, color: Color, title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 27, height: 27)
                .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title)
                .font(.system(size: 16, weight: .bold, design: .rounded))
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "circle.fill")
                .font(.system(size: 5))
                .foregroundColor(NotesPalette.accent)
                .padding(.top, 6)
            Text(text)
                .font(.system(size: 13.5))
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fieldRow(icon: String, title: String, placeholder: String, text: Binding<String>, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            NotesSettingsIconLabel(icon: icon, color: .gray, title: title)
            TextField(placeholder, text: text)
                .font(.system(size: 15, design: .monospaced))
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    // MARK: - Validation

    private static func makeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            return UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func isValidDomain(_ value: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard value.count >= 4, value.contains("."),
              !value.hasPrefix("."), !value.hasSuffix("."), !value.contains(".."),
              value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        return true
    }

    private static func isValidEmail(_ value: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@._+-')")
        return value.count <= 254 && value.contains("@") && !value.hasPrefix("@") && !value.hasSuffix("@")
            && value.unicodeScalars.allSatisfy({ allowed.contains($0) })
    }

    private static func isValidToken(_ value: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        return value.count >= 16 && value.count <= 128 && value.unicodeScalars.allSatisfy({ allowed.contains($0) })
    }
}
