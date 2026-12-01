#import "BrowserSiteSearch.h"

// The word lists below are the site's own filter vocabulary (they must match the labels the site shows)
// plus the everyday words people use for them. They are the only place this file knows Chinese.

static NSArray<NSString *> *BrowserSiteSearchHosts(void) {
    return @[@"kubb.tv", @"iyf.tv"];
}

/// Category composites that say region and category at once: {word, region, label}.
static NSArray<NSArray<NSString *> *> *BrowserSiteSearchComposites(void) {
    static NSArray<NSArray<NSString *> *> *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = @[
            @[@"\u97E9\u5267", @"\u97E9\u56FD", @"\u7535\u89C6\u5267"],   // Korean drama
            @[@"\u7F8E\u5267", @"\u6B27\u7F8E", @"\u7535\u89C6\u5267"],   // US drama
            @[@"\u65E5\u5267", @"\u65E5\u672C", @"\u7535\u89C6\u5267"],   // Japanese drama
            @[@"\u6CF0\u5267", @"\u6CF0\u56FD", @"\u7535\u89C6\u5267"],   // Thai drama
            @[@"\u82F1\u5267", @"\u82F1\u56FD", @"\u7535\u89C6\u5267"],   // British drama
            @[@"\u6E2F\u5267", @"\u9999\u6E2F", @"\u7535\u89C6\u5267"],   // Hong Kong drama
            @[@"\u53F0\u5267", @"\u53F0\u6E7E", @"\u7535\u89C6\u5267"],   // Taiwan drama
            @[@"\u56FD\u4EA7\u5267", @"\u5927\u9646", @"\u7535\u89C6\u5267"], // domestic drama
            @[@"\u56FD\u5267", @"\u5927\u9646", @"\u7535\u89C6\u5267"],
            @[@"\u65E5\u6F2B", @"\u65E5\u672C", @"\u52A8\u6F2B"],         // Japanese anime
            @[@"\u56FD\u6F2B", @"\u5927\u9646", @"\u52A8\u6F2B"],         // Chinese anime
            @[@"\u97E9\u7EFC", @"\u97E9\u56FD", @"\u7EFC\u827A"],         // Korean variety
            @[@"\u6E2F\u7247", @"\u9999\u6E2F", @"\u7535\u5F71"],         // Hong Kong film
            @[@"\u56FD\u4EA7\u7247", @"\u5927\u9646", @"\u7535\u5F71"],   // domestic film
        ];
    });
    return table;
}

/// Category words: {word, label}. Longer words first so that "short drama" wins over "drama".
static NSArray<NSArray<NSString *> *> *BrowserSiteSearchLabels(void) {
    static NSArray<NSArray<NSString *> *> *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = @[
            @[@"\u77ED\u5267", @"\u77ED\u5267"],
            @[@"\u7535\u89C6\u5267", @"\u7535\u89C6\u5267"],
            @[@"\u8FDE\u7EED\u5267", @"\u7535\u89C6\u5267"],
            @[@"\u5267\u96C6", @"\u7535\u89C6\u5267"],
            @[@"\u7EFC\u827A", @"\u7EFC\u827A"],
            @[@"\u52A8\u753B\u7247", @"\u52A8\u6F2B"],
            @[@"\u52A8\u6F2B", @"\u52A8\u6F2B"],
            @[@"\u52A8\u753B", @"\u52A8\u6F2B"],
            @[@"\u756A\u5267", @"\u52A8\u6F2B"],
            @[@"\u5361\u901A", @"\u52A8\u6F2B"],
            @[@"\u4F53\u80B2", @"\u4F53\u80B2"],
            @[@"\u8D5B\u4E8B", @"\u4F53\u80B2"],
            @[@"\u7535\u5F71", @"\u7535\u5F71"],
            @[@"\u5F71\u7247", @"\u7535\u5F71"],
            @[@"\u5927\u7247", @"\u7535\u5F71"],
        ];
    });
    return table;
}

static NSArray<NSArray<NSString *> *> *BrowserSiteSearchYears(void) {
    static NSArray<NSArray<NSString *> *> *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = @[
            @[@"\u4ECA\u5E74", @"\u4ECA\u5E74"],
            @[@"\u53BB\u5E74", @"\u53BB\u5E74"],
            @[@"\u524D\u5E74", @"\u66F4\u65E9"],
            @[@"\u66F4\u65E9", @"\u66F4\u65E9"],
            @[@"\u4EE5\u524D", @"\u66F4\u65E9"],
            @[@"\u65E9\u671F", @"\u66F4\u65E9"],
            @[@"90\u5E74\u4EE3", @"90\u5E74\u4EE3"],
            @[@"\u4E5D\u5341\u5E74\u4EE3", @"90\u5E74\u4EE3"],
            @[@"80\u5E74\u4EE3", @"80\u5E74\u4EE3"],
            @[@"\u516B\u5341\u5E74\u4EE3", @"80\u5E74\u4EE3"],
            @[@"\u6000\u65E7", @"\u6000\u65E7"],
            @[@"\u8001\u7247", @"\u6000\u65E7"],
            @[@"\u7ECF\u5178", @"\u6000\u65E7"],
        ];
    });
    return table;
}

