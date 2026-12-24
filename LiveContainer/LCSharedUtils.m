#import "LCSharedUtils.h"
#import "FoundationPrivate.h"
#import "UIKitPrivate.h"
#import "utils.h"
@import MachO;
#import <CommonCrypto/CommonDigest.h>

extern NSUserDefaults *lcUserDefaults;
extern NSString *lcAppUrlScheme;
extern NSBundle *lcMainBundle;
#include <dlfcn.h>

// Process-wide flags (environment) so they stay correct whichever LiveContainerShared copy
// a nested guest's frameworks end up bound to.
static bool LCIsRunningAsNestedGuest(void) {
    return getenv("LC_NESTED_GUEST") != NULL;
}

typedef int (*LCHostLaunchNestedAppFn)(const char *, const char *, const char *, const char *);
static LCHostLaunchNestedAppFn LCFindHostNestedLauncher(void) {
    if (!getenv("LC_HOST_SUPPORTS_NESTED")) return NULL;
    // The host's image is loaded first, so RTLD_DEFAULT resolves to the host's export.
    return (LCHostLaunchNestedAppFn)dlsym(RTLD_DEFAULT, "LCHostLaunchNestedApp");
}

CFTypeRef LCHostCopySharedDefaultsValue(const char *key);

NSString* FBSOpenApplicationOptionKeyActivateAsClassic = @"__ActivateAsClassic";
NSString* FBSOpenApplicationOptionKeyPayloadURL = @"__PayloadURL";

@implementation LCSharedUtils

+ (NSString*) teamIdentifier {
    static NSString* ans = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
#if !TARGET_OS_SIMULATOR
        void* taskSelf = SecTaskCreateFromSelf(NULL);
        CFErrorRef error = NULL;
        CFTypeRef cfans = SecTaskCopyValueForEntitlement(taskSelf, CFSTR("com.apple.developer.team-identifier"), &error);
        if(cfans && CFGetTypeID(cfans) == CFStringGetTypeID()) {
            ans = (__bridge NSString*)cfans;
        }
        CFRelease(taskSelf);
#endif
        if(!ans) {
            // the above seems not to work if the device is jailbroken by Palera1n, so we use the public api one as backup
            // https://stackoverflow.com/a/11841898
            NSString *tempAccountName = @"bundleSeedID";
            NSDictionary *query = @{
                (__bridge NSString *)kSecClass : (__bridge NSString *)kSecClassGenericPassword,
                (__bridge NSString *)kSecAttrAccount : tempAccountName,
                (__bridge NSString *)kSecAttrService : @"",
                (__bridge NSString *)kSecReturnAttributes: (__bridge NSNumber *)kCFBooleanTrue,
            };
            CFDictionaryRef result = nil;
            OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, (CFTypeRef *)&result);
            if (status == errSecItemNotFound)
                status = SecItemAdd((__bridge CFDictionaryRef)query, (CFTypeRef *)&result);
            if (status == errSecSuccess) {
                status = SecItemDelete((__bridge CFDictionaryRef)query); // remove temp item
                NSDictionary *dict = (__bridge_transfer NSDictionary *)result;
                NSString *accessGroup = dict[(__bridge NSString *)kSecAttrAccessGroup];
                NSArray *components = [accessGroup componentsSeparatedByString:@"."];
                NSString *bundleSeedID = [[components objectEnumerator] nextObject];
                ans = bundleSeedID;
            }
        }
    });
    return ans;
}

