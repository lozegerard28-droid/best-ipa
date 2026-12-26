#import "unarchive.h"

#include <unistd.h>
#include <string.h>
#include <errno.h>
#include <fcntl.h>
#include "archive.h"
#include "archive_entry.h"
#include <stdarg.h>
#import <mach/mach.h>
#import <mach/mach_init.h>
#import <mach/task_info.h>

// ---------------------------------------------------------------------------
// Diagnostic trace (optional): written to Sauvegardes/journal.txt so that a hard
// crash (jetsam, segfault) leaves its last milestone on disk (phase, big entry,
// memory footprint). Does nothing until LCSetTraceFile() is called.
// ---------------------------------------------------------------------------

static NSString *gLCTracePath = nil;

void LCSetTraceFile(NSString *path) {
    @autoreleasepool {
        gLCTracePath = [path copy];
    }
}

double LCProcessFootprintMB(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS) {
        return (double)info.phys_footprint / (1024.0 * 1024.0);
    }
    return -1.0;
}

static NSString *lc_short(NSString *s) {
    if (s.length <= 180) return s ?: @"";
    return [[s substringToIndex:180] stringByAppendingString:@"..."];
}

static void lc_trace_append(NSString *line) {
    if (gLCTracePath.length == 0 || line.length == 0) return;
    int fd = open(gLCTracePath.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd < 0) return;
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    const char *bytes = (const char *)data.bytes;
    size_t remaining = data.length;
    while (remaining > 0) {
        ssize_t n = write(fd, bytes, remaining);
        if (n < 0) {
            if (errno == EINTR) continue;
            break;
        }
        bytes += n;
        remaining -= (size_t)n;
    }
    close(fd);
}

static void lc_trace(NSString *fmt, ...) {
    if (gLCTracePath.length == 0) return;
    @autoreleasepool {
        va_list args;
        va_start(args, fmt);
        NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
        va_end(args);
        NSString *line = [NSString stringWithFormat:@"%.3f [%.0f Mo] %@\n",
                          [NSDate date].timeIntervalSince1970, LCProcessFootprintMB(), msg];
        lc_trace_append(line);
    }
}

// ---------------------------------------------------------------------------
// Relative path / exclusions shared by export and import.
// ---------------------------------------------------------------------------

/// Relative path of `filePath` under `srcPath`. NSDirectoryEnumerator may
/// return URLs with the symlink resolved ("/private/var/mobile/…") while the
/// source URL still reads "/var/mobile/…". Subtracting srcPath.length from
/// such a path shifted the text and produced "Documents/ocuments/…" entries,
/// so the private data was archived under the wrong prefix and a restored
/// backup landed in Documents/ocuments/… instead of Documents.
static NSString *LCRelativeToSource(NSString *filePath, NSString *srcPath) {
    if (filePath.length == 0 || srcPath.length == 0) return @"";
    NSMutableArray<NSString *> *bases = [NSMutableArray arrayWithObject:srcPath];
    NSString *standardized = [srcPath stringByStandardizingPath];
    if (standardized.length && ![bases containsObject:standardized]) [bases addObject:standardized];
    NSString *resolved = [srcPath stringByResolvingSymlinksInPath];
    if (resolved.length && ![bases containsObject:resolved]) [bases addObject:resolved];
    for (int pass = 0; pass < 2; pass++) {
        NSString *candidate = (pass == 0) ? filePath : [filePath stringByResolvingSymlinksInPath];
        for (NSString *rawBase in bases) {
            NSString *base = [rawBase hasSuffix:@"/"] ? [rawBase substringToIndex:rawBase.length - 1] : rawBase;
            if (base.length == 0) continue;
            if ([candidate isEqualToString:base]) return @"";
            if (candidate.length > base.length + 1 && [candidate hasPrefix:base]
                && [candidate characterAtIndex:base.length] == '/') {
                return [candidate substringFromIndex:base.length + 1];
            }
        }
    }
    return @"";
}

/// Same exclusions as the app: caches/temp junk anywhere, and the backup
/// folder / trash at the top level of a root (no backup of a backup).
static BOOL LCIsExcludedRelativePath(NSString *rel) {
    NSArray<NSString *> *components = [rel pathComponents];
    NSString *first = components.firstObject;
    if ([first isEqualToString:@"Sauvegardes"] || [first isEqualToString:@".Trash"]) return YES;
    for (NSString *component in components) {
        if ([component isEqualToString:@"Caches"]
            || [component isEqualToString:@"tmp"]
            || [component isEqualToString:@".DS_Store"]) {
            return YES;
        }
    }
    return NO;
}

/// Archives built by 3.9.3 and earlier (on devices where /var is reported as
/// /private/var) stored the private Documents tree under
/// "Documents/ocuments/…". Rewrite that legacy prefix while extracting so an
/// existing backup can be imported again without exporting it anew.
static NSString *LCNormalizeExtractName(NSString *name) {
    static NSArray<NSString *> *mangled = nil;
    static NSArray<NSString *> *fixed = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        mangled = @[@"Documents/ocuments/", @"Group/Documents/ocuments/"];
        fixed = @[@"Documents/", @"Group/Documents/"];
    });
    for (NSUInteger i = 0; i < mangled.count; i++) {
        if ([name hasPrefix:mangled[i]]) {
            return [fixed[i] stringByAppendingString:[name substringFromIndex:mangled[i].length]];
        }
    }
    if ([name isEqualToString:@"Documents/ocuments"]) return @"Documents";
    if ([name isEqualToString:@"Group/Documents/ocuments"]) return @"Group/Documents";
    return name;
}

