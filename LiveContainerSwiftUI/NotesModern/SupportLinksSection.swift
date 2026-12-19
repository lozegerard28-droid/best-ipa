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
                Text("Build \(NotesVersion.build) • Architecture LiveContainer iOS 26")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                Text(LCUtils.getVersionInfo())
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                Text("Crédits : LiveContainer • outils de débogage d'après StikDebug et Husk • StikJIT • VPN local d'après StosVPN (SideStore) • bibliothèque idevice • téléchargements d'après Prism • données de carte © OpenStreetMap contributors")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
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

private struct SupportLinksPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