+ (NSString *)appGroupID {
    static dispatch_once_t once;
    static NSString *appGroupID = @"Unknown";
    dispatch_once(&once, ^{
        NSString *teamID = [self teamIdentifier];
        NSArray* possibleAppGroups = teamID.length ? @[
            [@"group.com.SideStore.SideStore" stringByAppendingPathExtension:teamID],
            [@"group.com.rileytestut.AltStore" stringByAppendingPathExtension:teamID]
        ] : @[];
        
        // we prefer app groups with "Apps" in it, which indicate this app group is actually used by the store.
        for (NSString *group in possibleAppGroups) {
            NSURL *path = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
            if(!path) {
                continue;
            }
            NSURL *bundlePath = [path URLByAppendingPathComponent:@"Apps"];
            if ([NSFileManager.defaultManager fileExistsAtPath:bundlePath.path]) {
                // This will fail if LiveContainer is installed in both stores, but it should never be the case
                appGroupID = group;
                return;
            }
        }
        
        // if no "Apps" is found, we choose a valid group
        for (NSString *group in possibleAppGroups) {
            NSURL *path = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
            if(!path) {
                continue;
            }
            appGroupID = group;
            return;
        }
        
        // if no possibleAppGroup is found, we detect app group from entitlement file
        // Cache app group after importing cert so we don't have to analyze executable every launch
        NSString *cached = [lcUserDefaults objectForKey:@"LCAppGroupID"];
        if (cached && [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:cached]) {
            appGroupID = cached;
            return;
        }
        CFErrorRef error = NULL;
        void* taskSelf = SecTaskCreateFromSelf(NULL);
        if(!taskSelf) {
            return;
        }
        CFTypeRef value = SecTaskCopyValueForEntitlement(taskSelf, CFSTR("com.apple.security.application-groups"), &error);
        CFRelease(taskSelf);
        
        if(!value) {
            return;
        }
        NSArray* appGroups = (__bridge NSArray *)value;
        if([appGroups isKindOfClass:NSArray.class] && appGroups.count > 0 && [appGroups.firstObject isKindOfClass:NSString.class]) {
            appGroupID = [appGroups firstObject];
        }
    });
    return appGroupID;
}

+ (NSURL*) appGroupPath {
    static NSURL *appGroupPath = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        appGroupPath = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:[LCSharedUtils appGroupID]];
    });
    return appGroupPath;
}

// MARK: Certificate store (v2.2 / 1.2): one consistent resolution for data + password.
// Order: host LiveContainer (when nested) -> shared app-group defaults -> app-group suite -> standard.
// Data and password are always taken from the SAME store so ZSign never gets a mismatched pair.
+ (NSArray<NSUserDefaults *> *)cv_certificateStores {
    NSMutableArray<NSUserDefaults *> *stores = [NSMutableArray new];
    @try {
        NSUserDefaults *shared = NSUserDefaults.lcSharedDefaults;
        if (shared) [stores addObject:shared];
        NSString *groupID = [self appGroupID];
        if (groupID.length && ![groupID isEqualToString:@"Unknown"]) {
            NSUserDefaults *suite = [[NSUserDefaults alloc] initWithSuiteName:groupID];
            if (suite) [stores addObject:suite];
        }
    } @catch (NSException *e) {}
    [stores addObject:NSUserDefaults.standardUserDefaults];
    return stores;
}

+ (NSDictionary *)cv_hostCertificatePair {
    if (!LCIsRunningAsNestedGuest()) return nil;
    CFTypeRef (*hostCopy)(const char *) = (CFTypeRef (*)(const char *))dlsym(RTLD_DEFAULT, "LCHostCopySharedDefaultsValue");
    if (!hostCopy || hostCopy == LCHostCopySharedDefaultsValue) return nil;
    CFTypeRef d = hostCopy("LCCertificateData");
    CFTypeRef p = hostCopy("LCCertificatePassword");
    id data = d ? CFBridgingRelease(d) : nil;
    id pass = p ? CFBridgingRelease(p) : nil;
    if ([data isKindOfClass:NSData.class] && [(NSData *)data length] > 0 && [pass isKindOfClass:NSString.class]) {
        return @{@"data": data, @"password": pass};
    }
    return nil;
}

+ (NSDictionary *)certificatePair {
    NSDictionary *host = [self cv_hostCertificatePair];
    if (host) return host;
    for (NSUserDefaults *nud in [self cv_certificateStores]) {
        id data = [nud objectForKey:@"LCCertificateData"];
        id pass = [nud objectForKey:@"LCCertificatePassword"];
        if ([data isKindOfClass:NSData.class] && [(NSData *)data length] > 0 && [pass isKindOfClass:NSString.class]) {
            return @{@"data": data, @"password": pass};
        }
    }
    return nil;
}

