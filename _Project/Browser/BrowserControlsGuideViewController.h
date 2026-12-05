#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, BrowserControlsGuideKind) {
    BrowserControlsGuideKindRemote,
    BrowserControlsGuideKindGamepad,
};

/// A full screen illustrated manual: a drawing of the Siri Remote or a gamepad with every
/// button labelled. Select, Menu or the "Got It" button closes it.
@interface BrowserControlsGuideViewController : UIViewController

- (instancetype)initWithKind:(BrowserControlsGuideKind)kind;

/// Runs once the guide has left the screen, however it was closed.
@property (nonatomic, copy, nullable) void (^dismissHandler)(void);

/// Gamepad when an extended gamepad is connected, otherwise the remote.
+ (BrowserControlsGuideKind)preferredKind;

/// YES on the first launch of each build, or when the app was last used more than 48 hours ago.
+ (BOOL)shouldShowOnLaunch;
/// Records "the app is in use now"; the 48 hour gap is measured from the last call.
+ (void)markAppActive;

/// YES once per build, the first time a gamepad connects.
+ (BOOL)shouldShowGamepadGuideOnConnect;
+ (void)markGamepadGuideShown;

@end

NS_ASSUME_NONNULL_END
