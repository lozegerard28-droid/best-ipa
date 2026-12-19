//
//  AndroidIconExtractor.swift
//  Note's
//
//  Extracts the real launcher icon, app label and package name from APK,
//  XAPK, APKM and APKS files without running Android.
//
//  The binary manifest / resource-table reader is adapted from Husk
//  (src/app/Husk/ApkMetadata.swift, GPL-2.0-or-later) and the adaptive-icon
//  composition follows Husk's TranslationLayer.swift. See THIRD-PARTY credits
//  in Settings and the project LICENSE (AGPL-3.0).
//

import Foundation
import UIKit

struct AndroidAppMetadata {
    var label: String?
    var packageName: String?
    /// PNG bytes, already normalised to a reasonable launcher size.
    var iconPNG: Data?
}

enum AndroidIconExtractor {
    private static let maxManifestBytes: UInt = 8 << 20
    private static let maxResourcesBytes: UInt = 64 << 20
    private static let maxIconBytes: UInt = 16 << 20
    private static let maxAdaptiveXMLBytes: UInt = 4 << 20
    private static let bundleExtensions: Set<String> = ["xapk", "apkm", "apks"]

    /// Reads metadata + icon from an imported Android package. Safe to call off the main thread.
    static func extract(for url: URL, format: String) -> AndroidAppMetadata? {
        let ext = (format.isEmpty ? url.pathExtension : format).lowercased()
        if bundleExtensions.contains(ext) {
            return extractFromBundle(url)
        }
        return extractFromAPK(url)
    }

    // MARK: - APK

    private static func extractFromAPK(_ url: URL) -> AndroidAppMetadata? {
        let path = url.path
        guard let manifest = LCZipReadEntry(path, "AndroidManifest.xml", maxManifestBytes) else {
            return nil
        }

        var meta = AndroidAppMetadata()
        meta.packageName = ApkMetadata.packageName(manifest)

        if let arsc = LCZipReadEntry(path, "resources.arsc", maxResourcesBytes) {
            let info = ApkMetadata.read(manifest: manifest, resources: arsc)
            meta.label = info.label
            if let iconEntry = info.iconEntry {
                if iconEntry.lowercased().hasSuffix(".xml") {
                    if let image = adaptiveIcon(apkPath: path, xmlEntry: iconEntry, resources: arsc) {
                        meta.iconPNG = normalisedPNG(from: image)
                    }
                } else if let data = LCZipReadEntry(path, iconEntry, maxIconBytes),
                          let image = UIImage(data: data) {
                    meta.iconPNG = normalisedPNG(from: image)
                }
            }
        }

        // Some tools write a literal icon path or a manifest whose resource table
        // is unusual. Fall back to the best launcher-looking bitmap in the APK.
        if meta.iconPNG == nil, let fallback = fallbackLauncherEntry(in: path),
           let data = LCZipReadEntry(path, fallback, maxIconBytes),
           let image = UIImage(data: data) {
            meta.iconPNG = normalisedPNG(from: image)
        }

        guard meta.iconPNG != nil || meta.label != nil || meta.packageName != nil else {
            return nil
        }
        return meta
    }