/// Entries that are never restored: the backup folder and the trash at the
/// top level of a root (an old archive can carry a multi-GB nested backup there).
static BOOL LCIsSkippedImportName(NSString *name) {
    NSArray<NSString *> *prefixes = @[@"Documents/", @"Group/Documents/", @"AppSupport/"];
    for (NSString *prefix in prefixes) {
        if (![name hasPrefix:prefix]) continue;
        NSString *rest = [name substringFromIndex:prefix.length];
        if ([rest isEqualToString:@"Sauvegardes"] || [rest hasPrefix:@"Sauvegardes/"]) return YES;
        if ([rest isEqualToString:@".Trash"] || [rest hasPrefix:@".Trash/"]) return YES;
    }
    return NO;
}

static int
copy_data(struct archive *ar, struct archive *aw, NSProgress *progress)
{
  int r;
  const void *buff;
  size_t size;
  la_int64_t offset;

  for (;;) {
    r = archive_read_data_block(ar, &buff, &size, &offset);
    if (r == ARCHIVE_EOF)
      return (ARCHIVE_OK);
    if (r < ARCHIVE_OK)
      return (r);
    r = archive_write_data_block(aw, buff, size, offset);
    if (r < ARCHIVE_OK) {
      fprintf(stderr, "%s\n", archive_error_string(aw));
      return (r);
    }
    // Drain Foundation's temporaries on every block: this loop runs inside a
    // long GCD block with no enclosing autorelease pool, so without this the
    // memory would grow with the archive size.
    @autoreleasepool {
      progress.completedUnitCount += (long long)size;
    }
  }
}

int extract(NSString* fileToExtract, NSString* extractionPath, NSProgress* progress)
{
    struct archive *a;
    struct archive *ext;
    struct archive_entry *entry;
    int flags;
    int r;

    /* Select which attributes we want to restore. */
    flags = ARCHIVE_EXTRACT_TIME;
    flags |= ARCHIVE_EXTRACT_PERM;
    flags |= ARCHIVE_EXTRACT_ACL;
    flags |= ARCHIVE_EXTRACT_FFLAGS;

    // Calculate decompressed size
    a = archive_read_new();
    archive_read_support_format_all(a);
    archive_read_support_filter_all(a);
    if ((r = archive_read_open_filename(a, fileToExtract.fileSystemRepresentation, 10240))) {
        archive_read_free(a);
        return 1;
    }
    while ((r = archive_read_next_header(a, &entry)) != ARCHIVE_EOF) {
        if (r < ARCHIVE_OK)
            fprintf(stderr, "%s\n", archive_error_string(a));
        if (r < ARCHIVE_WARN) {
            archive_read_close(a);
            archive_read_free(a);
            return 1;
        }
        progress.totalUnitCount += archive_entry_size(entry);
    }
    archive_read_close(a);
    archive_read_free(a);

    // Re-open the archive and extract
    a = archive_read_new();
    archive_read_support_format_all(a);
    archive_read_support_filter_all(a);
    if ((r = archive_read_open_filename(a, fileToExtract.fileSystemRepresentation, 10240))) {
        archive_read_free(a);
        return 1;
    }
    ext = archive_write_disk_new();
    archive_write_disk_set_options(ext, flags);
    archive_write_disk_set_standard_lookup(ext);

    while ((r = archive_read_next_header(a, &entry)) != ARCHIVE_EOF) {
        if (r == ARCHIVE_EOF)
            break;
        if (r < ARCHIVE_OK)
            fprintf(stderr, "%s\n", archive_error_string(a));
        if (r < ARCHIVE_WARN)
            break;
        
        NSString* currentFile = [NSString stringWithUTF8String:archive_entry_pathname(entry)];
        NSString* fullOutputPath = [extractionPath stringByAppendingPathComponent:currentFile];
        //printf("extracting %@ to %@\n", currentFile, fullOutputPath);
        archive_entry_set_pathname(entry, fullOutputPath.fileSystemRepresentation);
        
        r = archive_write_header(ext, entry);
        if (r < ARCHIVE_OK)
            fprintf(stderr, "%s\n", archive_error_string(ext));
        else if (archive_entry_size(entry) > 0) {
            r = copy_data(a, ext, progress);
            if (r < ARCHIVE_OK)
                fprintf(stderr, "%s\n", archive_error_string(ext));
            if (r < ARCHIVE_WARN)
                break;
        }
        r = archive_write_finish_entry(ext);
        if (r < ARCHIVE_OK)
            fprintf(stderr, "%s\n", archive_error_string(ext));
        if (r < ARCHIVE_WARN)
            break;
    }
    archive_read_close(a);
    archive_read_free(a);
    archive_write_close(ext);
    archive_write_free(ext);
    
    return 0;
}

