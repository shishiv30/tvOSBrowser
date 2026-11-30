#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BrowserPreferencesStore : NSObject

+ (NSString *)desktopUserAgent;
+ (NSString *)mobileUserAgent;

@property (nonatomic, copy) NSString *userAgent;
@property (nonatomic) BOOL mobileModeEnabled;
@property (nonatomic) BOOL topNavigationBarVisible;
@property (nonatomic) NSUInteger textFontSize;
@property (nonatomic) BOOL fullscreenVideoPlaybackEnabled;
@property (nonatomic) BOOL scalePagesToFit;
@property (nonatomic) BOOL dontShowHintsOnLaunch;
@property (nonatomic, copy) NSString *homePageURLString;

- (void)ensureUserAgentConsistency;

/// Sites that can be searched straight from the Quick Menu: an array of
/// `@{@"name": ..., @"template": ...}`; `{query}` in the template is replaced with the percent-encoded keyword.
@property (nonatomic, copy) NSArray<NSDictionary *> *searchTemplates;

/// One remembered search box per site (see `__tvb.describeSearchBox` in BrowserPageAgent.js).
+ (NSString *)searchBoxKeyForHost:(nullable NSString *)host;
- (nullable NSDictionary *)searchBoxDescriptorForHost:(nullable NSString *)host;
- (void)setSearchBoxDescriptor:(nullable NSDictionary *)descriptor forHost:(nullable NSString *)host;

@end

NS_ASSUME_NONNULL_END
