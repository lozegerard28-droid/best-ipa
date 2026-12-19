//
//  JITServeEntry.m
//  LiveContainerSwiftUI (StikKit)
//
//  Trampoline C pour le mécanisme customPayloadDylib de LiveProcess/main.m :
//  LiveProcess dlopen cette dylib (le framework) et dlsym ce symbole, puis
//  l'appelle avec (argc, argv, envp, apple). La requête JIT arrive dans
//  l'environnement (JIT_SERVE_REQUEST_JSON) — voir JITServeForHost.swift.
//

#import <Foundation/Foundation.h>

#if __has_include(<LiveContainerSwiftUI/LiveContainerSwiftUI-Swift.h>)
#import <LiveContainerSwiftUI/LiveContainerSwiftUI-Swift.h>
#elif __has_include("LiveContainerSwiftUI-Swift.h")
#import "LiveContainerSwiftUI-Swift.h"
#endif

__attribute__((visibility("default")))
int JITServeHostEntry(int argc, char **argv, char **envp, char **apple) {
    @autoreleasepool {
        NSLog(@"[JITServeHostEntry] démarrage du serveur JIT pour l'hôte");
        Class host = NSClassFromString(@"JITServeHost");
        if (!host) {
            NSLog(@"[JITServeHostEntry] classe JITServeHost introuvable (Swift header non lié ?)");
            return 2;
        }
        SEL sel = NSSelectorFromString(@"serveFromEnvironment");
        if (![host respondsToSelector:sel]) {
            NSLog(@"[JITServeHostEntry] sélecteur serveFromEnvironment absent");
            return 3;
        }
        void (*entry)(id, SEL) = (void (*)(id, SEL))objc_msgSend;
        entry(host, sel);
        NSLog(@"[JITServeHostEntry] serveur JIT terminé");
        return 0;
    }
}