+ (NSData *)certificateDataResolved {
    NSDictionary *pair = [self certificatePair];
    if (pair) return pair[@"data"];
    for (NSUserDefaults *nud in [self cv_certificateStores]) {
        id data = [nud objectForKey:@"LCCertificateData"];
        if ([data isKindOfClass:NSData.class] && [(NSData *)data length] > 0) return data;
    }
    return nil;
}

+ (NSString *)certificatePassword {
    NSDictionary *pair = [self certificatePair];
    if (pair) return pair[@"password"];
    for (NSUserDefaults *nud in [self cv_certificateStores]) {
        id pass = [nud objectForKey:@"LCCertificatePassword"];
        if ([pass isKindOfClass:NSString.class]) return pass;
    }
    return nil;
}

+ (void)storeCertificateData:(NSData *)data password:(NSString *)password {
    if (!data.length) return;
    NSString *pwd = password ?: @"";
    NSDate *now = [NSDate date];
    for (NSUserDefaults *nud in [self cv_certificateStores]) {
        [nud setObject:data forKey:@"LCCertificateData"];
        [nud setObject:pwd forKey:@"LCCertificatePassword"];
        [nud setObject:now forKey:@"LCCertificateUpdateDate"];
    }
    NSString *groupID = [self appGroupID];
    if (groupID.length && ![groupID isEqualToString:@"Unknown"]) {
        [NSUserDefaults.standardUserDefaults setObject:groupID forKey:@"LCAppGroupID"];
    }
}

+ (void)removeStoredCertificate {
    for (NSUserDefaults *nud in [self cv_certificateStores]) {
        [nud removeObjectForKey:@"LCCertificateData"];
        [nud removeObjectForKey:@"LCCertificatePassword"];
        [nud removeObjectForKey:@"LCCertificateUpdateDate"];
    }
}

+ (BOOL)isCertificateFromHost {
    return [self cv_hostCertificatePair] != nil;
}

+ (BOOL)isNestedGuest {
    return LCIsRunningAsNestedGuest();
}

+ (BOOL)nestedHostCanLaunchApps {
    return LCIsRunningAsNestedGuest() && LCFindHostNestedLauncher() != NULL;
}

+ (NSString *)lcDocumentsPath {
    const char *home = LCIsRunningAsNestedGuest() ? getenv("HOME") : getenv("LC_HOME_PATH");
    if (!home) home = getenv("HOME");
    return [NSString stringWithFormat:@"%s/Documents", home ? home : ""];
}

+ (BOOL)launchToGuestAppWithClassicMode:(NSUInteger)classicMode {
    if (LCIsRunningAsNestedGuest()) {
        // Never relaunch ourselves in a loop when nested: hand the app over to the host.
        // The guest UI stores its launch request in the (hooked) standard user defaults.
        NSUserDefaults *guestDefaults = NSUserDefaults.standardUserDefaults;
        NSString *selected = [guestDefaults stringForKey:@"selected"];
        if (selected.length) {
            NSString *container = [guestDefaults stringForKey:@"selectedContainer"];
            NSString *launchURL = [guestDefaults stringForKey:@"launchAppUrlScheme"];
            [guestDefaults removeObjectForKey:@"selected"];
            [guestDefaults removeObjectForKey:@"selectedContainer"];
            [guestDefaults removeObjectForKey:@"launchAppUrlScheme"];
            LCHostLaunchNestedAppFn hostLaunch = LCFindHostNestedLauncher();
            if (!hostLaunch) {
                NSLog(@"[LC] nested launch unavailable: host LiveContainer is too old");
                return NO;
            }
            NSString *doc = [self lcDocumentsPath];
            return hostLaunch(selected.UTF8String, container.UTF8String, doc.UTF8String, launchURL.UTF8String) != 0;
        }
    }
    return [self relaunchToGuestAppWithClassicMode:classicMode];
}

