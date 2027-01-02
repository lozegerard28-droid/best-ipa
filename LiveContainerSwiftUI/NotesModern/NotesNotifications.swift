//
//  NotesNotifications.swift
//  Note's
//
//  Notifications de Note's : autorisation, affichage des bannières même app
//  ouverte, test, rafraîchissement en arrière-plan (au mieux selon iOS) et
//  réglage « notifications locales des apps » (correctif Fix Local
//  Notifications de LiveContainer, activé par défaut).
//

import BackgroundTasks
import Foundation
import UIKit
import UserNotifications

final class NotesNotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotesNotificationManager()

    private override init() {
        super.init()
    }

    /// Installe le délégué : les notifications s'affichent aussi quand Note's
    /// est au premier plan.
    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// Demande l'autorisation si elle n'a jamais été demandée. Ne redemande
    /// rien si l'utilisateur a déjà répondu (iOS l'interdit de toute façon).
    func requestAuthorizationIfNeeded(completion: ((Bool) -> Void)? = nil) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                    DispatchQueue.main.async { completion?(granted) }
                }
            case .authorized, .provisional, .ephemeral:
                DispatchQueue.main.async { completion?(true) }
            case .denied:
                DispatchQueue.main.async { completion?(false) }
            @unknown default:
                DispatchQueue.main.async { completion?(false) }
            }
        }
    }

    func fetchAuthorizationStatus(_ completion: @escaping (UNAuthorizationStatus) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status = settings.authorizationStatus
            DispatchQueue.main.async { completion(status) }
        }
    }

    /// Affiche une notification locale immédiate (bannière + son).
    func post(identifier: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    // MARK: UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}

/// Rafraîchissement en arrière-plan (BGAppRefreshTask + fetch). iOS décide
/// quand il réveille l'app : c'est du « au mieux », pas une garantie.
enum NotesBackgroundRefresh {
    static var taskIdentifier: String {
        (Bundle.main.bundleIdentifier ?? "com.anonymousdev-1.note-s") + ".bgrefresh"
    }

    /// À appeler au lancement (didFinishLaunching), avant la fin du lancement.
    static func register() {
        _ = BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(refreshTask)
        }
    }

    /// Demande à iOS de réveiller Note's plus tard pour vérifier le serveur
    /// parent (documents, demandes de l'enfant…).
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Identifiant absent de l'Info.plist (ancienne version), simulateur
            // ou trop de demandes : sans effet, le prochain planificateur réessaie.
        }
    }

    private static func handle(_ task: BGAppRefreshTask) {
        schedule()
        let worker = Task { @MainActor in
            await NotesParentalServerSync.shared.syncOnce()
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = {
            worker.cancel()
        }
    }
}

/// « Notifications locales des apps » : active le correctif Fix Local
/// Notifications de LiveContainer (TweakLoader/Notification.m) pour les apps
/// lancées dans Note's. Activé par défaut ; chaque app garde son propre
/// interrupteur dans ses réglages.
enum NotesGuestNotificationSettings {
    static let defaultsKey = "notes.fixGuestLocalNotifications"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
    }

    /// Applique la valeur à toutes les apps installées (liste + cachées).
    static func applyToAllApps(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: defaultsKey)
        let all = DataManager.shared.model.apps + DataManager.shared.model.hiddenApps
        for app in all where app.uiFixLocalNotification != enabled {
            app.uiFixLocalNotification = enabled
        }
    }

    /// Valeur par défaut pour une app dont le réglage n'a jamais été écrit.
    static func initialValue(for appInfo: LCAppInfo) -> Bool? {
        guard appInfo.info()["fixLocalNotification"] == nil else { return nil }
        return isEnabled
    }
}
