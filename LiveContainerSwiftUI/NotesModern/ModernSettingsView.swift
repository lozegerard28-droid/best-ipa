//
//  ModernSettingsView.swift
//  Note's
//
//  Onglet Réglages façon app Réglages d'iOS : une page d'accueil avec des
//  groupes de lignes (icône, titre, valeur, chevron) et des sous-menus dédiés :
//  Apparence, Écran d'accueil, Sécurité & code secret, Contrôle parental,
//  Signature JIT-Less, Langue, Exécution & multitâche, Débogage & Android,
//  Comportement, Sauvegarde & synchronisation et Stockage.
//

import Foundation
import Security
import SwiftUI
import UIKit
import UserNotifications

struct ModernSettingsView: View {
    @EnvironmentObject private var sharedModel: SharedModel
    @ObservedObject private var security = NotesSecurityManager.shared
    @ObservedObject private var localNotesStore = LocalNotesStore.shared
    @ObservedObject private var parental = NotesParentalControlManager.shared
    @ObservedObject private var sync = NotesAutoBackupManager.shared

    @AppStorage("LCJITEnablerType", store: LCUtils.appGroupUserDefault) private var jitEnabler: JITEnablerType = .StikJIT

    @State private var certificateDataFound = false
    @State private var isViewAppeared = false
    @State private var showWhatsNewSheet = false
    @State private var successShow = false
    @State private var successInfo = ""
    @State private var errorShow = false
    @State private var errorInfo = ""

    var body: some View {
        NavigationView {
            ZStack {
                NotesAmbientWallpaper()

                List {
                    heroSection

                    Section {
                        NavigationLink {
                            NotesAppearanceSettingsView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "circle.lefthalf.filled",
                                color: .indigo,
                                title: "Apparence",
                                value: security.appearanceMode.title.loc
                            )
                        }

                        NavigationLink {
                            NotesSecuritySettingsView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "lock.shield.fill",
                                color: .red,
                                title: "Sécurité & code secret",
                                value: security.isPasscodeEnabled ? "\(security.passcodeLength) chiffres" : "Sans code"
                            )
                        }

                        NavigationLink {
                            NotesParentalSettingsGateView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "person.2.fill",
                                color: .green,
                                title: "Contrôle parental",
                                value: parentalValue
                            )
                        }

                        NavigationLink {
                            NotesSigningSettingsView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "checkmark.seal.fill",
                                color: certificateDataFound ? .green : .orange,
                                title: "Signature JIT-Less",
                                value: certificateDataFound ? "Certificat actif" : "Non configuré"
                            )
                        }
                    }

                    Section {
                        NavigationLink {
                            NotesHomeScreenSettingsView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "square.grid.3x3.square",
                                color: .orange,
                                title: "Écran d'accueil"
                            )
                        }