+ (BOOL)relaunchToGuestAppWithClassicMode:(NSUInteger)classicMode {
    void (^completionHandler)(BOOL) = ^(BOOL success) {
        // syscall(SYS_ptrace, PT_DENY_ATTACH, 0, 0, 0);
        __asm__ __volatile__ (
                              "mov x0, #31\n"
                              "mov x16, #26\n"
                              "svc #0x80"
                              );
        raise(SIGKILL);
    };
    
    if (!self.certificatePassword) {
        NSString *urlScheme = nil;
        NSString *tsPath = [NSString stringWithFormat:@"%@/../_TrollStore", NSBundle.mainBundle.bundlePath];
        if (!access(tsPath.UTF8String, F_OK)) {
            urlScheme = @"apple-magnifier://enable-jit?bundle-id=%@";
        }
        
        if(urlScheme) {
            NSURL *launchURL = [NSURL URLWithString:[NSString stringWithFormat:urlScheme, NSBundle.mainBundle.bundleIdentifier]];
            UIApplication *application = [NSClassFromString(@"UIApplication") sharedApplication];
            [application openURL:launchURL options:@{} completionHandler:completionHandler];
            return YES;
        }
    }

    int tries = 2;
    _LSOpenConfiguration *configuration = [[PrivClass(_LSOpenConfiguration) alloc] init];
    if(classicMode) {
        NSMutableDictionary* dict = [NSMutableDictionary new];
        dict[FBSOpenApplicationOptionKeyActivateAsClassic] = @(classicMode);
        configuration.frontBoardOptions = dict;
    }
    LSApplicationWorkspace* workspace = [PrivClass(LSApplicationWorkspace) defaultWorkspace];
    
    for (int i = 0; i < tries; i++) {
        [workspace openApplicationWithBundleIdentifier:NSUserDefaults.lcMainBundle.bundleIdentifier
                                         configuration:configuration
                                     completionHandler:^(BOOL success, NSError* error) {
            completionHandler(success);
        }];
    }
    return YES;
}

+ (BOOL)launchToGuestAppWithURL:(NSURL *)url {
    NSURLComponents* components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if(![components.host isEqualToString:@"livecontainer-launch"]) return NO;

    NSString* launchBundleId = nil;
    NSString* openUrl = nil;
    NSString* containerFolderName = nil;
    for (NSURLQueryItem* queryItem in components.queryItems) {
        if ([queryItem.name isEqualToString:@"bundle-name"]) {
            launchBundleId = queryItem.value;
        } else if ([queryItem.name isEqualToString:@"open-url"]){
            NSData *decodedData = [[NSData alloc] initWithBase64EncodedString:queryItem.value options:0];
            openUrl = [[NSString alloc] initWithData:decodedData encoding:NSUTF8StringEncoding];
        } else if ([queryItem.name isEqualToString:@"container-folder-name"]) {
            containerFolderName = queryItem.value;
        }
    }
    if(launchBundleId) {
        if (openUrl) {
            [lcUserDefaults setObject:openUrl forKey:@"launchAppUrlScheme"];
        }
        
        // Attempt to restart LiveContainer with the selected guest app
        [lcUserDefaults setObject:launchBundleId forKey:@"selected"];
        [lcUserDefaults setObject:containerFolderName forKey:@"selectedContainer"];
        bool isSharedApp = false;
        NSBundle *appBundle = [self findBundleWithBundleId:launchBundleId isSharedAppOut:&isSharedApp];
        NSDictionary *appInfo = [NSDictionary dictionaryWithContentsOfFile:
            [appBundle.bundlePath stringByAppendingPathComponent:@"LCAppInfo.plist"]];
        NSUInteger classicMode = [appInfo[@"classicMode"] boolValue]
            ? [appInfo[@"LCClassicModeCache"][@"defaultClassicMode"] unsignedIntegerValue]
            : 0;
        return [self launchToGuestAppWithClassicMode:classicMode];
    }
    
    return NO;
}

+ (void)setWebPageUrlForNextLaunch:(NSString*) urlString {
    [lcUserDefaults setObject:urlString forKey:@"webPageToOpen"];
}

+ (NSURL*)containerLockPath {
    static dispatch_once_t once;
    static NSURL *infoPath;
    
    dispatch_once(&once, ^{
        infoPath = [[LCSharedUtils appGroupPath] URLByAppendingPathComponent:@"LiveContainer/containerLock.plist"];
    });
    return infoPath;
}

