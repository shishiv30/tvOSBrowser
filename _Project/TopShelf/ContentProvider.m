#import "ContentProvider.h"

// Shared with the app (BrowserWatchHistoryStore.m): same group and key.
static NSString * const kTopShelfAppGroup = @"group.com.conjeezou.tvbrowser";
static NSString * const kTopShelfEntriesKey = @"TopShelfEntries";

@implementation ContentProvider

- (void)loadTopShelfContentWithCompletionHandler:(void (^)(id<TVTopShelfContent> _Nullable content))completionHandler {
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:kTopShelfAppGroup];
    NSArray *entries = [defaults arrayForKey:kTopShelfEntriesKey];
    NSMutableArray<TVTopShelfSectionedItem *> *items = [NSMutableArray array];
    for (NSDictionary *entry in entries) {
        if (![entry isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSString *identifier = entry[@"id"];
        NSURL *actionURL = [NSURL URLWithString:entry[@"url"] ?: @""];
        if (identifier.length == 0 || actionURL == nil) {
            continue;
        }
        TVTopShelfSectionedItem *item = [[TVTopShelfSectionedItem alloc] initWithIdentifier:identifier];
        item.title = entry[@"title"] ?: @"";
        item.imageShape = TVTopShelfSectionedItemImageShapePoster;
        NSURL *imageURL = [NSURL URLWithString:entry[@"image"] ?: @""];
        if (imageURL != nil) {
            [item setImageURL:imageURL forTraits:TVTopShelfItemImageTraitScreenScale1x | TVTopShelfItemImageTraitScreenScale2x];
        }
        item.playbackProgress = MIN(1.0, MAX(0.0, [entry[@"progress"] doubleValue]));
        item.playAction = [[TVTopShelfAction alloc] initWithURL:actionURL];
        item.displayAction = [[TVTopShelfAction alloc] initWithURL:actionURL];
        [items addObject:item];
    }
    if (items.count == 0) {
        completionHandler(nil);
        return;
    }
    TVTopShelfItemCollection<TVTopShelfSectionedItem *> *section = [[TVTopShelfItemCollection alloc] initWithItems:items];
    section.title = @"Continue Watching";
    completionHandler([[TVTopShelfSectionedContent alloc] initWithSections:@[section]]);
}

@end
