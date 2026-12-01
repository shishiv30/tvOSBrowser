#import "SceneDelegate.h"
#import "BrowserHandoff.h"

/// tvbrowser://continue?url=<play page>&position=<seconds>, opened from the Top Shelf. Kept in UserDefaults
/// until ViewController picks it up, so it also works when the app was not running.
static void BrowserStoreIncomingURL(NSURL *url) {
    if (![url.scheme.lowercaseString isEqualToString:@"tvbrowser"] || ![url.host.lowercaseString isEqualToString:@"continue"]) {
        return;
    }
    [[NSUserDefaults standardUserDefaults] setObject:url.absoluteString forKey:kBrowserPendingContinueKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:kBrowserPendingContinueNotification object:nil];
}

@implementation SceneDelegate

- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)URLContexts {
    for (UIOpenURLContext *context in URLContexts) {
        BrowserStoreIncomingURL(context.URL);
    }
}

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:[UIWindowScene class]]) {
        return;
    }

    for (UIOpenURLContext *context in connectionOptions.URLContexts) {
        BrowserStoreIncomingURL(context.URL);
    }

    UIWindowScene *windowScene = (UIWindowScene *)scene;
    if (windowScene.windows.count > 0) {
        self.window = windowScene.windows.firstObject;
        return;
    }

    UIStoryboard *storyboard = [UIStoryboard storyboardWithName:@"Main" bundle:nil];
    self.window = [[UIWindow alloc] initWithWindowScene:windowScene];
    self.window.rootViewController = [storyboard instantiateInitialViewController];
    [self.window makeKeyAndVisible];
}

@end
