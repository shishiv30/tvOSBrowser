#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Turns a spoken sentence such as "this year's most popular domestic movie" (in Chinese) into a search or
/// browse URL with the site's own filters. Written for the sites that share one front end (kubb.tv, iyf.tv).
@interface BrowserSiteSearch : NSObject

/// A value for a URL query (or path component): percent-encoded, with the separators `& = + # ?` encoded too.
+ (NSString *)encodedQueryValue:(NSString *)value;

/// YES for hosts whose filters are understood (also the hosts whose play pages are recorded).
+ (BOOL)supportsHost:(nullable NSString *)host;

/// Keys: keyword, label, year, region, orderBy (all NSString, empty when not spoken).
+ (NSDictionary<NSString *, NSString *> *)parseSpokenText:(NSString *)text;

/// `baseURLString` is the site origin, e.g. https://www.kubb.tv. Returns nil when there is nothing to search for.
+ (nullable NSString *)URLStringForSpokenText:(NSString *)text baseURLString:(NSString *)baseURLString;

@end

NS_ASSUME_NONNULL_END
