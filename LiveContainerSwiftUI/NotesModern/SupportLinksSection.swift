//
//  SupportLinksSection.swift
//  Bas des réglages : bouton Ko-fi (widget officiel reproduit nativement) + lien GitHub.
//

import SwiftUI
import UIKit

// MARK: - Liens de soutien (Ko-fi + GitHub)
//
// Reproduction native du widget Ko-fi officiel (« Support me on Ko-fi », #72a4f2, T6S12AUCBR) :
// le script JavaScript du widget ne peut pas tourner dans une interface native, on dessine donc
// le même bouton (tasse Ko-fi + cœur) et on ouvre la page Ko-fi dans Safari.

enum SupportLinks {
    static let kofiURL = URL(string: "https://ko-fi.com/T6S12AUCBR")!
    static let githubURL = URL(string: "https://github.com/anonymousdev-1")!
    static let githubDisplay = "github.com/anonymousdev-1"
    static var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
    }

    static let kofiBlue = UIColor(red: 0x72 / 255.0, green: 0xA4 / 255.0, blue: 0xF2 / 255.0, alpha: 1)
    static let kofiRed = UIColor(red: 1.0, green: 0x5E / 255.0, blue: 0x5B / 255.0, alpha: 1)

    static let kofiCupImage: UIImage = kofiCup(side: 28)
    static let githubMarkImage: UIImage = githubMark(side: 24)

    static func open(_ url: URL) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    /// Logo GitHub (Octicon « mark-github »), grille 16 × 16.
    static func githubMarkPath() -> UIBezierPath {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: 8, y: 0))
        p.addCurve(to: CGPoint(x: 16, y: 8), controlPoint1: CGPoint(x: 12.42, y: 0), controlPoint2: CGPoint(x: 16, y: 3.58))
        p.addCurve(to: CGPoint(x: 10.55, y: 15.59), controlPoint1: CGPoint(x: 15.9991, y: 11.437), controlPoint2: CGPoint(x: 13.8064, y: 14.4907))
        p.addCurve(to: CGPoint(x: 10, y: 15.21), controlPoint1: CGPoint(x: 10.15, y: 15.67), controlPoint2: CGPoint(x: 10, y: 15.42))
        p.addCurve(to: CGPoint(x: 10.01, y: 13.01), controlPoint1: CGPoint(x: 10, y: 14.94), controlPoint2: CGPoint(x: 10.01, y: 14.08))
        p.addCurve(to: CGPoint(x: 9.47, y: 11.53), controlPoint1: CGPoint(x: 10.01, y: 12.26), controlPoint2: CGPoint(x: 9.76, y: 11.78))
        p.addCurve(to: CGPoint(x: 13.12, y: 7.58), controlPoint1: CGPoint(x: 11.25, y: 11.33), controlPoint2: CGPoint(x: 13.12, y: 10.65))
        p.addCurve(to: CGPoint(x: 12.3, y: 5.43), controlPoint1: CGPoint(x: 13.12, y: 6.7), controlPoint2: CGPoint(x: 12.81, y: 5.99))
        p.addCurve(to: CGPoint(x: 12.22, y: 3.31), controlPoint1: CGPoint(x: 12.38, y: 5.23), controlPoint2: CGPoint(x: 12.66, y: 4.41))
        p.addCurve(to: CGPoint(x: 10.02, y: 4.13), controlPoint1: CGPoint(x: 12.22, y: 3.31), controlPoint2: CGPoint(x: 11.55, y: 3.09))
        p.addCurve(to: CGPoint(x: 8.02, y: 3.86), controlPoint1: CGPoint(x: 9.38, y: 3.95), controlPoint2: CGPoint(x: 8.7, y: 3.86))
        p.addCurve(to: CGPoint(x: 6.02, y: 4.13), controlPoint1: CGPoint(x: 7.34, y: 3.86), controlPoint2: CGPoint(x: 6.66, y: 3.95))
        p.addCurve(to: CGPoint(x: 3.82, y: 3.31), controlPoint1: CGPoint(x: 4.49, y: 3.1), controlPoint2: CGPoint(x: 3.82, y: 3.31))
        p.addCurve(to: CGPoint(x: 3.74, y: 5.43), controlPoint1: CGPoint(x: 3.38, y: 4.41), controlPoint2: CGPoint(x: 3.66, y: 5.23))
        p.addCurve(to: CGPoint(x: 2.92, y: 7.58), controlPoint1: CGPoint(x: 3.23, y: 5.99), controlPoint2: CGPoint(x: 2.92, y: 6.7))
        p.addCurve(to: CGPoint(x: 6.56, y: 11.53), controlPoint1: CGPoint(x: 2.92, y: 10.64), controlPoint2: CGPoint(x: 4.78, y: 11.33))
        p.addCurve(to: CGPoint(x: 6.05, y: 12.6), controlPoint1: CGPoint(x: 6.33, y: 11.73), controlPoint2: CGPoint(x: 6.12, y: 12.08))
        p.addCurve(to: CGPoint(x: 3.72, y: 11.94), controlPoint1: CGPoint(x: 5.59, y: 12.81), controlPoint2: CGPoint(x: 4.44, y: 13.15))
        p.addCurve(to: CGPoint(x: 2.49, y: 11.12), controlPoint1: CGPoint(x: 3.57, y: 11.7), controlPoint2: CGPoint(x: 3.12, y: 11.11))
        p.addCurve(to: CGPoint(x: 2.5, y: 11.65), controlPoint1: CGPoint(x: 1.82, y: 11.13), controlPoint2: CGPoint(x: 2.22, y: 11.5))
        p.addCurve(to: CGPoint(x: 3.32, y: 12.78), controlPoint1: CGPoint(x: 2.84, y: 11.84), controlPoint2: CGPoint(x: 3.23, y: 12.55))
        p.addCurve(to: CGPoint(x: 6.01, y: 13.72), controlPoint1: CGPoint(x: 3.48, y: 13.23), controlPoint2: CGPoint(x: 4, y: 14.09))
        p.addCurve(to: CGPoint(x: 6.02, y: 15.21), controlPoint1: CGPoint(x: 6.01, y: 14.39), controlPoint2: CGPoint(x: 6.02, y: 15.02))
        p.addCurve(to: CGPoint(x: 5.47, y: 15.59), controlPoint1: CGPoint(x: 6.02, y: 15.42), controlPoint2: CGPoint(x: 5.87, y: 15.66))
        p.addCurve(to: CGPoint(x: -0, y: 8), controlPoint1: CGPoint(x: 2.2022, y: 14.5023), controlPoint2: CGPoint(x: -0.0018, y: 11.4441))
        p.addCurve(to: CGPoint(x: 8, y: 0), controlPoint1: CGPoint(x: 0, y: 3.58), controlPoint2: CGPoint(x: 3.58, y: 0))
        p.close()
        return p
    }

    static func githubMark(side: CGFloat) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let image = renderer.image { _ in
            let p = githubMarkPath()
            p.apply(CGAffineTransform(scaleX: side / 16, y: side / 16))
            UIColor.black.setFill()
            p.fill()
        }
        return image.withRenderingMode(.alwaysTemplate)
    }

    /// Tasse Ko-fi blanche avec cœur rouge, grille 24 × 24.
    static func kofiCup(side: CGFloat) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let image = renderer.image { ctx in
            ctx.cgContext.scaleBy(x: side / 24, y: side / 24)
            let handle = UIBezierPath(roundedRect: CGRect(x: 13.6, y: 8.4, width: 7.4, height: 7.0), cornerRadius: 3.5)
            handle.lineWidth = 2.3
            UIColor.white.setStroke()
            handle.stroke()
            let body = UIBezierPath(roundedRect: CGRect(x: 2.4, y: 5.6, width: 14.2, height: 13.6),
                                    byRoundingCorners: [.bottomLeft, .bottomRight, .topLeft, .topRight],
                                    cornerRadii: CGSize(width: 1.6, height: 1.6))
            let bottom = UIBezierPath(roundedRect: CGRect(x: 2.4, y: 8.0, width: 14.2, height: 11.2),
                                      byRoundingCorners: [.bottomLeft, .bottomRight],
                                      cornerRadii: CGSize(width: 5, height: 5))
            UIColor.white.setFill()
            body.addClip()
            bottom.fill()
            UIBezierPath(rect: CGRect(x: 2.4, y: 5.6, width: 14.2, height: 6)).fill()
            ctx.cgContext.resetClip()
            kofiRed.setFill()
            heartPath(in: CGRect(x: 6.2, y: 9.4, width: 6.6, height: 6.0)).fill()
        }
        return image.withRenderingMode(.alwaysOriginal)
    }

    private static func heartPath(in r: CGRect) -> UIBezierPath {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        let p = UIBezierPath()
        p.move(to: pt(0.5, 0.95))
        p.addCurve(to: pt(0, 0.3), controlPoint1: pt(0.15, 0.68), controlPoint2: pt(0, 0.5))
        p.addCurve(to: pt(0.27, 0), controlPoint1: pt(0, 0.12), controlPoint2: pt(0.12, 0))
        p.addCurve(to: pt(0.5, 0.16), controlPoint1: pt(0.38, 0), controlPoint2: pt(0.46, 0.06))
        p.addCurve(to: pt(0.73, 0), controlPoint1: pt(0.54, 0.06), controlPoint2: pt(0.62, 0))
        p.addCurve(to: pt(1, 0.3), controlPoint1: pt(0.88, 0), controlPoint2: pt(1, 0.12))
        p.addCurve(to: pt(0.5, 0.95), controlPoint1: pt(1, 0.5), controlPoint2: pt(0.85, 0.68))
        p.close()
        return p
    }
}

