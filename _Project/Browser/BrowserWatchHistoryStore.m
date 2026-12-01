#import "BrowserWatchHistoryStore.h"
#import "BrowserSiteSearch.h"

#import <TVServices/TVServices.h>

static NSString * const kWatchHistoryDefaultsKey = @"WatchHistory";
static const NSUInteger kWatchHistoryMaxEntries = 200;
/// Past this share of the duration an episode counts as watched.
static const double kWatchFinishedFraction = 0.95;
/// Only titles watched for at least a minute are recorded; shorter plays are sampling, not viewing.
static const double kWatchMinimumSeconds = 60.0;
/// The Top Shelf (Apple TV home screen) shows this many titles. The extension reads them from the app group.
static const NSUInteger kTopShelfMaxEntries = 8;
static NSString * const kTopShelfAppGroup = @"group.com.conjeezou.tvbrowser";
static NSString * const kTopShelfEntriesKey = @"TopShelfEntries";

FOUNDATION_EXPORT void BrowserInputTraceMessage(NSString *message);

@implementation BrowserWatchHistoryStore

+ (BOOL)recordsHost:(NSString *)host {
    // The sites with a known player page are the sites whose filters are understood: one list, in BrowserSiteSearch.
    return [BrowserSiteSearch supportsHost:host];
}

/// Same title = same host and same play page path (the episode id is only in the query).
static NSString *BrowserWatchKey(NSURL *url) {
    return [NSString stringWithFormat:@"%@%@", url.host.lowercaseString ?: @"", url.path ?: @""];
}

- (NSArray<NSDictionary *> *)allEntries {
    NSArray *stored = [[NSUserDefaults standardUserDefaults] arrayForKey:kWatchHistoryDefaultsKey];
    return stored ?: @[];
}

- (void)recordProgress:(NSDictionary *)report {
    NSString *urlString = [report[@"url"] isKindOfClass:[NSString class]] ? report[@"url"] : @"";
    NSURL *url = [NSURL URLWithString:urlString];
    if (url == nil || ![BrowserWatchHistoryStore recordsHost:url.host]) {
        return;
    }
    double position = [report[@"position"] respondsToSelector:@selector(doubleValue)] ? [report[@"position"] doubleValue] : 0.0;
    double duration = [report[@"duration"] respondsToSelector:@selector(doubleValue)] ? [report[@"duration"] doubleValue] : 0.0;
    if (position < kWatchMinimumSeconds) {
        BrowserInputTraceMessage([NSString stringWithFormat:@"watch report ignored (%.0fs of %.0fs, below %.0fs): %@", position, duration, kWatchMinimumSeconds, report[@"title"] ?: @"?"]);
        return;
    }
    BOOL finished = duration > 0.0 && position >= duration * kWatchFinishedFraction;

    NSString *key = BrowserWatchKey(url);
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    NSDictionary *previous = nil;
    for (NSDictionary *entry in [self allEntries]) {
        NSURL *entryURL = [NSURL URLWithString:entry[@"url"] ?: @""];
        if (entryURL != nil && [BrowserWatchKey(entryURL) isEqualToString:key]) {
            previous = entry;
        } else {
            [entries addObject:entry];
        }
    }
    NSString *title = [report[@"title"] isKindOfClass:[NSString class]] && [report[@"title"] length] > 0 ? report[@"title"] : previous[@"title"];
    NSDictionary *entry = @{
        @"host": url.host.lowercaseString ?: @"",
        @"url": urlString,
        @"title": title ?: @"",
        @"episode": [report[@"episode"] isKindOfClass:[NSString class]] ? report[@"episode"] : @"",
        @"image": [report[@"image"] isKindOfClass:[NSString class]] ? report[@"image"] : (previous[@"image"] ?: @""),
        @"next": [report[@"next"] isKindOfClass:[NSString class]] ? report[@"next"] : @"",
        @"position": @(finished ? 0.0 : position),
        @"duration": @(duration),
        @"finished": @(finished),
        @"updatedAt": @(NSDate.date.timeIntervalSince1970),
    };
    [entries insertObject:entry atIndex:0];
    if (entries.count > kWatchHistoryMaxEntries) {
        [entries removeObjectsInRange:NSMakeRange(kWatchHistoryMaxEntries, entries.count - kWatchHistoryMaxEntries)];
    }
    [[NSUserDefaults standardUserDefaults] setObject:entries forKey:kWatchHistoryDefaultsKey];
    BrowserInputTraceMessage([NSString stringWithFormat:@"watch recorded: %@ %@ at %.0fs of %.0fs (%lu titles)", title ?: @"?", entry[@"episode"], position, duration, (unsigned long)entries.count]);
    [self publishTopShelfEntries];
}

