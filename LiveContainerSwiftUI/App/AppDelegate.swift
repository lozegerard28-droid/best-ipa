import UIKit
import SwiftUI
import Intents

@objc class AppDelegate: UIResponder, UIApplicationDelegate {
        
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? ) -> Bool {
        application.shortcutItems = nil
        UserDefaults.standard.removeObject(forKey: "LCNeedToAcquireJIT")
        // Notifications de Note's : délégué installé tout de suite (bannières
        // visibles même app ouverte) et rafraîchissement en arrière-plan.
        NotesNotificationManager.shared.install()
        NotesBackgroundRefresh.register()
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            NotesBackgroundRefresh.schedule()
        }
        #if NOTES_IOS15
        // Version iOS 15 : sans l'extension iCTRL. Ni serveur local d'automatisation
        // iCTRL (127.0.0.1 / Wi-Fi) ni moteur iCTRL ne démarrent au lancement.
        NSLog("Note's iOS 15 : iCTRL désactivé (extension absente de cette version).")
        #else
        // Serveur local iCTRL (127.0.0.1 + Wi-Fi, port par variante : 8201/8211/8221/8231) : démarre tout seul avec Note's
        // pour que /remote et les macros soient toujours joignables (y compris depuis un ordinateur du même réseau).
        // Transfert direct entre instances (3.9.4, 3.9.5) : jeton partagé (App Group) et racines de données
        // (Documents, dossier partagé, Application Support) fournis au serveur local. Autre Apple ID
        // (aucun dossier de groupe commun) : l'autre instance est approuvée une fois par l'utilisateur ici.
        AutomationServer.transferSourceProvider = {
            AutomationTransferSource(token: LCDataTransferEngine.liveTransferToken(),
                                     roots: LCDataRoot.all.map { (prefix: $0.prefix, url: $0.url) },
                                     isClientApproved: { LCLiveTransferApproval.shared.isApproved($0) },
                                     requestClientApproval: { LCLiveTransferApproval.shared.requestApproval(clientID: $0, label: $1) })
        }
        AutomationServer.shared.start()
        // Moteur iCTRL (3.4.0) : au premier lancement, Note's ouvre SideStore tout
        // seul pour installer le runner embarqué ; au retour, il monte la DDI,
        // démarre le moteur et lance l'association automatiquement.
        ICTRLAutoSetup.shared.activate()
        #endif
        // Contrôle parental et sauvegarde automatique (3.10.0) : démarrent avec Note's.
        Task { @MainActor in
            NotesParentalControlManager.shared.start()
            NotesAutoBackupManager.shared.start()
            NotesParentalServerSync.shared.start()
        }

        // Autorisation des notifications : demandée une fois, après le premier
        // affichage. Les notifications de Note's (contrôle parental, serveur,
        // iCTRL) et celles des apps lancées dans Note's passent par Note's.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            NotesNotificationManager.shared.requestAuthorizationIfNeeded { _ in
                NotesBackgroundRefresh.schedule()
            }
        }
        
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            // Fix launching app if user opens JIT waiting dialog and kills the app. Won't trigger normally.
            if DataManager.shared.model.isJITModalOpen && !UserDefaults.standard.bool(forKey: "LCKeepSelectedWhenQuit"){
                UserDefaults.standard.removeObject(forKey: "selected")
                UserDefaults.standard.removeObject(forKey: "selectedContainer")
            }
        }
        
        // allow new scene pop up as a new fullscreen window
        method_exchangeImplementations(
            class_getInstanceMethod(UIApplication.self, #selector(UIApplication.requestSceneSessionActivation(_ :userActivity:options:errorHandler:)))!,
            class_getInstanceMethod(UIApplication.self, #selector(UIApplication.hook_requestSceneSessionActivation(_:userActivity:options:errorHandler:)))!)

        // remove symbol caches if user upgraded iOS
        if let lastIOSBuildVersion = LCUtils.appGroupUserDefault.string(forKey: "LCLastIOSBuildVersion"),
           let currentVersion = UIDevice.current.buildVersion,
           lastIOSBuildVersion == currentVersion {
            
        } else {
            LCUtils.appGroupUserDefault.removeObject(forKey: "symbolOffsetCache")
            LCUtils.appGroupUserDefault.setValue(UIDevice.current.buildVersion, forKey: "LCLastIOSBuildVersion")
        }
        
        return true
    }
    
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
    
    /// Réveil « fetch » classique : vérifie le serveur parent et signale les
    /// nouvelles alertes. iOS décide de l'heure et de la fréquence.
    func application(_ application: UIApplication, performFetchWithCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        Task { @MainActor in
            let before = NotesParentalServerSync.shared.alerts.count
            await NotesParentalServerSync.shared.syncOnce()
            completionHandler(NotesParentalServerSync.shared.alerts.count > before ? .newData : .noData)
        }
    }

    func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
        switch intent {
        case is ViewAppIntent: return ViewAppIntentHandler()
        default:
            return nil
        }
    }
}

class SceneDelegate: NSObject, UIWindowSceneDelegate, ObservableObject { // Make SceneDelegate conform ObservableObject
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        self.window = (scene as? UIWindowScene)?.keyWindow
        // Cold-start "Ouvrir dans Note's" / SideStore callback: import a pairing file
        // even if SwiftUI's onOpenURL fires late. Non-pairing URLs are left alone.
        let urls = connectionOptions.urlContexts.map { $0.url }
        if !urls.isEmpty {
            DispatchQueue.main.async {
                for url in urls {
                    if PairingFileStore.handleIncomingURL(url) {
                        DataManager.shared.model.selectedTab = .tools
                    }
                }
            }
        }
    }
    
}


@objc extension UIApplication {
    
    func hook_requestSceneSessionActivation(
        _ sceneSession: UISceneSession?,
        userActivity: NSUserActivity?,
        options: UIScene.ActivationRequestOptions?,
        errorHandler: ((any Error) -> Void)? = nil
    ) {
        var newOptions = options
        if newOptions == nil {
            newOptions = UIScene.ActivationRequestOptions()
        }
        newOptions!._setRequestFullscreen(UIScreen.main.bounds == self.keyWindow!.bounds)
        self.hook_requestSceneSessionActivation(sceneSession, userActivity: userActivity, options: newOptions, errorHandler: errorHandler)
    }
    
}

public class ViewAppIntentHandler: NSObject, ViewAppIntentHandling
{
    public func provideAppOptionsCollection(for intent: ViewAppIntent, with completion: @escaping (INObjectCollection<App>?, Error?) -> Void)
    {
        completion(INObjectCollection(items:[]), nil)
    }
}