struct SupportLinksSection: View {
    var body: some View {
        Section {
            VStack(spacing: 10) {
                Button {
                    SupportLinks.open(SupportLinks.kofiURL)
                } label: {
                    HStack(spacing: 10) {
                        Image(uiImage: SupportLinks.kofiCupImage)
                        Text("Me soutenir sur Ko-fi")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(SupportLinks.kofiBlue))
                    )
                    .shadow(color: Color(SupportLinks.kofiBlue).opacity(0.35), radius: 8, x: 0, y: 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SupportLinksPressStyle())
                .accessibilityHint(Text(verbatim: "ko-fi.com/T6S12AUCBR"))

                Button {
                    SupportLinks.open(SupportLinks.githubURL)
                } label: {
                    HStack(spacing: 12) {
                        Image(uiImage: SupportLinks.githubMarkImage)
                            .renderingMode(.template)
                            .resizable()
                            .frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Mon GitHub")
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                            Text(verbatim: SupportLinks.githubDisplay)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .opacity(0.7)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 13, weight: .bold))
                            .opacity(0.7)
                    }
                    .foregroundColor(Color(UIColor.systemBackground))
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.primary)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(SupportLinksPressStyle())
            }
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 2, bottom: 6, trailing: 2))
        } header: {
            Text("Soutenir le projet")
        } footer: {
            Text("Merci pour votre soutien ❤️")
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 6)
                .padding(.bottom, 24)
        }
    }
}