int LCArchiveDirectories(NSArray<NSURL*>* sourceURLs,
                         NSArray<NSString*>* prefixes,
                         NSString* outputPath,
                         NSProgress* progress) {
    if (sourceURLs.count == 0) return 1;

    struct archive *a = archive_write_new();
    archive_write_set_format_zip(a);
    // Sandboxes are full of already-compressed assets: storing instead of
    // deflating makes export several times faster with almost no size cost.
    archive_write_zip_set_compression_store(a);
    archive_write_add_filter_none(a);
    int r = archive_write_open_filename(a, outputPath.fileSystemRepresentation);
    if (r != ARCHIVE_OK) {
        archive_write_free(a);
        return 1;
    }

    NSFileManager *fm = NSFileManager.defaultManager;
    __block int status = 0;

    [sourceURLs enumerateObjectsUsingBlock:^(NSURL *src, NSUInteger idx, BOOL *stop) {
        NSString *prefix = (idx < prefixes.count) ? prefixes[idx] : @"";
        if (![fm fileExistsAtPath:src.path]) return;

        NSDirectoryEnumerator *enumerator = [fm enumeratorAtURL:src
            includingPropertiesForKeys:@[NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey, NSURLFileSizeKey]
            options:0
            errorHandler:nil];
        if (!enumerator) return;

        for (NSURL *fileURL in enumerator) {
            NSNumber *isDir = nil, *isLink = nil, *fileSize = nil;
            [fileURL getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
            [fileURL getResourceValue:&isLink forKey:NSURLIsSymbolicLinkKey error:nil];
            [fileURL getResourceValue:&fileSize forKey:NSURLFileSizeKey error:nil];

            NSString *rel = LCRelativeToSource(fileURL.path, src.path);
            if (rel.length == 0) continue; // root itself or unknown prefix
            NSString *entryName = (prefix.length > 0)
                ? [prefix stringByAppendingPathComponent:rel]
                : rel;
            if (entryName.length == 0) continue; // skip the source root itself

            // Skip regenerable junk (caches, temp files) anywhere, and our
            // backup folder / trash at the top level: huge speed win, and it
            // prevents nested backups.
            BOOL excluded = LCIsExcludedRelativePath(rel);
            if (excluded) {
                if (isDir.boolValue && !isLink.boolValue) [enumerator skipDescendants];
                continue;
            }

            struct archive_entry *entry = archive_entry_new();
            archive_entry_set_pathname(entry, entryName.fileSystemRepresentation);
            archive_entry_set_mtime(entry, (time_t)[[NSDate date] timeIntervalSince1970], 0);

            if (isLink.boolValue) {
                NSString *target = [fm destinationOfSymbolicLinkAtPath:fileURL.path error:nil];
                archive_entry_set_symlink(entry, target.fileSystemRepresentation);
                archive_entry_set_filetype(entry, AE_IFLNK);
                // Do not descend into symlinked directories: guest-app bundles are
                // already archived directly from Applications/, following the
                // sandbox symlink would duplicate them (and could cycle).
                [enumerator skipDescendants];
            } else if (isDir.boolValue) {
                archive_entry_set_filetype(entry, AE_IFDIR);
                archive_entry_set_perm(entry, 0755);
            } else {
                archive_entry_set_filetype(entry, AE_IFREG);
                archive_entry_set_perm(entry, 0644);
                long long size = fileSize.longLongValue;
                archive_entry_set_size(entry, size);
                if (progress) progress.completedUnitCount += size;
            }

            int hr = archive_write_header(a, entry);
            if (hr == ARCHIVE_OK && !isDir.boolValue && !isLink.boolValue && fileSize.longLongValue > 0) {
                FILE *f = fopen(fileURL.path.fileSystemRepresentation, "rb");
                if (f) {
                    char buf[65536];
                    size_t n;
                    while ((n = fread(buf, 1, sizeof(buf), f)) > 0) {
                        if (archive_write_data(a, buf, n) < 0) break;
                    }
                    fclose(f);
                }
            }
            archive_entry_free(entry);
            if (hr < ARCHIVE_OK) { status = 1; break; }
        }
        if (status) *stop = YES;
    }];

    archive_write_close(a);
    archive_write_free(a);
    return status;
}

// ---------------------------------------------------------------------------
// Resumable progress state helpers (shared by export & import)
// ---------------------------------------------------------------------------

static NSString * const kStateOffset = @"safeOffset";
static NSString * const kStateBytes  = @"bytesDone";
static NSString * const kStateNames  = @"completedNames";

static NSDictionary *LCReadProgressState(NSString *statePath) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:statePath];
    return d ?: @{};
}

static void LCWriteProgressState(NSString *statePath,
                                 unsigned long long safeOffset,
                                 unsigned long long bytesDone,
                                 NSArray<NSString *> *names) {
    if (statePath.length == 0) return;
    // Wrap in an explicit pool: this is called from long-running GCD blocks,
    // where autoreleased temporaries would otherwise pile up until the whole
    // operation ends. Binary plist keeps the state compact even with tens of
    // thousands of entry names (old XML state files remain readable).
    @autoreleasepool {
        NSDictionary *state = @{ kStateOffset : @(safeOffset),
                                 kStateBytes : @(bytesDone),
                                 kStateNames : names ?: @[] };
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:state
                                                                  format:NSPropertyListBinaryFormat_v1_0
                                                                 options:0
                                                                   error:nil];
        if (data) {
            [data writeToFile:statePath options:NSDataWritingAtomic error:nil];
        } else {
            [state writeToFile:statePath atomically:YES];
        }
    }
}

