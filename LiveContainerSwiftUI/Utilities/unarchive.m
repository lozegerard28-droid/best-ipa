#import "unarchive.h"

#include <unistd.h>
#include <string.h>
#include "archive.h"
#include "archive_entry.h"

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
    progress.completedUnitCount += size;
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

            NSString *rel = [fileURL.path substringFromIndex:src.path.length];
            if (rel.length > 0 && [rel hasPrefix:@"/"]) rel = [rel substringFromIndex:1];
            NSString *entryName = (prefix.length > 0 && rel.length > 0)
                ? [prefix stringByAppendingPathComponent:rel]
                : (rel.length > 0 ? rel : prefix);
            if (entryName.length == 0) continue; // skip the source root itself

            // Skip regenerable junk (caches, temp files) anywhere, and our own
            // backup folder at the top level: huge speed win, and it prevents
            // nested backups.
            NSArray *relComponents = [rel pathComponents];
            BOOL excluded = [relComponents.firstObject isEqualToString:@"Sauvegardes"];
            if (!excluded) {
                for (NSString *component in relComponents) {
                    if ([component isEqualToString:@"Caches"]
                        || [component isEqualToString:@"tmp"]
                        || [component isEqualToString:@".DS_Store"]) {
                        excluded = YES; break;
                    }
                }
            }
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
    NSDictionary *state = @{ kStateOffset : @(safeOffset),
                             kStateBytes : @(bytesDone),
                             kStateNames : names ?: @[] };
    [state writeToFile:statePath atomically:YES];
}

// ---------------------------------------------------------------------------
// Resumable zip writer (export)
// ---------------------------------------------------------------------------

struct LCZipWriterClient {
    NSFileHandle * __unsafe_unretained fh;
    unsigned long long offset;
};

static int lc_zip_open_cb(struct archive *a, void *client) {
    return ARCHIVE_OK;
}

static la_ssize_t lc_zip_write_cb(struct archive *a, void *client, const void *buff, size_t len) {
    struct LCZipWriterClient *c = (struct LCZipWriterClient *)client;
    if (len == 0) return 0;
    NSData *data = [NSData dataWithBytes:buff length:len];
    @try {
        [c->fh writeData:data];
        c->offset += len;
        return (la_ssize_t)len;
    } @catch (NSException *e) {
        archive_set_error(a, EIO, "%s", e.reason ? e.reason.UTF8String : "write failed");
        return -1;
    }
}

static int lc_zip_close_cb(struct archive *a, void *client) {
    struct LCZipWriterClient *c = (struct LCZipWriterClient *)client;
    @try { [c->fh closeFile]; } @catch (NSException *e) {}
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

    NSFileHandle *fh = [NSFileHandle fileHandleForUpdatingAtPath:outputPath];
    if (!fh) return 1;
    if (isResuming) {
        // truncateAtOffset: is not exposed on the iOS SDK; use POSIX ftruncate.
        ftruncate(fh.fileDescriptor, (off_t)safeOffset);
    }
    [fh seekToFileOffset:safeOffset];

    struct LCZipWriterClient client;
    client.fh = fh;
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
        [fh closeFile];
        archive_write_free(a);
        return 1;
    }

    if (progress) progress.completedUnitCount += bytesDone;

    __block int status = 0;
    __block int entriesSinceSave = 0;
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

        for (NSURL *fileURL in enumerator) {
            NSNumber *isDir = nil, *isLink = nil, *fileSize = nil;
            [fileURL getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
            [fileURL getResourceValue:&isLink forKey:NSURLIsSymbolicLinkKey error:nil];
            [fileURL getResourceValue:&fileSize forKey:NSURLFileSizeKey error:nil];

            NSString *rel = [fileURL.path substringFromIndex:src.path.length];
            if (rel.length > 0 && [rel hasPrefix:@"/"]) rel = [rel substringFromIndex:1];
            NSString *entryName = (prefix.length > 0 && rel.length > 0)
                ? [prefix stringByAppendingPathComponent:rel]
                : (rel.length > 0 ? rel : prefix);
            if (entryName.length == 0) continue; // skip the source root itself

            // Skip regenerable junk (caches, temp files) anywhere, and our own
            // backup folder at the top level: huge speed win, and it prevents
            // nested backups.
            NSArray *relComponents = [rel pathComponents];
            BOOL excluded = [relComponents.firstObject isEqualToString:@"Sauvegardes"];
            if (!excluded) {
                for (NSString *component in relComponents) {
                    if ([component isEqualToString:@"Caches"]
                        || [component isEqualToString:@"tmp"]
                        || [component isEqualToString:@".DS_Store"]) {
                        excluded = YES; break;
                    }
                }
            }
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
                archive_entry_set_size(entry, fileSize.longLongValue);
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
            if (hr < ARCHIVE_OK) {
                status = 1;
                *stopOuter = YES;
                break;
            }

            // Entry fully written: it is now part of the safe resume range.
            [completed addObject:entryName];
            lastSafeOffset = clientPtr->offset;
            if (progress) progress.completedUnitCount += fileSize.longLongValue;

            entriesSinceSave++;
            NSTimeInterval now = [NSDate date].timeIntervalSince1970;
            if (entriesSinceSave >= 2000 || now - lastSave >= 10.0) {
                LCWriteProgressState(statePath, lastSafeOffset,
                                     progress ? progress.completedUnitCount : 0,
                                     [completed allObjects]);
                entriesSinceSave = 0;
                lastSave = now;
            }
        }
        if (status) *stopOuter = YES;
    }];

    // Persist the exact resume point before closing (close writes the central
    // directory, which a resume truncates away anyway).
    LCWriteProgressState(statePath, lastSafeOffset,
                         progress ? progress.completedUnitCount : 0,
                         [completed allObjects]);
    archive_write_close(a);
    archive_write_free(a);
    return status;
}

// ---------------------------------------------------------------------------
// Resumable extractor (import)
// ---------------------------------------------------------------------------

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
    while ((r = archive_read_next_header(a, &entry)) != ARCHIVE_EOF) {
        if (r < ARCHIVE_OK)
            fprintf(stderr, "%s\n", archive_error_string(a));
        if (r < ARCHIVE_WARN) {
            archive_read_close(a);
            archive_read_free(a);
            return 1;
        }
        total += archive_entry_size(entry);
    }
    archive_read_close(a);
    archive_read_free(a);

    if (progress) {
        progress.totalUnitCount = total;
        progress.completedUnitCount = [st[kStateBytes] unsignedLongLongValue];
    }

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
    NSTimeInterval lastSave = [NSDate date].timeIntervalSince1970;

    while ((r = archive_read_next_header(a, &entry)) != ARCHIVE_EOF) {
        if (r < ARCHIVE_OK)
            fprintf(stderr, "%s\n", archive_error_string(a));
        if (r < ARCHIVE_WARN)
            break;

        const char *nameC = archive_entry_pathname(entry);
        NSString *entryName = nameC ? [NSString stringWithUTF8String:nameC] : @"";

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
            return 2;
        }

        NSString *fullOutputPath = [extractionPath stringByAppendingPathComponent:entryName];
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

        if (entryName.length > 0) {
            [completed addObject:entryName];
            entriesSinceSave++;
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

    LCWriteProgressState(statePath, 0,
                         progress ? progress.completedUnitCount : 0,
                         [completed allObjects]);
    archive_read_close(a);
    archive_read_free(a);
    archive_write_close(ext);
    archive_write_free(ext);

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