// MARK: - Version de Note's (TOUJOURS tout en bas des réglages)

enum NotesVersion {
    /// Version courte lue dans l'Info.plist du bundle (jamais codée en dur).
    static var short: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "—"
    }

    /// Numéro de build lu dans l'Info.plist du bundle.
    static var build: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "—"
    }

    static var display: String { "\(short) (\(build))" }
}

/// Dernière section de la page Réglages : version à jour + crédits.
struct NotesVersionFooterSection: View {
    var onSecretTap: (() -> Void)? = nil

    var body: some View {
        Section {
            VStack(spacing: 6) {
                Text("Note's v\(NotesVersion.short)")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                #if NOTES_IOS15
                Text("Build \(NotesVersion.build) • Version iOS 15 (sans iCTRL)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                #else
                Text("Build \(NotesVersion.build) • Architecture LiveContainer iOS 26")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                #endif
                Text(LCUtils.getVersionInfo())
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                #if NOTES_IOS15
                Text("Crédits : LiveContainer • StikDebug • StikJIT • Henge • Husk • idevice • StosVPN & SideStore • AltStore • Prism • ZSign • litehook • OpenSSL • libarchive • OpenStreetMap contributors • Caddy")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
                #else
                Text("Crédits : LiveContainer • StikDebug • StikJIT • Henge • Husk • idevice • StosVPN & SideStore • AltStore • Prism • iCTRL (OpenMinis) • ZSign • litehook • OpenSSL • libarchive • OpenStreetMap contributors • Caddy")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
                #endif
                NavigationLink {
                    NotesLicensesView()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "doc.text.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 27, height: 27)
                            .background(Color.gray, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        Text("Licences & crédits")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.primary)
                        Spacer(minLength: 8)
                        Text("Tous les projets")
                            .font(.system(size: 12.5))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .contentShape(Rectangle())
            .onTapGesture(count: 5) {
                onSecretTap?()
            }
        } footer: {
            Text(verbatim: "Version \(NotesVersion.display)")
                .font(.system(size: 10, design: .rounded))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.bottom, 12)
        }
    }
}

// MARK: - Licences & crédits (tous les projets utilisés)

struct NotesLicensesView: View {
    private struct Credit: Identifiable {
        let id = UUID()
        let name: String
        let role: String
        let license: String
        let url: URL?
    }

    private struct CreditGroup: Identifiable {
        let id = UUID()
        let title: String
        let icon: String
        let color: Color
        let items: [Credit]
    }

    private var automationCredits: [Credit] {
        var items: [Credit] = [
            Credit(name: "Prism", role: "Téléchargement segmenté avec reprise et vérification de taille (portage Swift/Foundation de prism-download-manager).", license: "MIT", url: URL(string: "https://github.com/FortoGraphy/prism-download-manager"))
        ]
        #if !NOTES_IOS15
        items.append(Credit(name: "iCTRL", role: "Moteur d'automatisation XCUITest — OpenMinis (runner iCTRLUITests-Runner redistribué avec sa licence).", license: "Apache-2.0", url: URL(string: "https://github.com/OpenMinis/iCTRL")))
        #endif
        return items
    }

    private var groups: [CreditGroup] {
        [
        CreditGroup(title: "Note's", icon: "app.badge.fill", color: NotesPalette.accent, items: [
            Credit(name: "Note's", role: "Application, design, fonctionnalités et traductions — anonymousdev-1, d'après LiveContainer.", license: "AGPL-3.0", url: URL(string: "https://github.com/anonymousdev-1/Note-s"))
        ]),
        CreditGroup(title: "Moteur et base", icon: "cube.fill", color: .blue, items: [
            Credit(name: "LiveContainer", role: "Moteur d'exécution d'apps iOS sans installation — Duy Tran (khanhduytran0) et contributeurs.", license: "AGPL-3.0", url: URL(string: "https://github.com/LiveContainer/LiveContainer"))
        ]),
        CreditGroup(title: "Débogage, JIT et multitâche", icon: "bolt.fill", color: .yellow, items: [
            Credit(name: "StikDebug", role: "Outils de débogage sur l'appareil, appairage, JIT, disque développeur et simulation GPS (adaptés dans StikKit).", license: "AGPL-3.0", url: URL(string: "https://github.com/StikDebug/StikDebug")),
            Credit(name: "StikJIT", role: "Activation du JIT par tunnel RSD sur l'appareil.", license: "MPL-2.0", url: URL(string: "https://github.com/StikDebug/StikJIT")),
            Credit(name: "Henge", role: "Aide JIT intégrée et API privées d'extension (inspiration de JITHelper).", license: "GPL-2.0-or-later", url: URL(string: "https://github.com/Leviidev/Henge")),
            Credit(name: "Husk", role: "Traduction Android (couche native et Java), aide JIT et méthode de boucle locale.", license: "GPL-2.0-or-later", url: URL(string: "https://github.com/Leviidev/Husk")),
            Credit(name: "idevice", role: "Bibliothèque d'accès aux services iOS (lockdown, disque développeur, localisation) — Jackson Coxson.", license: "MIT", url: URL(string: "https://github.com/jkcoxson/idevice")),
            Credit(name: "libplist", role: "Listes de propriétés Apple, utilisée par idevice (libimobiledevice).", license: "LGPL-2.1-or-later", url: URL(string: "https://github.com/libimobiledevice/libplist"))
        ]),
        CreditGroup(title: "VPN, boucle locale et installation", icon: "shield.lefthalf.filled", color: .indigo, items: [
            Credit(name: "StosVPN", role: "Principe de la boucle locale 10.7.0.1 — SideStore Team (profil loopback adapté).", license: "Licence StosVPN (permissive, type MIT)", url: URL(string: "https://github.com/SideStore/StosVPN")),
            Credit(name: "SideStore", role: "Import du certificat de signature, rafraîchissement et intégration des instances (SideStoreSupport).", license: "AGPL-3.0", url: URL(string: "https://github.com/SideStore/SideStore")),
            Credit(name: "AltStore", role: "Origine de l'intégration certificat / catalogue et du format des sources.", license: "AGPL-3.0", url: URL(string: "https://github.com/altstoreio/AltStore")),
            Credit(name: "LocalDevVPN, Clash Mi", role: "Applications compagnes facultatives pour la boucle locale (non incluses dans Note's).", license: "Applications tierces", url: nil)
        ]),
        CreditGroup(title: "Signature et outils", icon: "checkmark.seal.fill", color: .green, items: [
            Credit(name: "ZSign", role: "Signature des IPA sur l'appareil — zhlynn.", license: "MIT", url: URL(string: "https://github.com/zhlynn/zsign")),
            Credit(name: "litehook", role: "Crochetage léger utilisé par LiveContainer — opa334.", license: "MIT", url: URL(string: "https://github.com/opa334/litehook")),
            Credit(name: "OpenSSL", role: "Chiffrement et certificats (OpenSSL.xcframework de krzyzanowskim).", license: "Apache-2.0", url: URL(string: "https://github.com/krzyzanowskim/OpenSSL")),
            Credit(name: "libarchive", role: "Extraction des archives (IPA, ZIP, sauvegardes) — Tim Kientzle.", license: "BSD-2-Clause", url: URL(string: "https://github.com/libarchive/libarchive"))
        ]),
        CreditGroup(title: "Téléchargements, sources et automatisation", icon: "arrow.down.circle.fill", color: .teal, items: automationCredits),
        CreditGroup(title: "Cartes, GPS et données", icon: "map.fill", color: .orange, items: [
            Credit(name: "OpenStreetMap contributors", role: "Données de carte, réseau routier, limitations de vitesse et fonds de carte hors ligne.", license: "ODbL 1.0", url: URL(string: "https://www.openstreetmap.org/copyright")),
            Credit(name: "Overpass API", role: "Interrogation du réseau routier OpenStreetMap (openstreetmap.fr, openstreetmap.de, maps.mail.ru).", license: "Service public OSM", url: URL(string: "https://overpass-api.de"))
        ]),
        CreditGroup(title: "Serveur de synchronisation Note's", icon: "server.rack", color: .purple, items: [
            Credit(name: "Python", role: "Serveur de synchronisation autonome, sans dépendance externe.", license: "PSF License", url: URL(string: "https://docs.python.org/3/license.html")),
            Credit(name: "Caddy", role: "HTTPS automatique avec certificat Let's Encrypt pour le serveur.", license: "Apache-2.0", url: URL(string: "https://github.com/caddyserver/caddy"))
        ])
        ]
    }

    var body: some View {
        List {
            ForEach(groups) { group in
                Section {
                    ForEach(group.items) { item in
                        if let url = item.url {
                            Button {
                                SupportLinks.open(url)
                            } label: {
                                creditRow(item, showsLink: true)
                            }
                            .buttonStyle(.plain)
                        } else {
                            creditRow(item, showsLink: false)
                        }
                    }
                } header: {
                    HStack(spacing: 8) {
                        Image(systemName: group.icon)
                            .foregroundColor(group.color)
                        Text(group.title)
                    }
                }
            }

            Section {
                Text("Chaque projet reste la propriété de ses auteurs et est utilisé selon sa licence. Note's est distribué sous AGPL-3.0 ; ces mentions sont fournies même lorsqu'elles ne sont pas obligatoires.")
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .notesGlassSettingsPage()
        .navigationTitle("Licences & crédits")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func creditRow(_ item: Credit, showsLink: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.primary)
                Text(item.role)
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Text(item.license)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(NotesPalette.accent)
            }
            Spacer(minLength: 8)
            if showsLink {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                    .padding(.top, 3)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

private struct SupportLinksPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