/// Sorting: {word, orderBy}. 1 newest update, 2 popularity, 3 rating.
static NSArray<NSArray<NSString *> *> *BrowserSiteSearchOrders(void) {
    static NSArray<NSArray<NSString *> *> *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = @[
            @[@"\u4EBA\u6C14", @"2"], @[@"\u70ED\u95E8", @"2"], @[@"\u6700\u70ED", @"2"], @[@"\u70ED\u5EA6", @"2"],
            @[@"\u6700\u706B", @"2"], @[@"\u706B\u7206", @"2"],
            @[@"\u8BC4\u5206", @"3"], @[@"\u9AD8\u5206", @"3"], @[@"\u53E3\u7891", @"3"], @[@"\u597D\u8BC4", @"3"],
            @[@"\u8BC4\u4EF7", @"3"],
            @[@"\u6700\u65B0", @"1"], @[@"\u66F4\u65B0", @"1"], @[@"\u65B0\u4E0A", @"1"],
        ];
    });
    return table;
}

/// Regions: {word, region}. Only used when the sentence also names a category, a year or a sorting,
/// so that a title such as "Captain America" keeps its country word.
static NSArray<NSArray<NSString *> *> *BrowserSiteSearchRegions(void) {
    static NSArray<NSArray<NSString *> *> *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = @[
            @[@"\u4E2D\u56FD\u5927\u9646", @"\u5927\u9646"], @[@"\u56FD\u4EA7", @"\u5927\u9646"], @[@"\u5927\u9646", @"\u5927\u9646"],
            @[@"\u5185\u5730", @"\u5927\u9646"],
            @[@"\u9999\u6E2F", @"\u9999\u6E2F"], @[@"\u53F0\u6E7E", @"\u53F0\u6E7E"], @[@"\u65E5\u672C", @"\u65E5\u672C"],
            @[@"\u97E9\u56FD", @"\u97E9\u56FD"], @[@"\u6B27\u7F8E", @"\u6B27\u7F8E"], @[@"\u597D\u83B1\u575E", @"\u6B27\u7F8E"],
            @[@"\u7F8E\u56FD", @"\u6B27\u7F8E"], @[@"\u82F1\u56FD", @"\u82F1\u56FD"], @[@"\u6CF0\u56FD", @"\u6CF0\u56FD"],
            @[@"\u5176\u4ED6", @"\u5176\u5B83"], @[@"\u5176\u5B83", @"\u5176\u5B83"],
        ];
    });
    return table;
}

static NSDictionary<NSString *, NSString *> *BrowserSiteSearchCategoryIDs(void) {
    return @{@"\u7535\u5F71": @"0,1,3", @"\u7535\u89C6\u5267": @"0,1,4", @"\u7EFC\u827A": @"0,1,5",
             @"\u52A8\u6F2B": @"0,1,6", @"\u77ED\u5267": @"0,1,8", @"\u4F53\u80B2": @"0,1,95"};
}

static NSDictionary<NSString *, NSString *> *BrowserSiteSearchCategorySlugs(void) {
    return @{@"\u7535\u5F71": @"movie", @"\u7535\u89C6\u5267": @"drama", @"\u7EFC\u827A": @"variety",
             @"\u52A8\u6F2B": @"anime", @"\u77ED\u5267": @"short", @"\u4F53\u80B2": @"sport"};
}

/// Removes every occurrence of `token` (a word said twice must not leave a copy behind to be taken for the
/// keyword); returns whether it was there.
static BOOL BrowserSiteSearchTake(NSMutableString *text, NSString *token) {
    return [text replaceOccurrencesOfString:token withString:@"" options:0 range:NSMakeRange(0, text.length)] > 0;
}

/// Regular expressions are compiled once per pattern, not on every spoken search.
static NSRegularExpression *BrowserSiteSearchRegex(NSString *pattern) {
    static NSMutableDictionary<NSString *, NSRegularExpression *> *cache;
    @synchronized ([BrowserSiteSearch class]) {
        if (cache == nil) {
            cache = [NSMutableDictionary dictionary];
        }
        NSRegularExpression *expression = cache[pattern];
        if (expression == nil) {
            expression = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
            cache[pattern] = expression;
        }
        return expression;
    }
}

