#import <Foundation/Foundation.h>

extern int extract(NSString* fileToExtract, NSString* extractionPath, NSProgress* progress);

/// Archives the contents of each source URL into a single archive (zip) at `outputPath`,
/// writing each source's files under the matching `prefixes` entry (e.g. "Documents", "LiveContainer").
/// Returns 0 on success.
extern int LCArchiveDirectories(NSArray<NSURL*>* _Nonnull sourceURLs,
                                NSArray<NSString*>* _Nonnull prefixes,
                                NSString* _Nonnull outputPath,
                                NSProgress* _Nullable progress);

/// Same as LCArchiveDirectories, but resumable: progress (safe byte offset +
/// completed entry names) is persisted to `statePath`. If the process is killed
/// mid-run, calling again with the same outputPath/statePath continues where it
/// stopped instead of restarting. `resumed` (optional) reports whether this call
/// actually resumed previous progress. Returns 0 on success.
extern int LCArchiveDirectoriesResumable(NSArray<NSURL*>* _Nonnull sourceURLs,
                                         NSArray<NSString*>* _Nonnull prefixes,
                                         NSString* _Nonnull outputPath,
                                         NSString* _Nonnull statePath,
                                         NSProgress* _Nullable progress,
                                         BOOL* _Nullable resumed);

/// Same, but checks `checkCancelled` before each entry: when it returns YES,
/// the function saves progress and returns 2 (cancelled cleanly).
extern int LCArchiveDirectoriesResumableCancellable(NSArray<NSURL*>* _Nonnull sourceURLs,
                                                    NSArray<NSString*>* _Nonnull prefixes,
                                                    NSString* _Nonnull outputPath,
                                                    NSString* _Nonnull statePath,
                                                    NSProgress* _Nullable progress,
                                                    BOOL* _Nullable resumed,
                                                    BOOL (^_Nullable checkCancelled)(void));

/// Same as extract(), but resumable: completed entry names are persisted to
/// `statePath` and skipped on a subsequent call. Returns 0 on success.
extern int extractResumable(NSString* _Nonnull fileToExtract,
                            NSString* _Nonnull extractionPath,
                            NSProgress* _Nullable progress,
                            NSString* _Nonnull statePath,
                            BOOL* _Nullable resumed);

/// Same, but checks `checkCancelled` between entries: returns 2 (cancelled cleanly).
extern int extractResumableCancellable(NSString* _Nonnull fileToExtract,
                                       NSString* _Nonnull extractionPath,
                                       NSProgress* _Nullable progress,
                                       NSString* _Nonnull statePath,
                                       BOOL* _Nullable resumed,
                                       BOOL (^_Nullable checkCancelled)(void));

/// Reads only the archive headers and returns the total uncompressed size of
/// all entries (bytes). Returns 0 on success, non-zero if the archive cannot be read.
extern int LCArchiveUncompressedSize(NSString* _Nonnull archivePath,
                                     unsigned long long* _Nonnull totalSize);

/// Optional trace file (UTF-8 text, appended). While set, export and extraction
/// log their milestones (big entries, errors, memory footprint) so that a hard
/// crash (jetsam, segfault) leaves its last known step on disk.
extern void LCSetTraceFile(NSString* _Nullable path);

/// App memory footprint in MiB (phys_footprint); -1 when unavailable.
extern double LCProcessFootprintMB(void);

/// Reads one member of a ZIP/APK archive into memory. Returns nil if the entry is missing,
/// unreadable, or larger than maxBytes.
extern NSData* _Nullable LCZipReadEntry(NSString* _Nonnull archivePath,
                                        NSString* _Nonnull entryName,
                                        NSUInteger maxBytes);

/// Lists file members of a ZIP/APK archive: each item has "name" (NSString) and
/// "size" (NSNumber, uncompressed bytes). Directories are skipped.
extern NSArray<NSDictionary<NSString*, id>*>* _Nullable LCZipListEntries(NSString* _Nonnull archivePath);

/// Extracts one member of a ZIP/APK archive to destinationPath, replacing any existing file.
/// Returns 0 on success, non-zero otherwise.
extern int LCZipExtractEntryToFile(NSString* _Nonnull archivePath,
                                   NSString* _Nonnull entryName,
                                   NSString* _Nonnull destinationPath);