+ (BOOL)isLCSchemeInUse:(NSString*)lc {
    NSURL* infoPath = [self containerLockPath];
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithContentsOfFile:infoPath.path];
    if (!info) {
        return NO;
    }
    
    NSNumber* num57 = info[lc];
    if(![num57 isKindOfClass:NSNumber.class]) {
        return NO;
    }
    
    uint64_t val57 = [num57 longLongValue];
    audit_token_t token;
    token.val[5] = val57 >> 32;
    token.val[7] = val57 & 0xffffffff;
    
    errno = 0;
    csops_audittoken(token.val[5], 0, NULL, 0, &token);
    return errno != ESRCH;
}

+ (NSString*)getContainerUsingLCSchemeWithFolderName:(NSString*)folderName {
    NSURL* infoPath = [self containerLockPath];
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithContentsOfFile:infoPath.path];
    if (!info) {
        return nil;
    }
    
    NSDictionary* appUsageInfo = info[folderName];
    if (!appUsageInfo) {
        return nil;
    }
    uint64_t val57 = [appUsageInfo[@"auditToken57"] longLongValue];
    audit_token_t token;
    token.val[5] = val57 >> 32;
    token.val[7] = val57 & 0xffffffff;
    
    errno = 0;
    csops_audittoken(token.val[5], 0, NULL, 0, &token);
    return errno==ESRCH ? nil : appUsageInfo[@"runningLC"];
}

// lc can be something like livecontainer or livecontainer2.liveprocess, such that one LC can jump to another LC hosting the multitask app when user presses run while it's running
+ (void)setContainerUsingByLC:(NSString*)lc folderName:(NSString*)folderName auditToken:(uint64_t)val57 {
    NSURL* infoPath = [self containerLockPath];
    
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithContentsOfFile:infoPath.path];
    if (!info) {
        info = [NSMutableDictionary new];
    }
    
    if(val57 == 0) {
        audit_token_t token;
        mach_msg_type_number_t size = TASK_AUDIT_TOKEN_COUNT;
        
        kern_return_t kr = task_info(mach_task_self(), TASK_AUDIT_TOKEN, (task_info_t)&token, &size);
        if (kr != KERN_SUCCESS) {
            NSLog(@"Error getting task audit_token");
        }
        val57 = token.val[7] | ((uint64_t)token.val[5] << 32);
    }
    info[folderName] = @{
        @"runningLC": lc,
        @"auditToken57": @(val57)
    };
    
    info[lc] = @(val57);

    [info writeBinToFile:infoPath.path atomically:YES];
}

// move app data to private folder to prevent 0xdead10cc https://forums.developer.apple.com/forums/thread/126438
// This method is here for backward compatability, 0xdead10cc is already resolved.
+ (void)moveSharedAppFolderBack {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *libraryPathUrl = [fm URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask]
        .lastObject;
    NSURL *docPathUrl = [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask]
        .lastObject;
    NSURL *appGroupFolder = [[LCSharedUtils appGroupPath] URLByAppendingPathComponent:@"LiveContainer"];
    
    NSError *error;
    NSString *sharedAppDataFolderPath = [libraryPathUrl.path stringByAppendingPathComponent:@"SharedDocuments"];
    if(![fm fileExistsAtPath:sharedAppDataFolderPath]){
        return;
    }
    // move all apps in shared folder back
    NSArray<NSString *> * sharedDataFoldersToMove = [fm contentsOfDirectoryAtPath:sharedAppDataFolderPath error:&error];
    
    // something went wrong with app group
    if(!appGroupFolder && sharedDataFoldersToMove.count > 0) {
        [lcUserDefaults setObject:@"LiveContainer was unable to move the data of shared app back because LiveContainer cannot access app group. Please check JITLess diagnose page in LiveContainer settings for more information." forKey:@"error"];
        return;
    }
    
    for(int i = 0; i < [sharedDataFoldersToMove count]; ++i) {
        NSString* destPath = [appGroupFolder.path stringByAppendingPathComponent:[NSString stringWithFormat:@"Data/Application/%@", sharedDataFoldersToMove[i]]];
        if([fm fileExistsAtPath:destPath]) {
            [fm
             moveItemAtPath:[sharedAppDataFolderPath stringByAppendingPathComponent:sharedDataFoldersToMove[i]]
             toPath:[docPathUrl.path stringByAppendingPathComponent:[NSString stringWithFormat:@"FOLDER_EXISTS_AT_APP_GROUP_%@", sharedDataFoldersToMove[i]]]
             error:&error
            ];
            
        } else {
            [fm
             moveItemAtPath:[sharedAppDataFolderPath stringByAppendingPathComponent:sharedDataFoldersToMove[i]]
             toPath:destPath
             error:&error
            ];
        }
    }
    
}