    /// Draws an adaptive icon the way a launcher does: background layer (picture
    /// or colour) under the foreground, both on Android's 108-unit canvas, cut to
    /// the 72 units visible in the launcher mask. Same approach as Husk.
    private static func adaptiveIcon(apkPath: String, xmlEntry: String, resources: Data) -> UIImage? {
        guard let data = LCZipReadEntry(apkPath, xmlEntry, maxAdaptiveXMLBytes) else { return nil }
        let layers = ApkMetadata.adaptiveLayers(data)

        func picture(_ id: UInt32?) -> UIImage? {
            guard let id,
                  let path = ApkMetadata.bitmap(for: id, resources: resources),
                  !path.lowercased().hasSuffix(".xml"),
                  let bytes = LCZipReadEntry(apkPath, path, maxIconBytes) else { return nil }
            return UIImage(data: bytes)
        }

        let fore = picture(layers.foreground)
        let back = picture(layers.background)
        var color = layers.backgroundColor
        if color == nil, back == nil, let id = layers.background {
            color = ApkMetadata.color(for: id, resources: resources)
        }
        guard fore != nil || back != nil else { return nil }

        let side: CGFloat = 432
        let visible = side * 72 / 108
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = back != nil || color.map { ($0 >> 24) == 0xFF } == true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: visible, height: visible), format: format)
        return renderer.image { ctx in
            let canvas = CGRect(x: -(side - visible) / 2, y: -(side - visible) / 2, width: side, height: side)
            if let color {
                UIColor(red: CGFloat((color >> 16) & 0xFF) / 255,
                        green: CGFloat((color >> 8) & 0xFF) / 255,
                        blue: CGFloat(color & 0xFF) / 255,
                        alpha: CGFloat((color >> 24) & 0xFF) / 255).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: visible, height: visible))
            } else if back == nil {
                UIColor.white.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: visible, height: visible))
            }
            back?.draw(in: canvas)
            fore?.draw(in: canvas)
        }
    }

    private static func normalisedPNG(from image: UIImage, maxSide: CGFloat = 288) -> Data? {
        let source = image.size
        guard source.width > 0, source.height > 0 else { return nil }
        let scale = min(1, maxSide / max(source.width, source.height))
        let target = CGSize(width: max(1, (source.width * scale).rounded()),
                            height: max(1, (source.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }.pngData()
    }

    private static func fallbackLauncherEntry(in apkPath: String) -> String? {
        let entries = LCZipListEntries(apkPath) ?? []
        var best: (score: Int, name: String)?
        for item in entries {
            guard let name = item["name"] as? String else { continue }
            let lower = name.lowercased()
            guard lower.hasPrefix("res/") else { continue }
            guard lower.hasSuffix(".png") || lower.hasSuffix(".webp")
                    || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") else { continue }
            let base = (lower as NSString).lastPathComponent
            var score = 0
            if base.hasPrefix("ic_launcher") || base.contains("launcher") {
                score += 100
            } else if base.contains("app_icon") || base.contains("icon") {
                score += 60
            } else {
                continue
            }
            if lower.contains("mipmap") { score += 30 }
            if lower.contains("xxxhdpi") { score += 50 }
            else if lower.contains("xxhdpi") { score += 40 }
            else if lower.contains("xhdpi") { score += 30 }
            else if lower.contains("hdpi") { score += 20 }
            else if lower.contains("mdpi") { score += 10 }
            if base.contains("foreground") || base.contains("background") { score -= 40 }
            if base.contains("notification") || base.contains("small") { score -= 80 }
            if base.contains("round") { score -= 5 }
            if best == nil || score > best!.score { best = (score, name) }
        }
        return best?.name
    }

    // MARK: - XAPK / APKM / APKS

    private static func extractFromBundle(_ url: URL) -> AndroidAppMetadata? {
        let entries = LCZipListEntries(url.path) ?? []
        var candidates: [(name: String, size: UInt64)] = []
        for item in entries {
            guard let name = item["name"] as? String else { continue }
            guard name.lowercased().hasSuffix(".apk") else { continue }
            let size = (item["size"] as? NSNumber)?.uint64Value ?? 0
            candidates.append((name, size))
        }
        guard !candidates.isEmpty else { return nil }

        let ranked = candidates.sorted { lhs, rhs in
            let ls = bundleScore(lhs.name)
            let rs = bundleScore(rhs.name)
            if ls != rs { return ls > rs }
            return lhs.size > rhs.size
        }

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("notes-apk-icon-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)) != nil else {
            return nil
        }
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        var fallbackMeta: AndroidAppMetadata?
        for (index, candidate) in ranked.prefix(8).enumerated() {
            let tmp = tmpDir.appendingPathComponent("candidate-\(index).apk")
            if LCZipExtractEntryToFile(url.path, candidate.name, tmp.path) == 0,
               let meta = extractFromAPK(tmp) {
                if meta.iconPNG != nil { return meta }
                if fallbackMeta == nil { fallbackMeta = meta }
            }
            try? FileManager.default.removeItem(at: tmp)
        }
        return fallbackMeta
    }

    private static func bundleScore(_ name: String) -> Int {
        let lower = name.lowercased()
        var score = 0
        if lower == "base.apk" || lower.hasSuffix("/base.apk") {
            score += 1000
        } else if lower.contains("base-master") || lower.contains("base.apk") {
            score += 800
        } else if lower.contains("base") {
            score += 600
        }
        if lower.contains("config.") || lower.contains("/split_") || lower.contains("split_config") {
            score -= 500
        }
        if lower.contains("asset") { score -= 300 }
        return score
    }
}