/// An entry counts when it reached the minimum, or was watched to the end (its position is reset to 0).
static BOOL BrowserWatchEntryQualifies(NSDictionary *entry) {
    return [entry[@"finished"] boolValue] || [entry[@"position"] doubleValue] >= kWatchMinimumSeconds;
}

/// Writes what the Top Shelf extension needs into the shared app group and tells the system to reload it.
/// Tapping an item opens tvbrowser://continue?url=...&position=..., handled in SceneDelegate.m.
- (void)publishTopShelfEntries {
    NSMutableArray<NSDictionary *> *payload = [NSMutableArray array];
    for (NSDictionary *entry in [self allEntries]) {
        if (payload.count >= kTopShelfMaxEntries) {
            break;
        }
        if (!BrowserWatchEntryQualifies(entry) || [entry[@"title"] length] == 0) {
            continue;
        }
        BOOL finished = [entry[@"finished"] boolValue];
        NSString *target = (finished && [entry[@"next"] length] > 0) ? entry[@"next"] : entry[@"url"];
        // The position and the progress bar are rounded (15 seconds, 5 percent): the payload then changes only now
        // and then, not on every 5 second report, and the Top Shelf is not reloaded each time.
        double position = finished ? 0.0 : floor([entry[@"position"] doubleValue] / 15.0) * 15.0;
        double duration = [entry[@"duration"] doubleValue];
        NSString *encoded = [BrowserSiteSearch encodedQueryValue:target];
        NSString *episode = [entry[@"episode"] length] > 0 ? [@" \u00B7 " stringByAppendingString:entry[@"episode"]] : @"";
        NSURL *url = [NSURL URLWithString:entry[@"url"] ?: @""];
        [payload addObject:@{
            @"id": BrowserWatchKey(url ?: [NSURL URLWithString:@"https://invalid/"]),
            @"title": [NSString stringWithFormat:@"%@%@", entry[@"title"], episode],
            @"image": entry[@"image"] ?: @"",
            @"progress": @(finished ? 1.0 : (duration > 0.0 ? round(position / duration * 20.0) / 20.0 : 0.0)),
            @"url": [NSString stringWithFormat:@"tvbrowser://continue?url=%@&position=%.0f", encoded, position],
        }];
    }
    // A progress report comes every few seconds; the Top Shelf only has to be reloaded when what it shows changed
    // (a new title or episode, a title that has just reached the minimum, a finished episode).
    static NSArray<NSDictionary *> *lastPublished;
    static NSUserDefaults *shared;
    if (lastPublished != nil && [lastPublished isEqualToArray:payload]) {
        return;
    }
    lastPublished = [payload copy];
    if (shared == nil) {
        shared = [[NSUserDefaults alloc] initWithSuiteName:kTopShelfAppGroup];
    }
    [shared setObject:payload forKey:kTopShelfEntriesKey];
    BrowserInputTraceMessage([NSString stringWithFormat:@"top shelf: %lu entries published", (unsigned long)payload.count]);
    [TVTopShelfContentProvider topShelfContentDidChange];
}

- (NSArray<NSDictionary *> *)recentEntriesWithLimit:(NSUInteger)limit {
    NSMutableArray<NSDictionary *> *qualifying = [NSMutableArray array];
    for (NSDictionary *entry in [self allEntries]) {
        if (BrowserWatchEntryQualifies(entry)) {
            [qualifying addObject:entry];
        }
        if (qualifying.count >= limit) {
            break;
        }
    }
    return qualifying;
}

@end