+ (NSBundle*)findBundleWithBundleId:(NSString*)bundleId isSharedAppOut:(bool*)isSharedAppOut {
    NSString *docPath = [self lcDocumentsPath];
    
    NSURL *appGroupFolder = nil;
    
    NSString *bundlePath = [NSString stringWithFormat:@"%@/Applications/%@", docPath, bundleId];
    NSBundle *appBundle;
    if([NSFileManager.defaultManager fileExistsAtPath:bundlePath]) {
        appBundle = [[NSBundle alloc] initWithPath:bundlePath];
    }

    // not found locally, let's look for the app in shared folder
    if (!appBundle) {
        appGroupFolder = [[LCSharedUtils appGroupPath] URLByAppendingPathComponent:@"LiveContainer"];
        
        bundlePath = [NSString stringWithFormat:@"%@/Applications/%@", appGroupFolder.path, bundleId];
        if([NSFileManager.defaultManager fileExistsAtPath:bundlePath]) {
            appBundle = [[NSBundle alloc] initWithPath:bundlePath];
        }
        if(appBundle) {
            *isSharedAppOut = true;
        }
    } else {
        *isSharedAppOut = false;
    }
    return appBundle;
}

// This method is here for backward compatability, preferences is direcrly saved to app's preference folder.
+ (void)dumpPreferenceToPath:(NSString*)plistLocationTo dataUUID:(NSString*)dataUUID {
    NSFileManager* fm = [[NSFileManager alloc] init];
    NSError* error1;
    
    NSDictionary* preferences = [lcUserDefaults objectForKey:dataUUID];
    if(!preferences) {
        return;
    }
    
    [fm createDirectoryAtPath:plistLocationTo withIntermediateDirectories:YES attributes:@{} error:&error1];
    for(NSString* identifier in preferences) {
        NSDictionary* preference = preferences[identifier];
        NSString *itemPath = [plistLocationTo stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.plist", identifier]];
        if([preference count] == 0) {
            // Attempt to delete the file
            [fm removeItemAtPath:itemPath error:&error1];
            continue;
        }
        [preference writeToFile:itemPath atomically:YES];
    }
    [lcUserDefaults removeObjectForKey:dataUUID];
}

+ (NSString*)findDefaultContainerWithBundleId:(NSString*)bundleId {
    // find app's default container
    NSURL* appGroupFolder = [[LCSharedUtils appGroupPath] URLByAppendingPathComponent:@"LiveContainer"];
    
    NSString* bundleInfoPath = [NSString stringWithFormat:@"%@/Applications/%@/LCAppInfo.plist", appGroupFolder.path, bundleId];
    NSDictionary* infoDict = [NSDictionary dictionaryWithContentsOfFile:bundleInfoPath];
    return infoDict[@"LCDataUUID"];
}

+ (NSArray<NSString*>*)lcUnorderedUrlSchemes {
    // Note's: the real trio of schemes registered by the installed copies.
    // (upstream livecontainer2/3 don't exist in Note's builds; notes2/notes3 do)
    NSArray<NSString *> *defaultSchemes = @[@"livecontainer", @"notes2", @"notes3"];
    return defaultSchemes;
}

+ (NSArray<NSString*>*)lcUrlSchemes {
    NSArray<NSString *> *defaultSchemes = [self lcUnorderedUrlSchemes];
    NSSet<NSString *> *allowedSchemes = [NSSet setWithArray:defaultSchemes];
    NSMutableArray<NSString *> *result = [NSMutableArray array];

    id savedValue = [NSUserDefaults.lcSharedDefaults objectForKey:@"LCMultiLaunchPriority"];
    if([savedValue isKindOfClass:NSArray.class]) {
        for(id value in (NSArray *)savedValue) {
            if(![value isKindOfClass:NSString.class]) {
                continue;
            }

            NSString *scheme = [(NSString *)value lowercaseString];
            if(![allowedSchemes containsObject:scheme] || [result containsObject:scheme]) {
                continue;
            }

            [result addObject:scheme];
        }
    }

    for(NSString *scheme in defaultSchemes) {
        if(![result containsObject:scheme]) {
            [result addObject:scheme];
        }
    }

    return result;
}
@end

// MARK: - Sidequest LQHM-X « leurre QHM » (hôte + invité dans le même processus)

// Documents de l'hôte Note's : LC_HOME_PATH (bac à sable de l'app) est posé par LCBootstrap
// avant de basculer HOME vers le conteneur de l'invité.
static NSString *LCLqhmHostDocumentsPath(void) {
    const char *home = getenv("LC_HOME_PATH");
    if (!home || !home[0]) home = getenv("HOME");
    if (!home || !home[0]) return nil;
    return [NSString stringWithFormat:@"%s/Documents", home];
}

// Appelée par l'invité LQHM (le leurre, lancé par Note's dans le même processus) quand un code
// est validé (Entrée) dans sa barre de recherche. Le code est comparé au code secret défini
// dans Note's (miroir du coffre écrit par NotesSecurityManager dans Documents/.lqhm_code) :
//  - code correct -> écrit le drapeau Documents/.lqhm_unlocked (Note's se rouvrira
//    déverrouillée) puis relance Note's (fr.lequartheuremaths.app) ; retourne 1 ;
//  - code incorrect -> retourne 0 (on reste dans QHM) ;
//  - aucun code configuré dans Note's -> le leurre s'ouvre sans code (retourne 1).
__attribute__((visibility("default"))) __attribute__((used))
int LCLqhmSoumettreCode(const char *codeUTF8) {
    @try {
        if (!codeUTF8) return 0;
        NSString *code = [[NSString stringWithUTF8String:codeUTF8] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (code.length == 0) return 0;
        NSString *documents = LCLqhmHostDocumentsPath();
        if (!documents) return 0;
        NSString *verifierPath = [documents stringByAppendingPathComponent:@".lqhm_code"];
        NSDictionary *verifier = [NSDictionary dictionaryWithContentsOfFile:verifierPath];
        NSString *salt = [verifier[@"salt"] isKindOfClass:NSString.class] ? verifier[@"salt"] : nil;
        NSString *hash = [verifier[@"hash"] isKindOfClass:NSString.class] ? verifier[@"hash"] : nil;
        NSNumber *length = [verifier[@"length"] isKindOfClass:NSNumber.class] ? verifier[@"length"] : nil;
        if (salt.length > 0 && hash.length > 0) {
            if (length && (NSInteger)code.length != length.integerValue) return 0;
            NSString *payload = [NSString stringWithFormat:@"%@::%@::notes_v1", salt, code];
            NSData *data = [payload dataUsingEncoding:NSUTF8StringEncoding];
            unsigned char digest[CC_SHA256_DIGEST_LENGTH];
            CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
            NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
            for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
            if (![hex isEqualToString:hash]) return 0;
        }
        NSString *flagPath = [documents stringByAppendingPathComponent:@".lqhm_unlocked"];
        NSDictionary *flag = @{@"unlocked": @YES, @"date": [NSDate date]};
        [flag writeToFile:flagPath atomically:YES];
        NSLog(@"LQHM : code du leurre accepté, retour à Note's");
    } @catch (NSException *e) { return 0; }
    void (^completionHandler)(BOOL) = ^(BOOL success) {
        __asm__ __volatile__ (
                              "mov x0, #31\n"
                              "mov x16, #26\n"
                              "svc #0x80\n"
                              );
        raise(SIGKILL);
    };
    _LSOpenConfiguration *configuration = [[PrivClass(_LSOpenConfiguration) alloc] init];
    LSApplicationWorkspace *workspace = [PrivClass(LSApplicationWorkspace) defaultWorkspace];
    for (int i = 0; i < 2; i++) {
        [workspace openApplicationWithBundleIdentifier:@"fr.lequartheuremaths.app"
                                         configuration:configuration
                                     completionHandler:^(BOOL success, NSError *error) {
            completionHandler(success);
        }];
    }
    return 1;
}