// ---------------------------------------------------------------------------
// Resumable zip writer (export)
// ---------------------------------------------------------------------------

struct LCZipWriterClient {
    int fd;
    unsigned long long offset;
};

static int lc_zip_open_cb(struct archive *a, void *client) {
    return ARCHIVE_OK;
}

// Pure POSIX write: no ObjC object per chunk (the old NSData/NSFileHandle
// path allocated ~64 KiB of autoreleased data per write, which blew up the
// memory on multi-GB backups) and proper errno reporting on disk full.
static la_ssize_t lc_zip_write_cb(struct archive *a, void *client, const void *buff, size_t len) {
    struct LCZipWriterClient *c = (struct LCZipWriterClient *)client;
    if (len == 0) return 0;
    const char *p = (const char *)buff;
    size_t remaining = len;
    while (remaining > 0) {
        ssize_t n = write(c->fd, p, remaining);
        if (n < 0) {
            if (errno == EINTR) continue;
            archive_set_error(a, errno, "%s", strerror(errno));
            return -1;
        }
        if (n == 0) {
            archive_set_error(a, EIO, "write failed");
            return -1;
        }
        p += n;
        remaining -= (size_t)n;
        c->offset += (unsigned long long)n;
    }
    return (la_ssize_t)len;
}

static int lc_zip_close_cb(struct archive *a, void *client) {
    struct LCZipWriterClient *c = (struct LCZipWriterClient *)client;
    if (c->fd >= 0) {
        close(c->fd);
        c->fd = -1;
    }
    return ARCHIVE_OK;
}

int LCArchiveDirectoriesResumable(NSArray<NSURL*> *sourceURLs,
                                  NSArray<NSString*> *prefixes,
                                  NSString *outputPath,
                                  NSString *statePath,
                                  NSProgress *progress,
                                  BOOL *resumed) {
    return LCArchiveDirectoriesResumableCancellable(sourceURLs, prefixes, outputPath, statePath, progress, resumed, NULL);
}