/// Dictation sometimes returns the sentence twice ("A A"), or a phrase twice inside it. A stretch of three or
/// more characters that is immediately repeated is reduced to one copy, so that a filter word is not seen
/// twice and the repeated half cannot end up as the keyword. Shorter repeats are left alone: they can be a
/// real title ("bye bye").
static NSString *BrowserSiteSearchCollapseRepeats(NSString *text) {
    static NSRegularExpression *repeated;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        repeated = [NSRegularExpression regularExpressionWithPattern:@"(.{3,}?)\\1+"
                                                             options:NSRegularExpressionDotMatchesLineSeparators
                                                               error:nil];
    });
    NSString *current = text;
    for (NSUInteger pass = 0; pass < 4; pass++) {
        NSString *next = [repeated stringByReplacingMatchesInString:current options:0 range:NSMakeRange(0, current.length) withTemplate:@"$1"];
        if ([next isEqualToString:current]) {
            break;
        }
        current = next;
    }
    return current;
}

@implementation BrowserSiteSearch

+ (NSString *)encodedQueryValue:(NSString *)value {
    NSMutableCharacterSet *allowed = [NSCharacterSet.URLQueryAllowedCharacterSet mutableCopy];
    [allowed removeCharactersInString:@"&=+#?"];
    return [value stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

+ (BOOL)supportsHost:(NSString *)host {
    NSString *lower = host.lowercaseString ?: @"";
    for (NSString *suffix in BrowserSiteSearchHosts()) {
        if ([lower isEqualToString:suffix] || [lower hasSuffix:[@"." stringByAppendingString:suffix]]) {
            return YES;
        }
    }
    return NO;
}

+ (NSDictionary<NSString *, NSString *> *)parseSpokenText:(NSString *)text {
    // Dictation may come back in Traditional characters; the site's vocabulary is Simplified.
    NSString *simplified = [text stringByApplyingTransform:@"Hant-Hans" reverse:NO] ?: text;
    NSMutableString *rest = [simplified mutableCopy];
    NSCharacterSet *separators = [NSCharacterSet characterSetWithCharactersInString:@" \t\n,.;:!?\u3002\uFF0C\uFF01\uFF1F\u3001\uFF1B\uFF1A"];
    rest = [[[rest componentsSeparatedByCharactersInSet:separators] componentsJoinedByString:@""] mutableCopy];
    rest = [BrowserSiteSearchCollapseRepeats(rest) mutableCopy];

    // Leading command words: "open", "search", "I want to watch" ...
    NSRegularExpression *leading = BrowserSiteSearchRegex(@"^(\u8BF7|\u5E2E\u6211|\u7ED9\u6211|\u6211\u60F3\u8981|\u6211\u60F3|\u6211\u8981)?(\u6253\u5F00|\u641C\u7D22|\u641C\u5BFB|\u67E5\u627E|\u627E\u4E00\u4E0B|\u67E5\u4E00\u4E0B|\u89C2\u770B|\u64AD\u653E|\u641C|\u627E|\u67E5|\u770B)*");
    NSTextCheckingResult *match = [leading firstMatchInString:rest options:0 range:NSMakeRange(0, rest.length)];
    if (match != nil && match.range.length > 0) {
        [rest deleteCharactersInRange:match.range];
    }

    NSString *label = @"";
    NSString *year = @"";
    NSString *region = @"";
    NSString *orderBy = @"";

    for (NSArray<NSString *> *entry in BrowserSiteSearchComposites()) {
        if (BrowserSiteSearchTake(rest, entry[0])) {
            region = entry[1];
            label = entry[2];
            break;
        }
    }
    // Every matching word is removed from the sentence; the first one found decides the value.
    for (NSArray<NSString *> *entry in BrowserSiteSearchLabels()) {
        if (BrowserSiteSearchTake(rest, entry[0]) && label.length == 0) {
            label = entry[1];
        }
    }
    for (NSArray<NSString *> *entry in BrowserSiteSearchYears()) {
        if (BrowserSiteSearchTake(rest, entry[0]) && year.length == 0) {
            year = entry[1];
        }
    }
    if (year.length == 0) {
        // A plain year such as 2024 maps onto the site's buckets.
        NSRegularExpression *plainYear = BrowserSiteSearchRegex(@"(19|20)\\d{2}\u5E74?");
        NSTextCheckingResult *found = [plainYear firstMatchInString:rest options:0 range:NSMakeRange(0, rest.length)];
        if (found != nil && label.length > 0) {
            NSInteger value = [[rest substringWithRange:NSMakeRange(found.range.location, 4)] integerValue];
            NSInteger current = [NSCalendar.currentCalendar component:NSCalendarUnitYear fromDate:NSDate.date];
            year = value >= current ? @"\u4ECA\u5E74" : value == current - 1 ? @"\u53BB\u5E74"
                 : value >= 2000 ? @"\u66F4\u65E9" : value >= 1990 ? @"90\u5E74\u4EE3" : value >= 1980 ? @"80\u5E74\u4EE3" : @"\u6000\u65E7";
            [rest deleteCharactersInRange:found.range];
        }
    }
    for (NSArray<NSString *> *entry in BrowserSiteSearchOrders()) {
        if (BrowserSiteSearchTake(rest, entry[0]) && orderBy.length == 0) {
            orderBy = entry[1];
        }
    }
    BOOL hasFilter = label.length > 0 || year.length > 0 || orderBy.length > 0;
    if (region.length == 0 && hasFilter) {
        for (NSArray<NSString *> *entry in BrowserSiteSearchRegions()) {
            if (BrowserSiteSearchTake(rest, entry[0]) && region.length == 0) {
                region = entry[1];
            }
        }
    }
    hasFilter = hasFilter || region.length > 0;

    NSString *keyword = rest;
    if (hasFilter) {
        // Filler words only make sense around filters; a bare title keeps every character.
        NSRegularExpression *fillers = BrowserSiteSearchRegex(@"(\u7684|\u6700|\u9AD8|\u597D\u770B|\u63A8\u8350|\u6392\u884C\u699C|\u6392\u884C|\u699C\u5355|\u699C|\u4E00\u4E0B|\u4E00\u90E8|\u4E00\u4E9B|\u6709\u54EA\u4E9B|\u6709\u4EC0\u4E48|\u4EC0\u4E48|\u54EA\u4E9B|\u90FD\u6709|\u76F8\u5173|\u5173\u4E8E|\u5427|\u5462|\u554A|\u5440|\u4E86|\u8BF7|\u7ED9\u6211|\u770B\u770B|\u770B|\u7B2C\u4E00|\u591A|\u65B0)");
        keyword = [fillers stringByReplacingMatchesInString:rest options:0 range:NSMakeRange(0, rest.length) withTemplate:@""];
        if (keyword.length < 2) {
            keyword = @"";
        }
    }
    return @{@"keyword": keyword ?: @"", @"label": label, @"year": year, @"region": region, @"orderBy": orderBy};
}

#define BrowserSiteSearchEncode(value) [BrowserSiteSearch encodedQueryValue:(value)]

+ (NSString *)URLStringForSpokenText:(NSString *)text baseURLString:(NSString *)baseURLString {
    NSDictionary<NSString *, NSString *> *parsed = [self parseSpokenText:text];
    NSString *keyword = parsed[@"keyword"];
    NSString *label = parsed[@"label"];
    NSString *year = parsed[@"year"];
    NSString *region = parsed[@"region"];
    NSString *orderBy = parsed[@"orderBy"];
    BOOL hasFilter = label.length > 0 || year.length > 0 || region.length > 0 || orderBy.length > 0;
    NSString *base = [baseURLString hasSuffix:@"/"] ? [baseURLString substringToIndex:baseURLString.length - 1] : baseURLString;

    if (keyword.length == 0 && !hasFilter) {
        return nil;
    }
    NSMutableArray<NSString *> *query = [NSMutableArray array];
    if (keyword.length > 0) {
        // Search page. The site selects its category by `cid`; `label` only names it.
        if (label.length > 0) {
            [query addObject:[@"cid=" stringByAppendingString:BrowserSiteSearchCategoryIDs()[label] ?: @""]];
            [query addObject:@"tag="];
            [query addObject:[@"label=" stringByAppendingString:BrowserSiteSearchEncode(label)]];
        }
        if (year.length > 0) { [query addObject:[@"year=" stringByAppendingString:BrowserSiteSearchEncode(year)]]; }
        if (region.length > 0) { [query addObject:[@"region=" stringByAppendingString:BrowserSiteSearchEncode(region)]]; }
        if (orderBy.length > 0) { [query addObject:[@"orderBy=" stringByAppendingString:orderBy]]; }
        NSString *path = [NSString stringWithFormat:@"%@/search/%@", base, BrowserSiteSearchEncode(keyword)];
        return query.count > 0 ? [NSString stringWithFormat:@"%@?%@", path, [query componentsJoinedByString:@"&"]] : path;
    }
    // No title was spoken: a search page needs one, so browse the category instead.
    NSString *slug = BrowserSiteSearchCategorySlugs()[label.length > 0 ? label : @"\u7535\u5F71"];
    if (region.length > 0) { [query addObject:[@"region=" stringByAppendingString:BrowserSiteSearchEncode(region)]]; }
    if (year.length > 0) { [query addObject:[@"year=" stringByAppendingString:BrowserSiteSearchEncode(year)]]; }
    if (orderBy.length > 0) { [query addObject:[@"orderBy=" stringByAppendingString:orderBy]]; }
    NSString *path = [NSString stringWithFormat:@"%@/list/%@", base, slug];
    return query.count > 0 ? [NSString stringWithFormat:@"%@?%@", path, [query componentsJoinedByString:@"&"]] : path;
}

@end
