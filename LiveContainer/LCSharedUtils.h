@import Foundation;

@interface LCSharedUtils : NSObject
+ (NSString*) teamIdentifier;
+ (NSString *)appGroupID;
+ (NSURL*) appGroupPath;
+ (NSString *)certificatePassword;
/// Certificate data matching `certificatePassword` (host certificate first when nested).
+ (NSData *)certificateDataResolved;
/// @{"data": NSData, "password": NSString} or nil.
+ (NSDictionary *)certificatePair;
/// Saves the certificate into every store used by the signer (shared, app group suite, standard).
+ (void)storeCertificateData:(NSData *)data password:(NSString *)password NS_SWIFT_NAME(storeCertificate(data:password:));
+ (void)removeStoredCertificate;
/// YES when signing uses the certificate provided by the host LiveContainer (nested mode).
+ (BOOL)isCertificateFromHost;
+ (BOOL)launchToGuestAppWithClassicMode:(NSUInteger)classicMode;
/// Relaunches this LiveContainer process into the guest stored in "selected" (no nested routing).
+ (BOOL)relaunchToGuestAppWithClassicMode:(NSUInteger)classicMode;
+ (BOOL)launchToGuestAppWithURL:(NSURL *)url;
+ (void)setWebPageUrlForNextLaunch:(NSString*)urlString;
+ (BOOL)isLCSchemeInUse:(NSString*)lc;
+ (NSString*)getContainerUsingLCSchemeWithFolderName:(NSString*)folderName;
+ (void)setContainerUsingByLC:(NSString*)lc folderName:(NSString*)folderName auditToken:(uint64_t)val57;
+ (void)moveSharedAppFolderBack;
+ (NSBundle*)findBundleWithBundleId:(NSString*)bundleId isSharedAppOut:(bool*)isSharedAppOut;
+ (void)dumpPreferenceToPath:(NSString*)plistLocationTo dataUUID:(NSString*)dataUUID;
+ (NSString*)findDefaultContainerWithBundleId:(NSString*)bundleId;
+ (NSArray<NSString*>*)lcUnorderedUrlSchemes;
+ (NSArray<NSString*>*)lcUrlSchemes;
/// YES when this LiveContainer runs as a guest inside another LiveContainer (e.g. Calculatrice inside Note's).
+ (BOOL)isNestedGuest;
/// YES when the host LiveContainer can launch our apps directly (Note's 2.1+).
+ (BOOL)nestedHostCanLaunchApps;
/// Documents folder of this LiveContainer (guest container when nested).
+ (NSString *)lcDocumentsPath;
@end
