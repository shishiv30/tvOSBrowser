#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Viewing record for the sites that have a known player page (kubb.tv, iyf.tv): one entry per title,
/// holding the episode that was watched last and how far into it. Stored locally in UserDefaults.
@interface BrowserWatchHistoryStore : NSObject

/// Hosts whose play pages are recorded.
+ (BOOL)recordsHost:(nullable NSString *)host;

/// Merges one progress report from the page script (keys: url, title, episode, image, position, duration, next).
- (void)recordProgress:(NSDictionary *)report;

/// Newest first. Each entry: host, url, title, episode, image, position, duration, finished, next, updatedAt.
- (NSArray<NSDictionary *> *)recentEntriesWithLimit:(NSUInteger)limit;


@end

NS_ASSUME_NONNULL_END