int LCArchiveDirectoriesResumableCancellable(NSArray<NSURL*> *sourceURLs,
                                             NSArray<NSString*> *prefixes,
                                             NSString *outputPath,
                                             NSString *statePath,
                                             NSProgress *progress,
                                             BOOL *resumed,
                                             BOOL (^checkCancelled)(void)) {
    if (sourceURLs.count == 0) return 1;
    NSFileManager *fm = NSFileManager.defaultManager;

    // ---- load previous progress (if any)
    NSDictionary *st = LCReadProgressState(statePath);
    unsigned long long safeOffset = [st[kStateOffset] unsignedLongLongValue];
    unsigned long long bytesDone = [st[kStateBytes] unsignedLongLongValue];
    NSMutableSet<NSString*> *completed = [NSMutableSet setWithArray:st[kStateNames] ?: @[]];
    BOOL isResuming = (safeOffset > 0 || completed.count > 0) && [fm fileExistsAtPath:outputPath];
    if (resumed) *resumed = isResuming;
    if (!isResuming) {
        safeOffset = 0;
        bytesDone = 0;
        completed = [NSMutableSet set];
        [fm removeItemAtPath:outputPath error:nil];
        [fm createFileAtPath:outputPath contents:nil attributes:nil];
        LCWriteProgressState(statePath, 0, 0, @[]);
    }

    int fd = open(outputPath.fileSystemRepresentation, O_RDWR | O_CREAT, 0644);
    if (fd < 0) return 1;
    if (isResuming) {
        // Truncate to the last safe entry offset before appending.
        if (ftruncate(fd, (off_t)safeOffset) != 0) {
            close(fd);
            return 1;
        }
    }
    if (lseek(fd, (off_t)safeOffset, SEEK_SET) < 0) {
        close(fd);
        return 1;
    }

    struct LCZipWriterClient client;
    client.fd = fd;
    client.offset = safeOffset;
    __block struct LCZipWriterClient *clientPtr = &client;

    struct archive *a = archive_write_new();
    archive_write_set_format_zip(a);
    // Sandboxes are full of already-compressed assets: storing instead of
    // deflating makes export several times faster with almost no size cost.
    archive_write_zip_set_compression_store(a);
    archive_write_add_filter_none(a);
    int r = archive_write_open(a, (void *)&client, lc_zip_open_cb, lc_zip_write_cb, lc_zip_close_cb);
    if (r != ARCHIVE_OK) {
        if (client.fd >= 0) close(client.fd);
        archive_write_free(a);
        return 1;
    }

    if (progress) progress.completedUnitCount += bytesDone;
    lc_trace(@"export: début (%lu source(s), reprise=%d, offset=%llu)",
             (unsigned long)sourceURLs.count, isResuming ? 1 : 0, safeOffset);

    __block int status = 0;
    __block int entriesSinceSave = 0;
    __block int tracedEntries = 0;
    __block NSTimeInterval lastSave = [NSDate date].timeIntervalSince1970;
    __block unsigned long long lastSafeOffset = safeOffset;

    [sourceURLs enumerateObjectsUsingBlock:^(NSURL *src, NSUInteger idx, BOOL *stopOuter) {
        NSString *prefix = (idx < prefixes.count) ? prefixes[idx] : @"";
        if (![fm fileExistsAtPath:src.path]) return;

        NSDirectoryEnumerator *enumerator = [fm enumeratorAtURL:src
            includingPropertiesForKeys:@[NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey, NSURLFileSizeKey]
            options:0
            errorHandler:nil];
        if (!enumerator) return;

        for (;;) {
            BOOL finished = NO;
            // The pool now also covers -nextObject: the URL and attribute
            // objects returned by the enumerator are autoreleased before the
            // loop body, so a pool placed only inside the body let them pile
            // up in the GCD block's pool for the whole export.
            @autoreleasepool {
                NSURL *fileURL = [enumerator nextObject];
                if (!fileURL) {
                    finished = YES;
                } else {
                NSNumber *isDir = nil, *isLink = nil, *fileSize = nil;
                [fileURL getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
                [fileURL getResourceValue:&isLink forKey:NSURLIsSymbolicLinkKey error:nil];
                [fileURL getResourceValue:&fileSize forKey:NSURLFileSizeKey error:nil];

                NSString *rel = LCRelativeToSource(fileURL.path, src.path);
                if (rel.length == 0) continue; // root itself or unknown prefix
                NSString *entryName = (prefix.length > 0)
                    ? [prefix stringByAppendingPathComponent:rel]
                    : rel;
                if (entryName.length == 0) continue; // skip the source root itself

                // Skip regenerable junk (caches, temp files) anywhere, and our
                // backup folder / trash at the top level: huge speed win, and it
                // prevents nested backups.
                BOOL excluded = LCIsExcludedRelativePath(rel);
                if (excluded) {
                    if (isDir.boolValue && !isLink.boolValue) [enumerator skipDescendants];
                    continue;
                }

                // Already archived in a previous run: skip it.
                if ([completed containsObject:entryName]) continue;

                if (checkCancelled && checkCancelled()) {
                    status = 2;
                    *stopOuter = YES;
                    break;
                }

                // Regular file: open it before writing its header so an
                // unreadable file is skipped cleanly instead of producing a
                // truncated (corrupt) entry in the archive.
                FILE *f = NULL;
                if (!isLink.boolValue && !isDir.boolValue && fileSize.longLongValue > 0) {
                    f = fopen(fileURL.path.fileSystemRepresentation, "rb");
                    if (!f) continue;
                }

                struct archive_entry *entry = archive_entry_new();
                archive_entry_set_pathname(entry, entryName.fileSystemRepresentation);
                archive_entry_set_mtime(entry, (time_t)[[NSDate date] timeIntervalSince1970], 0);

                if (isLink.boolValue) {
                    NSString *target = [fm destinationOfSymbolicLinkAtPath:fileURL.path error:nil];
                    archive_entry_set_symlink(entry, target ? target.fileSystemRepresentation : "");
                    archive_entry_set_filetype(entry, AE_IFLNK);
                    // Do not descend into symlinked directories: guest-app bundles are
                    // already archived directly from Applications/, following the
                    // sandbox symlink would duplicate them (and could cycle).
                    [enumerator skipDescendants];
                } else if (isDir.boolValue) {
                    archive_entry_set_filetype(entry, AE_IFDIR);
                    archive_entry_set_perm(entry, 0755);
                } else {
                    archive_entry_set_filetype(entry, AE_IFREG);
                    archive_entry_set_perm(entry, 0644);
                    archive_entry_set_size(entry, fileSize.longLongValue);
                }

                BOOL bigFile = f && fileSize.longLongValue >= 64LL * 1024 * 1024;
                if (bigFile) lc_trace(@"export début: %@ (%.0f Mo)", lc_short(entryName), fileSize.longLongValue / 1048576.0);
                int hr = archive_write_header(a, entry);
                int dataError = 0;
                if (hr == ARCHIVE_OK && f) {
                    char buf[65536];
                    size_t n;
                    while ((n = fread(buf, 1, sizeof(buf), f)) > 0) {
                        if (archive_write_data(a, buf, n) < 0) { dataError = 1; break; }
                    }
                    if (ferror(f)) dataError = 1;
                }
                if (f) fclose(f);
                archive_entry_free(entry);
                if (bigFile) lc_trace(@"export fin: %@ (erreur=%d)", lc_short(entryName), (hr < ARCHIVE_OK || dataError) ? 1 : 0);
                if (hr < ARCHIVE_OK || dataError) {
                    status = 1;
                    *stopOuter = YES;
                    break;
                }

                // Entry fully written: it is now part of the safe resume range.
                [completed addObject:entryName];
                lastSafeOffset = clientPtr->offset;
                if (progress) progress.completedUnitCount += fileSize.longLongValue;

                entriesSinceSave++;
                if ((entriesSinceSave & 63) == 0 || entriesSinceSave >= 2000) {
                    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
                    if (entriesSinceSave >= 2000 || now - lastSave >= 10.0) {
                        LCWriteProgressState(statePath, lastSafeOffset,
                                             progress ? progress.completedUnitCount : 0,
                                             [completed allObjects]);
                        entriesSinceSave = 0;
                        lastSave = now;
                    }
                }
                tracedEntries++;
                if (tracedEntries == 1 || (tracedEntries % 256) == 0) {
                    lc_trace(@"export: %d entrées, %.0f Mo / %.0f Mo", tracedEntries,
                             progress ? progress.completedUnitCount / 1048576.0 : 0.0,
                             (double)progress.totalUnitCount / 1048576.0);
                }
                }
            }
            if (finished || status) break;
        }
        if (status) *stopOuter = YES;
    }];

    // Persist the exact resume point before closing (close writes the central
    // directory, which a resume truncates away anyway).
    @autoreleasepool {
        LCWriteProgressState(statePath, lastSafeOffset,
                             progress ? progress.completedUnitCount : 0,
                             [completed allObjects]);
    }
    int closeRc = archive_write_close(a);
    archive_write_free(a);
    if (client.fd >= 0) {
        close(client.fd);
        client.fd = -1;
    }
    if (status == 0 && closeRc < ARCHIVE_OK) status = 1;
    lc_trace(@"export: fini (code=%d, offset=%llu)", status, lastSafeOffset);
    return status;
}

// ---------------------------------------------------------------------------
// Resumable extractor (import)
// ---------------------------------------------------------------------------

/// Reads only the archive headers and sums the uncompressed entry sizes.
/// Used to check free space before starting an import.
int LCArchiveUncompressedSize(NSString *archivePath, unsigned long long *totalSize) {
    if (archivePath.length == 0 || !totalSize) return 1;
    *totalSize = 0;
    struct archive *a = archive_read_new();
    if (!a) return 1;
    archive_read_support_format_all(a);
    archive_read_support_filter_all(a);
    if (archive_read_open_filename(a, archivePath.fileSystemRepresentation, 10240) != ARCHIVE_OK) {
        archive_read_free(a);
        return 1;
    }
    struct archive_entry *entry = NULL;
    int r;
    while ((r = archive_read_next_header(a, &entry)) != ARCHIVE_EOF) {
        if (r < ARCHIVE_WARN) {
            archive_read_close(a);
            archive_read_free(a);
            return 1;
        }
        const char *nameC = archive_entry_pathname(entry);
        NSString *entryName = nameC ? [NSString stringWithUTF8String:nameC] : nil;
        if (entryName) entryName = LCNormalizeExtractName(entryName);
        if (entryName && LCIsSkippedImportName(entryName)) continue;
        la_int64_t size = archive_entry_size(entry);
        if (size > 0) *totalSize += (unsigned long long)size;
    }
    archive_read_close(a);
    archive_read_free(a);
    return 0;
}

int extractResumable(NSString *fileToExtract,
                     NSString *extractionPath,
                     NSProgress *progress,
                     NSString *statePath,
                     BOOL *resumed) {
    return extractResumableCancellable(fileToExtract, extractionPath, progress, statePath, resumed, NULL);
}

int extractResumableCancellable(NSString *fileToExtract,
                                NSString *extractionPath,
                                NSProgress *progress,
                                NSString *statePath,
                                BOOL *resumed,
                                BOOL (^checkCancelled)(void)) {
    struct archive *a;
    struct archive *ext;
    struct archive_entry *entry;
    int flags;
    int r;

    flags = ARCHIVE_EXTRACT_TIME;
    flags |= ARCHIVE_EXTRACT_PERM;
    flags |= ARCHIVE_EXTRACT_ACL;
    flags |= ARCHIVE_EXTRACT_FFLAGS;

    NSDictionary *st = LCReadProgressState(statePath);
    NSMutableSet<NSString*> *completed = [NSMutableSet setWithArray:st[kStateNames] ?: @[]];
    BOOL isResuming = completed.count > 0;
    if (resumed) *resumed = isResuming;

    // Pass 1: compute the decompressed size.
    a = archive_read_new();
    archive_read_support_format_all(a);
    archive_read_support_filter_all(a);
    if ((r = archive_read_open_filename(a, fileToExtract.fileSystemRepresentation, 10240))) {
        archive_read_free(a);
        return 1;
    }
    unsigned long long total = 0;
    unsigned long long entryCount = 0;
    while ((r = archive_read_next_header(a, &entry)) != ARCHIVE_EOF) {
        if (r < ARCHIVE_OK)
            fprintf(stderr, "%s\n", archive_error_string(a));
        if (r < ARCHIVE_WARN) {
            archive_read_close(a);
            archive_read_free(a);
            lc_trace(@"extraction: archive illisible (code %d)", r);
            return 1;
        }
        const char *nameC = archive_entry_pathname(entry);
        NSString *countName = nameC ? [NSString stringWithUTF8String:nameC] : nil;
        if (countName) countName = LCNormalizeExtractName(countName);
        if (!(countName && LCIsSkippedImportName(countName))) {
            total += archive_entry_size(entry);
        }
        entryCount++;
    }
    archive_read_close(a);
    archive_read_free(a);

    if (progress) {
        progress.totalUnitCount = total;
        progress.completedUnitCount = [st[kStateBytes] unsignedLongLongValue];
    }
    lc_trace(@"extraction: %llu entrées, %.0f Mo à extraire, reprise=%d, déjà faits=%lu",
             entryCount, total / 1048576.0, isResuming ? 1 : 0, (unsigned long)completed.count);

    // Pass 2: extract, skipping entries already completed in a previous run.
    a = archive_read_new();
    archive_read_support_format_all(a);
    archive_read_support_filter_all(a);
    if ((r = archive_read_open_filename(a, fileToExtract.fileSystemRepresentation, 10240))) {
        archive_read_free(a);
        return 1;
    }
    ext = archive_write_disk_new();
    archive_write_disk_set_options(ext, flags);
    archive_write_disk_set_standard_lookup(ext);

    int entriesSinceSave = 0;
    int fatalError = 0;
    unsigned long long tracedEntries = 0;
    NSTimeInterval lastSave = [NSDate date].timeIntervalSince1970;

    while ((r = archive_read_next_header(a, &entry)) != ARCHIVE_EOF) {
        // One pool per entry: without it the strings/dates created for each
        // entry stay in the GCD block's pool until the whole extraction ends.
        @autoreleasepool {
            if (r < ARCHIVE_OK)
                fprintf(stderr, "%s\n", archive_error_string(a));
            if (r < ARCHIVE_WARN) {
                fatalError = 1;
                lc_trace(@"extraction ERREUR entête (code %d): %s", r, archive_error_string(a) ?: "");
                break;
            }

            const char *nameC = archive_entry_pathname(entry);
            // Never let a nil name reach stringByAppendingPathComponent: (it
            // raises an exception and kills the app). Non-UTF-8 names fall
            // back to Latin-1 instead of returning nil.
            NSString *entryName = nil;
            if (nameC && nameC[0] != '\0') {
                entryName = [NSString stringWithUTF8String:nameC];
                if (!entryName) {
                    entryName = [NSString stringWithCString:nameC encoding:NSISOLatin1StringEncoding];
                }
            }
            if (!entryName) entryName = @"";

            if (entryName.length > 0 && [completed containsObject:entryName]) {
                archive_read_data_skip(a);
                continue;
            }

            if (checkCancelled && checkCancelled()) {
                LCWriteProgressState(statePath, 0,
                                     progress ? progress.completedUnitCount : 0,
                                     [completed allObjects]);
                archive_read_close(a);
                archive_read_free(a);
                archive_write_close(ext);
                archive_write_free(ext);
                lc_trace(@"extraction: annulée");
                return 2;
            }

            NSString *outName = LCNormalizeExtractName(entryName);
            if (LCIsSkippedImportName(outName)) {
                // Backup folder / trash: never restored (skips copying a nested
                // multi-GB backup that the merge excludes anyway).
                archive_read_data_skip(a);
                continue;
            }
            NSString *fullOutputPath = [extractionPath stringByAppendingPathComponent:outName];
            archive_entry_set_pathname(entry, fullOutputPath.fileSystemRepresentation);

            la_int64_t entrySize = archive_entry_size(entry);
            BOOL bigEntry = entrySize >= 16LL * 1024 * 1024;
            if (bigEntry) lc_trace(@"extraction début: %@ (%.1f Mo)", lc_short(entryName), entrySize / 1048576.0);

            r = archive_write_header(ext, entry);
            if (r < ARCHIVE_OK)
                fprintf(stderr, "%s\n", archive_error_string(ext));
            if (r < ARCHIVE_WARN) {
                fatalError = 1;
                lc_trace(@"extraction ERREUR en-tête (%d) sur %@: %s", r, lc_short(entryName), archive_error_string(ext) ?: "");
                break;
            }

            if (entrySize > 0) {
                r = copy_data(a, ext, progress);
                if (r < ARCHIVE_OK)
                    fprintf(stderr, "%s\n", archive_error_string(ext));
                if (r < ARCHIVE_WARN) {
                    fatalError = 1;
                    lc_trace(@"extraction ERREUR copie (%d) sur %@: %s", r, lc_short(entryName), archive_error_string(ext) ?: "");
                    break;
                }
            }
            r = archive_write_finish_entry(ext);
            if (r < ARCHIVE_OK)
                fprintf(stderr, "%s\n", archive_error_string(ext));
            if (r < ARCHIVE_WARN) {
                fatalError = 1;
                lc_trace(@"extraction ERREUR fin (%d) sur %@: %s", r, lc_short(entryName), archive_error_string(ext) ?: "");
                break;
            }

            if (entryName.length > 0) {
                [completed addObject:entryName];
                entriesSinceSave++;
                if ((entriesSinceSave & 63) == 0 || entriesSinceSave >= 2000) {
                    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
                    if (entriesSinceSave >= 2000 || now - lastSave >= 10.0) {
                        LCWriteProgressState(statePath, 0,
                                             progress ? progress.completedUnitCount : 0,
                                             [completed allObjects]);
                        entriesSinceSave = 0;
                        lastSave = now;
                    }
                }
            }
            if (bigEntry) lc_trace(@"extraction fin: %@", lc_short(entryName));
            tracedEntries++;
            if ((tracedEntries % 256) == 0) {
                lc_trace(@"extraction: %llu entrées, %.0f Mo / %.0f Mo",
                         tracedEntries, progress ? progress.completedUnitCount / 1048576.0 : 0.0,
                         total / 1048576.0);
            }
        }
    }

    @autoreleasepool {
        LCWriteProgressState(statePath, 0,
                             progress ? progress.completedUnitCount : 0,
                             [completed allObjects]);
    }
    archive_read_close(a);
    archive_read_free(a);
    int writeCloseRc = archive_write_close(ext);
    archive_write_free(ext);
    lc_trace(@"extraction: terminée (fatale=%d, fermeture=%d, %llu entrées traitées)", fatalError, writeCloseRc, tracedEntries);

    if (fatalError) return 1;
    if (writeCloseRc < ARCHIVE_WARN) return 1;
    return 0;
}

#pragma mark - Targeted ZIP/APK readers (icon extraction)

static struct archive *LCZipOpenRead(NSString *archivePath)
{
    struct archive *a = archive_read_new();
    if (!a) return NULL;
    archive_read_support_format_all(a);
    archive_read_support_filter_all(a);
    if (archive_read_open_filename(a, archivePath.fileSystemRepresentation, 10240) != ARCHIVE_OK) {
        archive_read_free(a);
        return NULL;
    }
    return a;
}

NSArray<NSDictionary<NSString *, id> *> *LCZipListEntries(NSString *archivePath)
{
    if (archivePath.length == 0) return nil;
    struct archive *a = LCZipOpenRead(archivePath);
    if (!a) return nil;

    NSMutableArray<NSDictionary<NSString *, id> *> *entries = [NSMutableArray array];
    struct archive_entry *entry = NULL;
    while (entries.count < 50000) {
        int r = archive_read_next_header(a, &entry);
        if (r == ARCHIVE_EOF) break;
        if (r < ARCHIVE_WARN) break;
        const char *name = archive_entry_pathname(entry);
        if (!name || name[0] == '\0') continue;
        NSString *nsName = [NSString stringWithUTF8String:name];
        if (!nsName) continue;
        if ([nsName hasSuffix:@"/"]) continue;
        la_int64_t size = archive_entry_size_is_set(entry) ? archive_entry_size(entry) : 0;
        unsigned long long usize = size > 0 ? (unsigned long long)size : 0ULL;
        [entries addObject:@{ @"name": nsName, @"size": @(usize) }];
    }
    archive_read_close(a);
    archive_read_free(a);
    return entries;
}

NSData *LCZipReadEntry(NSString *archivePath, NSString *entryName, NSUInteger maxBytes)
{
    if (archivePath.length == 0 || entryName.length == 0) return nil;
    struct archive *a = LCZipOpenRead(archivePath);
    if (!a) return nil;

    const char *wanted = entryName.fileSystemRepresentation;
    NSData *result = nil;
    struct archive_entry *entry = NULL;
    while (YES) {
        int r = archive_read_next_header(a, &entry);
        if (r == ARCHIVE_EOF) break;
        if (r < ARCHIVE_WARN) break;
        const char *name = archive_entry_pathname(entry);
        if (!name || strcmp(name, wanted) != 0) {
            archive_read_data_skip(a);
            continue;
        }
        if (archive_entry_size_is_set(entry) && archive_entry_size(entry) > (la_int64_t)maxBytes) {
            break;
        }
        NSMutableData *data = [NSMutableData data];
        char buffer[65536];
        BOOL tooBig = NO;
        for (;;) {
            la_ssize_t n = archive_read_data(a, buffer, sizeof(buffer));
            if (n == 0) break;
            if (n < 0) { tooBig = YES; break; }
            if (data.length + (NSUInteger)n > maxBytes) { tooBig = YES; break; }
            [data appendBytes:buffer length:(NSUInteger)n];
        }
        if (!tooBig) result = [data copy];
        break;
    }
    archive_read_close(a);
    archive_read_free(a);
    return result;
}

int LCZipExtractEntryToFile(NSString *archivePath, NSString *entryName, NSString *destinationPath)
{
    if (archivePath.length == 0 || entryName.length == 0 || destinationPath.length == 0) return 1;
    struct archive *a = LCZipOpenRead(archivePath);
    if (!a) return 1;

    const char *wanted = entryName.fileSystemRepresentation;
    int status = 1;
    struct archive_entry *entry = NULL;
    while (YES) {
        int r = archive_read_next_header(a, &entry);
        if (r == ARCHIVE_EOF) break;
        if (r < ARCHIVE_WARN) break;
        const char *name = archive_entry_pathname(entry);
        if (!name || strcmp(name, wanted) != 0) {
            archive_read_data_skip(a);
            continue;
        }

        NSFileManager *fm = [NSFileManager defaultManager];
        [fm removeItemAtPath:destinationPath error:nil];
        if (![fm createFileAtPath:destinationPath contents:nil attributes:nil]) break;
        NSFileHandle *out = [NSFileHandle fileHandleForWritingAtPath:destinationPath];
        if (!out) {
            [fm removeItemAtPath:destinationPath error:nil];
            break;
        }
        BOOL ok = YES;
        char buffer[65536];
        for (;;) {
            la_ssize_t n = archive_read_data(a, buffer, sizeof(buffer));
            if (n == 0) break;
            if (n < 0) { ok = NO; break; }
            @try {
                [out writeData:[NSData dataWithBytes:buffer length:(NSUInteger)n]];
            } @catch (__unused NSException *exception) {
                ok = NO;
                break;
            }
        }
        [out closeFile];
        if (ok) {
            status = 0;
        } else {
            [fm removeItemAtPath:destinationPath error:nil];
        }
        break;
    }
    archive_read_close(a);
    archive_read_free(a);
    return status;
}