                        NavigationLink {
                            NotesLanguageListView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "globe",
                                color: .blue,
                                title: "Langue",
                                value: NotesLanguageManager.currentDisplayName
                            )
                        }
                    } header: {
                        Text("Interface")
                    }

                    Section {
                        NavigationLink {
                            NotesExecutionSettingsView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "bolt.fill",
                                color: .yellow,
                                title: "Exécution & multitâche",
                                value: jitEnabler.displayName
                            )
                        }

                        NavigationLink {
                            NotesToolsSettingsView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "terminal.fill",
                                color: .orange,
                                title: "Débogage & Android"
                            )
                        }

                        NavigationLink {
                            NotesBehaviorSettingsView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "switch.2",
                                color: .teal,
                                title: "Comportement"
                            )
                        }
                    } header: {
                        Text("Apps & exécution")
                    }

                    Section {
                        NavigationLink {
                            NotesBackupSettingsView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "externaldrive.fill.badge.timemachine",
                                color: .blue,
                                title: "Sauvegarde & synchronisation",
                                value: backupValue
                            )
                        }

                        NavigationLink {
                            NotesStorageSettingsView()
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "internaldrive.fill",
                                color: .gray,
                                title: "Stockage"
                            )
                        }

                        Button {
                            showWhatsNewSheet = true
                        } label: {
                            NotesSettingsMenuLabel(
                                icon: "gift.fill",
                                color: Color(red: 0.98, green: 0.56, blue: 0.06),
                                title: "Nouveautés de Note's \(NotesVersion.short)"
                            )
                        }
                        .foregroundColor(.primary)
                    } header: {
                        Text("Données & mises à jour")
                    } footer: {
                        Text("Sauvegarde automatique et synchronisation entre appareils, stockage et nettoyage, nouveautés de la version.")
                    }

                    // Tout en bas : soutien Ko-fi + GitHub
                    SupportLinksSection()

                    // Version de Note's : TOUJOURS tout en bas des réglages (jamais au milieu).
                    NotesVersionFooterSection {
                        sharedModel.developerMode = true
                    }
                }
                .listStyle(.insetGrouped)
                .notesHideScrollBackground()
                .navigationTitle("Réglages")
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .sheet(isPresented: $showWhatsNewSheet) {
            NotesWhatsNewView {
                showWhatsNewSheet = false
            }
        }
        .alert("Erreur", isPresented: $errorShow) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorInfo.loc)
        }
        .alert("Succès", isPresented: $successShow) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(successInfo.loc)
        }
        .onAppear {
            certificateDataFound = (LCSharedUtils.certificatePassword() != nil)
            if !isViewAppeared {
                isViewAppeared = true
                if sharedModel.selectedTab == .settings, let link = sharedModel.deepLink {
                    sharedModel.deepLink = nil
                    handleURL(url: link)
                }
            }
        }
        .onChange(of: sharedModel.deepLink) { link in
            guard sharedModel.selectedTab == .settings, let link else { return }
            sharedModel.deepLink = nil
            handleURL(url: link)
        }
    }

    // MARK: - Bannière d'en-tête

    private var heroSection: some View {
        Section {
            HStack(spacing: 15) {
                Image("NotesBrandIcon")
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .scaleEffect(1.08)
                    .frame(width: 62, height: 62)
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: 4)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) {
                        Text("Note's")
                            .font(.system(size: 21, weight: .bold, design: .rounded))
                        Text(NotesVersion.short)
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                LinearGradient(
                                    colors: [
                                        Color(red: 1.0, green: 0.62, blue: 0.10),
                                        Color(red: 0.94, green: 0.44, blue: 0.02)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: Capsule()
                            )
                    }

                    Text("\(sharedModel.apps.count + sharedModel.hiddenApps.count) app(s) • \(localNotesStore.activeNotesCount) note(s) locales")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)

                    HStack(spacing: 6) {
                        Label(
                            certificateDataFound ? "JIT-Less actif" : "Sans certificat",
                            systemImage: certificateDataFound ? "checkmark.seal.fill" : "clock.fill"
                        )
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(certificateDataFound ? .green : .orange)

                        Text("•")
                            .foregroundColor(.secondary)

                        Text(security.isPasscodeEnabled ? "Code actif" : "Sans code")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(security.isPasscodeEnabled ? .blue : .secondary)
                    }
                }
                Spacer()
            }
            .padding(.vertical, 6)
        }
    }

    // MARK: - Valeurs affichées dans les lignes

    private var parentalValue: String {
        guard parental.isEnabledAndProtected else { return "Désactivé" }
        if parental.temporaryUnlockRemaining > 0 { return "Déverrouillé" }
        if parental.pauseRemaining > 0 { return "En pause" }
        if parental.state.pendingRequest != nil { return "Demande en attente" }
        return "Actif"
    }

    private var backupValue: String {
        if !sync.isEnabled { return "Désactivée" }
        if sync.isSyncing { return "Synchronisation…" }
        if sync.pendingChanges { return "En attente" }
        if let date = sync.lastSyncDate {
            let f = DateFormatter()
            f.locale = Locale(identifier: "fr_FR")
            f.timeStyle = .short
            f.dateStyle = Calendar.current.isDateInToday(date) ? .none : .short
            return f.string(from: date)
        }
        return "Automatique"
    }

    // MARK: - Lien profond (callback certificat SideStore / AltStore)

    func handleURL(url: URL) {
        if url.host == "certificate",
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            let queryItems = comps.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
            guard let encodedCert = queryItems["cert"]?.removingPercentEncoding,
                  let password = queryItems["password"],
                  let certData = Data(base64Encoded: encodedCert) else { return }
            LCSharedUtils.storeCertificate(data: certData, password: password)
            certificateDataFound = true
            successInfo = "Certificat importé avec succès."
            successShow = true
        }
    }
}
