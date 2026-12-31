//
//  NotesParentalServerViews.swift
//  Note's
//
//  Onglets « Je suis parent » et « Je suis enfant » du contrôle parental
//  (serveur parent, mot de passe spécial, demandes de l'enfant, notifications
//  et actions à distance).
//

import SwiftUI
import UIKit

// MARK: - Formatage commun

private enum NotesParentalServerFormat {
    static let dateTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    static func date(_ value: Date?) -> String {
        guard let value else { return "Jamais" }
        return dateTime.string(from: value)
    }

    static func duration(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        if h > 0 { return "\(h) h \(String(format: "%02d", m))" }
        return "\(m) min"
    }
}

// MARK: - Onglet « Je suis parent »

struct NotesParentalParentServerSections: View {
    @ObservedObject private var sync = NotesParentalServerSync.shared

    @State private var serverInput = ""
    @State private var tokenInput = ""
    @State private var busy = false
    @State private var infoMessage: String?
    @State private var copied = false
    @State private var showRegenerateConfirm = false

    var body: some View {
        Group {
            if sync.isParent {
                connectedSection
                childSection
                actionsSection
                alertsSection
            } else {
                setupSection
                if let child = sync.cloudDoc?.child {
                    childSection
                    alertsSection
                }
            }
        }
        .onAppear {
            if serverInput.isEmpty { serverInput = sync.serverURL }
            sync.markAlertsRead()
        }
        .confirmationDialog("Créer un nouveau mot de passe spécial ?", isPresented: $showRegenerateConfirm, titleVisibility: .visible) {
            Button("Nouveau mot de passe spécial") {
                Task {
                    busy = true
                    let ok = await sync.regenerateParentPassword()
                    busy = false
                    if ok {
                        copied = false
                        infoMessage = "Nouveau mot de passe créé. Le téléphone enfant doit saisir ce nouveau mot de passe."
                    }
                }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("L'ancien mot de passe spécial ne fonctionnera plus. Les règles et l'historique sont conservés.")
        }
    }

    // MARK: Configuration du parent

    private var setupSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "person.2.badge.gearshape.fill")
                        .foregroundColor(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.indigo, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text("Téléphone parent")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                }
                Text("Configure ici le serveur parent, puis crée le mot de passe spécial que le téléphone enfant utilisera. Ce serveur est indépendant du serveur de sauvegarde : tu peux utiliser la même adresse ou un autre serveur Note's.")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            TextField("Adresse du serveur parent (ex. https://sync.exemple.com)", text: $serverInput)
                .font(.system(size: 15, design: .monospaced))
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)

            SecureField("Code d'accès du serveur", text: $tokenInput)
                .font(.system(size: 15, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)

            Button {
                Task {
                    busy = true
                    infoMessage = nil
                    let ok = await sync.setupParent(url: serverInput, adminToken: tokenInput)
                    busy = false
                    if ok {
                        tokenInput = ""
                        copied = false
                        infoMessage = "Serveur parent configuré. Le mot de passe spécial est prêt ci-dessous : donne-le au téléphone enfant."
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if busy {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "key.horizontal.fill")
                    }
                    Text(busy ? "Configuration…" : "Créer le mot de passe spécial et connecter")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.indigo, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(busy)

            if let error = sync.lastError, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let infoMessage {
                Label(infoMessage, systemImage: "checkmark.seal.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Je suis parent")
        } footer: {
            Text("Le code d'accès du serveur sert uniquement à créer le mot de passe spécial depuis ce téléphone. L'enfant n'aura que l'adresse du serveur parent et ce mot de passe spécial.")
        }
    }

    // MARK: Parent connecté

    private var connectedSection: some View {
        Section {
            HStack {
                NotesParentalRowLabel(icon: "server.rack", color: .indigo, title: "Serveur parent")
                Spacer()
                Text(sync.serverURL.replacingOccurrences(of: "https://", with: ""))
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            HStack {
                NotesParentalRowLabel(icon: "checkmark.circle.fill", color: .green, title: "État")
                Spacer()
                Text(sync.isSyncing ? "Synchronisation…" : "Connecté")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(sync.isSyncing ? .orange : .green)
            }

            HStack {
                NotesParentalRowLabel(icon: "clock.arrow.circlepath", color: .gray, title: "Dernière synchro")
                Spacer()
                Text(NotesParentalServerFormat.date(sync.lastSyncDate))
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    NotesParentalRowLabel(icon: "key.fill", color: .orange, title: "Mot de passe spécial")
                    Spacer()
                    Button {
                        UIPasteboard.general.string = sync.specialPassword
                        UISelectionFeedbackGenerator().selectionChanged()
                        copied = true
                    } label: {
                        Label(copied ? "Copié" : "Copier", systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc.fill")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.indigo)
                }
                Text(sync.specialPassword.isEmpty ? "—" : sync.specialPassword)
                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text("À saisir sur le téléphone enfant dans l'onglet « Je suis enfant ». Ne le communique pas à l'enfant.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                showRegenerateConfirm = true
            } label: {
                NotesParentalRowLabel(icon: "arrow.triangle.2.circlepath", color: .orange, title: "Créer un nouveau mot de passe spécial")
            }
            .foregroundColor(.primary)
            .disabled(busy || sync.isSyncing)

            Button {
                sync.syncNow()
            } label: {
                NotesParentalRowLabel(icon: "arrow.clockwise.circle.fill", color: .blue, title: "Synchroniser maintenant")
            }
            .foregroundColor(.primary)

            Button(role: .destructive) {
                infoMessage = nil
                sync.disconnect()
            } label: {
                NotesParentalRowLabel(icon: "xmark.circle.fill", color: .red, title: "Déconnecter ce téléphone du serveur parent")
            }

            if let error = sync.lastError, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let infoMessage {
                Label(infoMessage, systemImage: "checkmark.seal.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Je suis parent")
        } footer: {
            Text("Les règles définies dans l'onglet « Réglages » de ce téléphone sont envoyées au téléphone enfant à chaque modification. Les demandes de temps et l'activité de l'enfant arrivent ici.")
        }
    }

    // MARK: Enfant / demandes

    @ViewBuilder
    private var childSection: some View {
        if let child = sync.cloudDoc?.child {
            Section {
                HStack {
                    NotesParentalRowLabel(icon: "iphone", color: .blue, title: "Téléphone enfant")
                    Spacer()
                    Text(child.deviceName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                HStack {
                    NotesParentalRowLabel(icon: "clock.arrow.circlepath", color: .gray, title: "Dernière activité")
                    Spacer()
                    Text(NotesParentalServerFormat.date(child.lastSeen))
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
                HStack {
                    NotesParentalRowLabel(icon: "hourglass", color: .purple, title: "Temps utilisé aujourd'hui")
                    Spacer()
                    Text(NotesParentalServerFormat.duration(child.todayUsedSeconds))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                if let remaining = child.todayRemainingMinutes {
                    HStack {
                        NotesParentalRowLabel(icon: "timer", color: .green, title: "Temps restant")
                        Spacer()
                        Text(NotesParentalControlManager.formatMinutes(remaining))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                }

                if let request = child.pendingRequest, request.status == "pending" {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "bubble.left.fill")
                                .foregroundColor(.orange)
                            Text("Demande de temps supplémentaire")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        Text("+\(request.requestedMinutes) min pour \(request.appName.isEmpty ? "Note's" : request.appName)\(request.reason.isEmpty ? "" : " — « \(request.reason) »")")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            Button {
                                sync.approveRequest(request)
                            } label: {
                                Text("Accorder +\(request.requestedMinutes) min")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Color.green, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(sync.isSyncing)

                            Button {
                                sync.refuseRequest(request)
                            } label: {
                                Text("Refuser")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.red)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Color.red.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(sync.isSyncing)
                        }
                    }
                    .padding(.vertical, 4)
                } else {
                    Text("Aucune demande en attente.")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
            } header: {
                Text("Téléphone enfant")
            } footer: {
                Text("La réponse est envoyée au téléphone enfant dès sa prochaine synchronisation (ouverture de l'app ou toutes les 25 s).")
            }
        } else if sync.isParent {
            Section {
                Text("En attente de la première connexion du téléphone enfant. Il doit saisir l'adresse du serveur parent et le mot de passe spécial dans l'onglet « Je suis enfant ».")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Téléphone enfant")
            }
        }
    }

    // MARK: Actions à distance

    private var actionsSection: some View {
        Section {
            Button {
                sync.sendAction(kind: "bonus", minutes: 15)
            } label: {
                NotesParentalRowLabel(icon: "plus.circle.fill", color: .green, title: "Accorder +15 min")
            }
            .foregroundColor(.primary)
            .disabled(sync.isSyncing)

            Button {
                sync.sendAction(kind: "pause", minutes: 1)
            } label: {
                NotesParentalRowLabel(icon: "pause.circle.fill", color: .indigo, title: "Mettre en pause 1 h")
            }
            .foregroundColor(.primary)
            .disabled(sync.isSyncing)

            Button {
                sync.sendAction(kind: "resume")
            } label: {
                NotesParentalRowLabel(icon: "play.circle.fill", color: .blue, title: "Reprendre les règles")
            }
            .foregroundColor(.primary)
            .disabled(sync.isSyncing)

            Button {
                sync.sendAction(kind: "lock")
            } label: {
                NotesParentalRowLabel(icon: "lock.fill", color: .orange, title: "Verrouiller maintenant")
            }
            .foregroundColor(.primary)
            .disabled(sync.isSyncing)

            Button {
                sync.sendAction(kind: "resetUsage")
            } label: {
                NotesParentalRowLabel(icon: "arrow.counterclockwise.circle.fill", color: .red, title: "Réinitialiser le temps du jour")
            }
            .foregroundColor(.primary)
            .disabled(sync.isSyncing)
        } header: {
            Text("Actions à distance")
        } footer: {
            Text("Les actions sont appliquées sur le téléphone enfant à sa prochaine synchronisation.")
        }
    }

    // MARK: Notifications dans l'app

    @ViewBuilder
    private var alertsSection: some View {
        Section {
            if sync.alerts.isEmpty {
                Text("Aucune notification pour le moment. Une alerte apparaît ici et une notification locale est envoyée dès que l'enfant demande du temps ou qu'un événement important se produit.")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(sync.alerts.prefix(10)) { alert in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(alert.title)
                                .font(.system(size: 14, weight: .semibold))
                            Spacer()
                            Text(NotesParentalServerFormat.date(alert.date))
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                        }
                        Text(alert.body)
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                }
                Button {
                    sync.markAlertsRead()
                } label: {
                    Text("Tout marquer comme lu")
                        .font(.system(size: 13, weight: .semibold))
                }
            }
        } header: {
            Text("Notifications")
        } footer: {
            Text("Note's vérifie les demandes et l'activité de l'enfant à chaque ouverture et toutes les 25 s quand l'app est ouverte : une notification locale est affichée sur ce téléphone et l'alerte reste dans cette liste.")
        }
    }
}

// MARK: - Onglet « Je suis enfant »

struct NotesParentalChildServerSections: View {
    @ObservedObject private var sync = NotesParentalServerSync.shared

    @State private var serverInput = ""
    @State private var passwordInput = ""
    @State private var busy = false
    @State private var infoMessage: String?

    var body: some View {
        Group {
            if sync.isChild {
                connectedSection
            } else if sync.isParent {
                parentNoticeSection
            } else {
                connectSection
            }
        }
        .onAppear {
            if serverInput.isEmpty { serverInput = sync.serverURL }
        }
    }

    private var connectSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "iphone.gen2")
                        .foregroundColor(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.blue, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text("Connecter au serveur parent")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                }
                Text("Si ce téléphone est le téléphone de l'enfant, connecte-le au serveur parent. Le téléphone parent doit d'abord avoir créé le mot de passe spécial dans l'onglet « Je suis parent ».")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            TextField("Adresse du serveur parent (ex. https://sync.exemple.com)", text: $serverInput)
                .font(.system(size: 15, design: .monospaced))
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)

            SecureField("Mot de passe spécial", text: $passwordInput)
                .font(.system(size: 15, design: .monospaced))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled(true)

            Button {
                Task {
                    busy = true
                    infoMessage = nil
                    let ok = await sync.connectChild(url: serverInput, password: passwordInput)
                    busy = false
                    if ok {
                        passwordInput = ""
                        infoMessage = "Téléphone connecté au serveur parent. Les règles du parent sont appliquées et les demandes lui sont envoyées."
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if busy {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "link")
                    }
                    Text(busy ? "Connexion…" : "Connecter ce téléphone au serveur parent")
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.blue, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(busy)

            if let error = sync.lastError, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let infoMessage {
                Label(infoMessage, systemImage: "checkmark.seal.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Je suis enfant")
        } footer: {
            Text("Le serveur parent est indépendant du serveur de sauvegarde. Demande l'adresse du serveur parent et le mot de passe spécial au téléphone parent. Ce téléphone envoie ses demandes de temps et son activité de contrôle parental au parent.")
        }
    }

    private var connectedSection: some View {
        Section {
            HStack {
                NotesParentalRowLabel(icon: "server.rack", color: .blue, title: "Serveur parent")
                Spacer()
                Text(sync.serverURL.replacingOccurrences(of: "https://", with: ""))
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            HStack {
                NotesParentalRowLabel(icon: "checkmark.circle.fill", color: .green, title: "État")
                Spacer()
                Text(sync.isSyncing ? "Synchronisation…" : "Connecté au serveur parent")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(sync.isSyncing ? .orange : .green)
            }
            HStack {
                NotesParentalRowLabel(icon: "clock.arrow.circlepath", color: .gray, title: "Dernière synchro")
                Spacer()
                Text(NotesParentalServerFormat.date(sync.lastSyncDate))
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
            }
            if let child = sync.cloudDoc?.child {
                HStack {
                    NotesParentalRowLabel(icon: "timer", color: .purple, title: "Temps utilisé aujourd'hui")
                    Spacer()
                    Text(NotesParentalServerFormat.duration(child.todayUsedSeconds))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.secondary)
                }
            }
            if let rulesAt = sync.cloudDoc?.rulesUpdatedAt, rulesAt > 0 {
                HStack {
                    NotesParentalRowLabel(icon: "slider.horizontal.3", color: .green, title: "Règles reçues")
                    Spacer()
                    Text(NotesParentalServerFormat.date(Date(timeIntervalSince1970: rulesAt)))
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
            }

            Button {
                sync.syncNow()
            } label: {
                NotesParentalRowLabel(icon: "arrow.clockwise.circle.fill", color: .blue, title: "Synchroniser maintenant")
            }
            .foregroundColor(.primary)

            Button(role: .destructive) {
                infoMessage = nil
                sync.disconnect()
            } label: {
                NotesParentalRowLabel(icon: "xmark.circle.fill", color: .red, title: "Déconnecter du serveur parent")
            }

            if let error = sync.lastError, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let infoMessage {
                Label(infoMessage, systemImage: "checkmark.seal.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Je suis enfant")
        } footer: {
            Text("Les règles du téléphone parent sont appliquées automatiquement à ce téléphone. Les demandes de temps supplémentaire et les événements importants sont envoyés au parent, qui peut accorder un bonus, mettre en pause ou verrouiller à distance.")
        }
    }

    private var parentNoticeSection: some View {
        Section {
            Label("Ce téléphone est configuré comme téléphone parent.", systemImage: "person.2.fill")
                .font(.system(size: 14, weight: .semibold))
            Text("Pour connecter un téléphone enfant, ouvre l'onglet « Je suis enfant » sur le téléphone de l'enfant et saisis l'adresse du serveur parent avec le mot de passe spécial créé dans l'onglet « Je suis parent ».")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("Je suis enfant")
        }
    }
}
