#import "BrowserRemoteInputController.h"

#import <GameController/GameController.h>

/// Bounds of the screen the app is on, found through the connected scene (UIScreen.mainScreen is deprecated).
static CGRect BrowserScreenBounds(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            return ((UIWindowScene *)scene).screen.bounds;
        }
    }
    return CGRectMake(0.0, 0.0, 1920.0, 1080.0);
}


// Input trace: every direction-related event is appended to Library/Caches/input-trace.log so a
// runaway cursor on a real device can be diagnosed afterwards. Pull the file with
//   xcrun devicectl device copy from --device <name> --domain-type appDataContainer \
//       --domain-identifier com.conjeezou.tvbrowser --source Library/Caches/input-trace.log --destination <dir>
static unsigned long long const kBrowserInputTraceMaximumBytes = 2 * 1024 * 1024;
static CFTimeInterval const kBrowserInputTraceSnapshotInterval = 0.5;

static void BrowserInputTrace(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void BrowserInputTrace(NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);

    static dispatch_queue_t queue;
    static NSDateFormatter *formatter;
    static NSFileHandle *handle;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.conjeezou.tvbrowser.input-trace", DISPATCH_QUEUE_SERIAL);
        formatter = [NSDateFormatter new];
        formatter.dateFormat = @"HH:mm:ss.SSS";
    });
    NSDate *date = [NSDate date];
    dispatch_async(queue, ^{
        if (handle == nil) {
            NSString *directory = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
            NSString *path = [directory stringByAppendingPathComponent:@"input-trace.log"];
            NSFileManager *fileManager = [NSFileManager defaultManager];
            unsigned long long size = [[fileManager attributesOfItemAtPath:path error:nil] fileSize];
            if (size > kBrowserInputTraceMaximumBytes) {
                NSString *previousPath = [directory stringByAppendingPathComponent:@"input-trace.previous.log"];
                [fileManager removeItemAtPath:previousPath error:nil];
                [fileManager moveItemAtPath:path toPath:previousPath error:nil];
            }
            if (![fileManager fileExistsAtPath:path]) {
                [fileManager createFileAtPath:path contents:nil attributes:nil];
            }
            handle = [NSFileHandle fileHandleForWritingAtPath:path];
            [handle seekToEndOfFile];
            NSDateFormatter *dayFormatter = [NSDateFormatter new];
            dayFormatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
            NSString *header = [NSString stringWithFormat:@"\n==== launch %@ ====\n", [dayFormatter stringFromDate:date]];
            [handle writeData:[header dataUsingEncoding:NSUTF8StringEncoding]];
        }
        NSString *line = [NSString stringWithFormat:@"%@ %@\n", [formatter stringFromDate:date], message];
        @try {
            [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        } @catch (NSException *exception) {
            handle = nil;
        }
    });
}

extern CFTimeInterval BrowserLastMenuPressTimestamp;
extern BOOL (^BrowserMenuPressShouldIntercept)(void);
extern void (^BrowserMenuPressPerform)(void);
extern void (^BrowserMenuPressBegan)(void);
extern void (^BrowserPlayPausePressPerform)(UIPressPhase phase);

void BrowserInputTraceMessage(NSString *message) {
    BrowserInputTrace(@"%@", message);
}

static CGFloat const kBrowserCursorMinimumPointsPerSecond = 40.0;
static CGFloat const kBrowserCursorMaximumPointsPerSecond = 960.0;
static CFTimeInterval const kBrowserCursorAccelerationWindow = 1.4;

static CGFloat BrowserCursorPointsPerSecondForHoldDuration(CFTimeInterval holdDuration) {
    CGFloat elapsed = MIN(MAX(holdDuration, 0.0), kBrowserCursorAccelerationWindow);
    CGFloat curve = log1p(elapsed * 6.0) / log1p(kBrowserCursorAccelerationWindow * 6.0);
    return kBrowserCursorMinimumPointsPerSecond + (kBrowserCursorMaximumPointsPerSecond - kBrowserCursorMinimumPointsPerSecond) * curve;
}
static CFTimeInterval const kBrowserFocusRepeatInterval = 0.18;
static NSTimeInterval const kBrowserPageVideoSeekStep = 10.0;
static CFTimeInterval const kBrowserPageVideoSeekRepeatDelay = 0.5;
static CFTimeInterval const kBrowserPageVideoSeekRepeatInterval = 0.3;
static CFTimeInterval const kBrowserEdgeScrollFlushInterval = 1.0 / 30.0;
static CGFloat const kBrowserEdgeScrollMultiplier = 1.5;
static CGFloat const kBrowserTopBarActivationInset = 8.0;
// Game controllers are read directly (GameController), not through the arrow presses tvOS derives
// from them: a stick that does not return to centre keeps such a press down for ever.
// An arrow press counts as controller-made when the D-pad is held or the left stick is off centre.
static float const kBrowserGamepadPressAttributionThreshold = 0.05f;
// The arrow press and the controller reading for the same push arrive separately and in either
// order, so they are matched within this window instead of at one instant.
static CFTimeInterval const kBrowserGamepadPressAttributionWindow = 0.3;
// Left stick moves the cursor. Inside the dead zone nothing moves, which absorbs stick drift.
static float const kBrowserCursorStickDeadZone = 0.25f;
// Cursor speed for stick and D-pad: slow by default, a held trigger scales it up to the boost.
// (The shoulder buttons navigate back and forward.)
static CGFloat const kBrowserGamepadCursorPointsPerSecond = 320.0;
static CGFloat const kBrowserGamepadCursorTriggerBoost = 4.5;
// A stick pushed this far counts as a "press" for seeking in a full screen video and for the top bar.
static float const kBrowserStickDigitalThreshold = 0.7f;
/// Holding Play/Pause or Back / B (voice search) or Select (full screen video) this long acts instead of the
/// short press.
static CFTimeInterval const kBrowserHoldDuration = 0.6;
/// Swiping on the remote's touch surface scrolls the page: points of scroll per point of finger movement.
static CGFloat const kBrowserTouchScrollMultiplier = 2.6;
/// The finger must travel this far from where it came down before the page starts to scroll. Small movements
/// around the touch-down point (a resting or rolling thumb in the middle of the pad) never scroll. In root view
/// points on the 1920 x 1080 screen; a full swipe across the pad covers several hundred.
static CGFloat const kBrowserTouchDeadZone = 60.0;
/// A movement bigger than this in one event is a jump of the pad coordinate, not a finger, and is dropped.
static CGFloat const kBrowserTouchJump = 240.0;
/// A touch that starts within this long after an arrow key press or release is part of that click, not a swipe.
static CFTimeInterval const kBrowserTouchArrowLockout = 0.45;
/// A swipe has to leave the dead zone within this long of touching down; a finger that creeps there slowly is
/// resting or aiming for the pad edge, not scrolling.
static CFTimeInterval const kBrowserTouchSwipeWindow = 0.6;
/// Share of the collected touch scroll applied on each frame (the rest follows on the next frames).
static CGFloat const kBrowserTouchScrollFrameShare = 0.4;
/// After that, a movement smaller than this in one event is noise.
static CGFloat const kBrowserTouchNoiseFloor = 1.0;
/// Share of the previous smoothed movement kept in each new one (0 = raw, closer to 1 = smoother and slower).
static CGFloat const kBrowserTouchSmoothing = 0.25;
// Holding the − / Create / View button this long switches game mode; a shorter press is the menu key.
static CFTimeInterval const kBrowserGameModeHoldDuration = 0.7;
// Unchanged controller state is still re-sent this often, so a freshly loaded page or frame gets it.
static CFTimeInterval const kBrowserGamepadKeepAliveInterval = 1.0;

extern BOOL BrowserGameModeSwallowsRemotePresses;

typedef NS_ENUM(NSInteger, BrowserGamepadKind) {
    BrowserGamepadKindGeneric,
    BrowserGamepadKindNintendo,
    BrowserGamepadKindPlayStation,
    BrowserGamepadKindXbox,
};
// Right stick scrolls the page. The dead zone is wide on purpose so a drifting stick stays still.
static float const kBrowserScrollStickDeadZone = 0.3f;
static CGFloat const kBrowserScrollStickMaximumPointsPerSecond = 2600.0;

typedef NS_OPTIONS(NSUInteger, BrowserDirectionMask) {
    BrowserDirectionMaskUp = 1 << 0,
    BrowserDirectionMaskDown = 1 << 1,
    BrowserDirectionMaskLeft = 1 << 2,
    BrowserDirectionMaskRight = 1 << 3,
};

static UIImage *BrowserDefaultCursor(void) {
    static UIImage *image;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        image = [UIImage imageNamed:@"Cursor"];
    });
    return image;
}

static UIImage *BrowserPointerCursor(void) {
    static UIImage *image;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        image = [UIImage imageNamed:@"Pointer"];
    });
    return image;
}

static NSString *BrowserPressTypeString(UIPressType type) {
    switch (type) {
        case UIPressTypeMenu: return @"Menu";
        case UIPressTypePlayPause: return @"PlayPause";
        case UIPressTypeSelect: return @"Select";
        case UIPressTypeUpArrow: return @"Up";
        case UIPressTypeDownArrow: return @"Down";
        case UIPressTypeLeftArrow: return @"Left";
        case UIPressTypeRightArrow: return @"Right";
        default: return [NSString stringWithFormat:@"Type-%ld", (long)type];
    }
}

static NSString *BrowserPressPhaseString(UIPressPhase phase) {
    switch (phase) {
        case UIPressPhaseBegan: return @"Began";
        case UIPressPhaseChanged: return @"Changed";
        case UIPressPhaseStationary: return @"Stationary";
        case UIPressPhaseEnded: return @"Ended";
        case UIPressPhaseCancelled: return @"Cancelled";
        default: return [NSString stringWithFormat:@"Phase-%ld", (long)phase];
    }
}

@interface BrowserRemoteInputController ()

@property (nonatomic, weak) id<BrowserRemoteInputControllerHost> host;
@property (nonatomic, weak) UIView *rootView;
@property (nonatomic, readwrite) UIImageView *cursorView;
@property (nonatomic, readwrite) UIPanGestureRecognizer *manualScrollPanRecognizer;
@property (nonatomic, readwrite, getter=isCursorModeEnabled) BOOL cursorModeEnabled;
@property (nonatomic) CGPoint lastTouchLocation;
/// Touch scrolling: where the finger came down, whether it has left the dead zone, and the smoothed movement.
@property (nonatomic) CGPoint touchOrigin;
@property (nonatomic) BOOL touchScrollEngaged;
@property (nonatomic) CGPoint touchSmoothedDelta;
@property (nonatomic) BOOL touchIgnored;
/// When the remote's arrow keys were last pressed or released: the finger that clicks the pad edge also
/// drifts over the touch surface, and that must not scroll the page.
@property (nonatomic) CFTimeInterval lastRemoteArrowTimestamp;
@property (nonatomic) CFTimeInterval touchBeganTimestamp;
/// Touch scrolling is not applied the moment a touch event arrives (they come at uneven times and in steps of
/// a few points, which made the page shake) but collected here and let out once per frame.
@property (nonatomic) CGPoint touchPendingScroll;
@property (nonatomic, strong) CADisplayLink *touchScrollDisplayLink;
@property (nonatomic) CADisplayLink *manualScrollDisplayLink;
@property (nonatomic) CGPoint manualScrollVelocity;
@property (nonatomic) CFTimeInterval manualScrollLastTimestamp;
@property (nonatomic) CFTimeInterval manualScrollLastMovementTimestamp;
@property (nonatomic) CFTimeInterval lastDirectSelectPressTimestamp;
@property (nonatomic) CFTimeInterval lastFunctionKeyTimestamp;
@property (nonatomic) BOOL playPauseHoldFired;
/// Play/Pause is down and has not been decided yet: a release before the hold time is a short press.
@property (nonatomic) BOOL playPauseArmed;
@property (nonatomic, strong) NSTimer *playPauseHoldTimer;
/// Holding Select (confirm) puts the video under the pointer full screen instead of clicking.
@property (nonatomic, strong) NSTimer *selectHoldTimer;
@property (nonatomic) BOOL selectHoldFired;
@property (nonatomic) NSUInteger menuPressSerial;
@property (nonatomic) BOOL menuLongPressFired;
@property (nonatomic) CFTimeInterval lastGamepadFullscreenButtonTimestamp;
@property (nonatomic) BOOL gamepadFullscreenButtonDown;
@property (nonatomic) CGPoint pendingEdgeScroll;
@property (nonatomic) NSHashTable<UIPress *> *ignoredStickPresses;
// Arrow presses that currently hold a direction, mapped to the time they began. Kept strongly so
// their phase can be re-checked every frame even if the "ended" callback never reaches us.
@property (nonatomic) NSMapTable<UIPress *, NSNumber *> *activeArrowPresses;
@property (nonatomic) CFTimeInterval lastTraceSnapshotTimestamp;
@property (nonatomic) CFTimeInterval lastTouchTraceTimestamp;
// Last time a controller D-pad or left stick was seen away from rest (or returning to it).
@property (nonatomic) CFTimeInterval lastGamepadDirectionalActivityTimestamp;
@property (nonatomic) BOOL gamepadStickWasActive;
@property (nonatomic) BOOL gamepadRightStickWasActive;
@property (nonatomic) CADisplayLink *scrollStickDisplayLink;
@property (nonatomic) BrowserDirectionMask gamepadDpadDirections;
@property (nonatomic) CADisplayLink *gameModeDisplayLink;
@property (nonatomic, copy) NSString *lastGamepadScript;
@property (nonatomic, copy) NSString *lastGamepadButtons;
@property (nonatomic) NSMutableArray<NSNumber *> *gamepadDpadDownCounts;
@property (nonatomic) CFTimeInterval lastGamepadScriptTimestamp;
@property (nonatomic) NSUInteger optionsPressSerial;
@property (nonatomic) BOOL optionsLongPressFired;
@property (nonatomic) BrowserDirectionMask stickDigitalDirections;
@property (nonatomic) CFTimeInterval lastEdgeScrollFlushTimestamp;
@property (nonatomic) CADisplayLink *directionalDisplayLink;
@property (nonatomic) BrowserDirectionMask heldDirections;
@property (nonatomic) CFTimeInterval lastFocusStepTimestamp;
@property (nonatomic) CFTimeInterval cursorHoldStartTimestamp;
@property (nonatomic) CFTimeInterval lastHoverUpdateTimestamp;

@end

@implementation BrowserRemoteInputController

- (instancetype)initWithHost:(id<BrowserRemoteInputControllerHost>)host
                    rootView:(UIView *)rootView {
    self = [super init];
    if (self) {
        _host = host;
        _rootView = rootView;
        _lastTouchLocation = CGPointMake(-1, -1);
        _cursorModeEnabled = YES;
        _ignoredStickPresses = [NSHashTable weakObjectsHashTable];
        _gamepadDpadDownCounts = [@[@0, @0, @0, @0] mutableCopy];
        _activeArrowPresses = [NSMapTable mapTableWithKeyOptions:(NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality)
                                                    valueOptions:NSPointerFunctionsStrongMemory];

        _cursorView = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 64, 64)];
        _cursorView.center = CGPointMake(CGRectGetMidX(BrowserScreenBounds()), CGRectGetMidY(BrowserScreenBounds()));
        _cursorView.image = BrowserDefaultCursor();

        _manualScrollPanRecognizer = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleManualScrollPan:)];
        _manualScrollPanRecognizer.allowedTouchTypes = @[ @(UITouchTypeIndirect) ];
        _manualScrollPanRecognizer.cancelsTouchesInView = NO;
        _manualScrollPanRecognizer.enabled = NO;
        [rootView addGestureRecognizer:_manualScrollPanRecognizer];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(controllerDidConnect:)
                                                     name:GCControllerDidConnectNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(controllerDidDisconnect:)
                                                     name:GCControllerDidDisconnectNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(applicationWillResignActive:)
                                                     name:UIApplicationWillResignActiveNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(applicationDidBecomeActive:)
                                                     name:UIApplicationDidBecomeActiveNotification
                                                   object:nil];
        [self attachGamepadHandlers];
        __weak typeof(self) weakSelf = self;
        BrowserMenuPressShouldIntercept = ^BOOL {
            typeof(self) strongSelf = weakSelf;
            // Also while a menu is presented. Leaving Menu to the system dismisses that menu and
            // then treats the same press as leaving the app.
            return strongSelf != nil && !strongSelf.gameModeEnabled;
        };
        BrowserMenuPressBegan = ^{
            [weakSelf noteCancelPressBegan];
        };
        BrowserMenuPressPerform = ^{
            [weakSelf noteCancelPressEnded];
        };
        BrowserPlayPausePressPerform = ^(UIPressPhase phase) {
            [weakSelf handleInterceptedPlayPausePhase:phase];
        };
        BrowserInputTrace(@"init %@", [self traceState]);
    }
    return self;
}

#pragma mark - Input trace and self-healing

static NSString *BrowserDirectionMaskString(BrowserDirectionMask mask) {
    if (mask == 0) {
        return @"-";
    }
    NSMutableString *text = [NSMutableString string];
    if ((mask & BrowserDirectionMaskUp) != 0) { [text appendString:@"U"]; }
    if ((mask & BrowserDirectionMaskDown) != 0) { [text appendString:@"D"]; }
    if ((mask & BrowserDirectionMaskLeft) != 0) { [text appendString:@"L"]; }
    if ((mask & BrowserDirectionMaskRight) != 0) { [text appendString:@"R"]; }
    return text;
}

static BrowserDirectionMask BrowserDirectionMaskForDpad(GCControllerDirectionPad *dpad) {
    BrowserDirectionMask mask = 0;
    if (dpad.up.isPressed) { mask |= BrowserDirectionMaskUp; }
    if (dpad.down.isPressed) { mask |= BrowserDirectionMaskDown; }
    if (dpad.left.isPressed) { mask |= BrowserDirectionMaskLeft; }
    if (dpad.right.isPressed) { mask |= BrowserDirectionMaskRight; }
    return mask;
}

/// Everything that can move the cursor, in one line.
- (NSString *)traceState {
    NSMutableString *text = [NSMutableString string];
    [text appendFormat:@"held=%@ dpad=%@ stickDigital=%@ dirLink=%d stickLink=%d cursorMode=%d gameMode=%d allowed=%d cursor=(%.0f,%.0f)",
     BrowserDirectionMaskString(self.heldDirections),
     BrowserDirectionMaskString(self.gamepadDpadDirections),
     BrowserDirectionMaskString(self.stickDigitalDirections),
     self.directionalDisplayLink != nil,
     self.scrollStickDisplayLink != nil,
     self.cursorModeEnabled,
     self.gameModeEnabled,
     [self directionalInputAllowed],
     self.cursorView.center.x,
     self.cursorView.center.y];
    CFTimeInterval now = CACurrentMediaTime();
    [text appendString:@" presses=["];
    for (UIPress *press in self.activeArrowPresses.keyEnumerator.allObjects) {
        [text appendFormat:@"%p:%@/%@/%.1fs ", press, BrowserPressTypeString(press.type), BrowserPressPhaseString(press.phase),
         now - [self.activeArrowPresses objectForKey:press].doubleValue];
    }
    [text appendFormat:@"] ignored=%lu pads=[", (unsigned long)self.ignoredStickPresses.allObjects.count];
    for (GCController *controller in GCController.controllers) {
        GCExtendedGamepad *gamepad = controller.extendedGamepad;
        if (gamepad != nil) {
            [text appendFormat:@"{%@ L(%.3f,%.3f) R(%.3f,%.3f) dpad=%@ LT=%.2f RT=%.2f} ",
             controller.vendorName ?: @"?",
             gamepad.leftThumbstick.xAxis.value, gamepad.leftThumbstick.yAxis.value,
             gamepad.rightThumbstick.xAxis.value, gamepad.rightThumbstick.yAxis.value,
             BrowserDirectionMaskString(BrowserDirectionMaskForDpad(gamepad.dpad)),
             gamepad.leftTrigger.value, gamepad.rightTrigger.value];
        } else if (controller.microGamepad != nil) {
            GCControllerDirectionPad *dpad = controller.microGamepad.dpad;
            [text appendFormat:@"{micro %@ dpad(%.3f,%.3f)} ", controller.vendorName ?: @"?", dpad.xAxis.value, dpad.yAxis.value];
        }
    }
    [text appendString:@"]"];
    return text;
}

/// While something keeps moving the cursor, record the full state twice a second.
- (void)traceSnapshotIfDue:(NSString *)source {
    CFTimeInterval now = CACurrentMediaTime();
    if ((now - self.lastTraceSnapshotTimestamp) < kBrowserInputTraceSnapshotInterval) {
        return;
    }
    self.lastTraceSnapshotTimestamp = now;
    BrowserInputTrace(@"snapshot(%@) %@", source, [self traceState]);
}

- (BrowserDirectionMask)liveGamepadDpadDirections {
    BrowserDirectionMask mask = 0;
    for (GCController *controller in GCController.controllers) {
        GCExtendedGamepad *gamepad = controller.extendedGamepad;
        if (gamepad != nil) {
            mask |= BrowserDirectionMaskForDpad(gamepad.dpad);
        }
    }
    return mask;
}

/// A held direction must still be backed by a live source: an arrow press that has not ended, or a
/// controller D-pad that reads as pressed right now. Anything else is a lost "release" and is
/// dropped here, so a missed callback can never keep the cursor moving.
- (void)reconcileHeldDirections {
    BrowserDirectionMask expected = 0;
    for (UIPress *press in self.activeArrowPresses.keyEnumerator.allObjects) {
        if (press.phase == UIPressPhaseEnded || press.phase == UIPressPhaseCancelled) {
            BrowserInputTrace(@"HEAL press %p %@ is %@ but no callback released it", press,
                              BrowserPressTypeString(press.type), BrowserPressPhaseString(press.phase));
            [self.activeArrowPresses removeObjectForKey:press];
            continue;
        }
        expected |= [self directionMaskForPressType:press.type];
    }

    BrowserDirectionMask liveDpad = self.gameModeEnabled ? 0 : [self liveGamepadDpadDirections];
    if (liveDpad != self.gamepadDpadDirections) {
        BrowserInputTrace(@"HEAL dpad tracked=%@ live=%@", BrowserDirectionMaskString(self.gamepadDpadDirections),
                          BrowserDirectionMaskString(liveDpad));
        [self gamepadDpadDidChangeToDirections:liveDpad];
    }
    expected |= self.gamepadDpadDirections;

    BrowserDirectionMask stale = self.heldDirections & ~expected;
    if (stale != 0) {
        BrowserInputTrace(@"HEAL held=%@ has no source for %@ | %@", BrowserDirectionMaskString(self.heldDirections),
                          BrowserDirectionMaskString(stale), [self traceState]);
        for (NSNumber *value in @[@(BrowserDirectionMaskUp), @(BrowserDirectionMaskDown), @(BrowserDirectionMaskLeft), @(BrowserDirectionMaskRight)]) {
            if ((stale & value.unsignedIntegerValue) != 0) {
                [self endDirection:value.unsignedIntegerValue];
            }
        }
    }
}

- (void)resetHeldInputWithReason:(NSString *)reason {
    BrowserInputTrace(@"reset(%@) %@", reason, [self traceState]);
    self.heldDirections = 0;
    self.gamepadDpadDirections = 0;
    self.stickDigitalDirections = 0;
    [self.activeArrowPresses removeAllObjects];
    [self.ignoredStickPresses removeAllObjects];
    [self stopDirectionalDisplayLinkIfIdle];
}

- (void)applicationWillResignActive:(NSNotification *)notification {
    (void)notification;
    [self resetHeldInputWithReason:@"resignActive"];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    (void)notification;
    [self attachGamepadHandlers];
    BrowserInputTrace(@"becomeActive %@", [self traceState]);
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self.directionalDisplayLink invalidate];
    [self.manualScrollDisplayLink invalidate];
    [self.scrollStickDisplayLink invalidate];
    [self.gameModeDisplayLink invalidate];
    BrowserGameModeSwallowsRemotePresses = NO;
    BrowserMenuPressShouldIntercept = nil;
    BrowserMenuPressPerform = nil;
    BrowserMenuPressBegan = nil;
    BrowserPlayPausePressPerform = nil;
}

- (BOOL)directionalInputAllowed {
    if ([self.host browserRemoteInputControllerTopBarFocusActive]) {
        return NO;
    }
    if ([self.host browserRemoteInputControllerPresentedViewController] != nil) {
        return NO;
    }
    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        return NO;
    }
    return YES;
}

- (CGRect)cursorTravelBounds {
    UIView *limitView = self.rootView;
    CGRect bounds = limitView != nil ? limitView.bounds : CGRectZero;
    if (CGRectIsEmpty(bounds)) {
        bounds = BrowserScreenBounds();
    }
    return bounds;
}

- (void)refreshCursorHoverImage {
    CFTimeInterval now = CACurrentMediaTime();
    if ((now - self.lastHoverUpdateTimestamp) < 0.08) {
        return;
    }
    self.lastHoverUpdateTimestamp = now;
    self.cursorView.image = BrowserDefaultCursor();
    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        if ([self.host browserRemoteInputControllerTabOverviewContainsPoint:self.cursorView.frame.origin]) {
            self.cursorView.image = BrowserPointerCursor();
        }
        return;
    }
    if (!self.cursorModeEnabled) {
        return;
    }
    NSString *containsLink = [self.host browserRemoteInputControllerHoverStateAtCursorPoint:self.cursorView.frame.origin];
    if ([containsLink isEqualToString:@"true"]) {
        self.cursorView.image = BrowserPointerCursor();
    }
}

- (void)moveCursorByDelta:(CGPoint)delta {
    if (delta.x == 0.0 && delta.y == 0.0) {
        return;
    }

    CGRect travelBounds = [self cursorTravelBounds];
    CGRect rect = self.cursorView.frame;
    CGFloat maxX = MAX(0.0, CGRectGetWidth(travelBounds) - 1.0);
    CGFloat maxY = MAX(0.0, CGRectGetHeight(travelBounds) - 1.0);
    CGPoint wanted = CGPointMake(rect.origin.x + delta.x, rect.origin.y + delta.y);
    rect.origin.x = MIN(MAX(wanted.x, 0.0), maxX);
    rect.origin.y = MIN(MAX(wanted.y, 0.0), maxY);
    self.cursorView.frame = rect;
    // Whatever the cursor could not travel because it hit a screen edge scrolls the page instead.
    [self queueEdgeScrollByDelta:CGPointMake(wanted.x - rect.origin.x, wanted.y - rect.origin.y)];
    [self refreshCursorHoverImage];
}

- (void)queueEdgeScrollByDelta:(CGPoint)delta {
    if (delta.x == 0.0 && delta.y == 0.0) {
        return;
    }
    if (!self.cursorModeEnabled || [self.host browserRemoteInputControllerTabOverviewVisible]) {
        return;
    }
    [self queuePageScrollByDelta:CGPointMake(delta.x * kBrowserEdgeScrollMultiplier, delta.y * kBrowserEdgeScrollMultiplier)];
}

// Batches scroll requests so the page gets at most one script call per flush interval.
- (void)addTouchScroll:(CGPoint)delta {
    self.touchPendingScroll = CGPointMake(self.touchPendingScroll.x + delta.x, self.touchPendingScroll.y + delta.y);
    if (self.touchScrollDisplayLink == nil) {
        self.touchScrollDisplayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(handleTouchScrollDisplayLink:)];
        [self.touchScrollDisplayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
}

- (void)handleTouchScrollDisplayLink:(CADisplayLink *)displayLink {
    CGPoint pending = self.touchPendingScroll;
    if (fabs(pending.x) < 0.5 && fabs(pending.y) < 0.5) {
        self.touchPendingScroll = CGPointZero;
        [displayLink invalidate];
        self.touchScrollDisplayLink = nil;
        return;
    }
    CGPoint step = CGPointMake(pending.x * kBrowserTouchScrollFrameShare, pending.y * kBrowserTouchScrollFrameShare);
    self.touchPendingScroll = CGPointMake(pending.x - step.x, pending.y - step.y);
    if (![self.host browserRemoteInputControllerPageVideoActive]) {
        [self queuePageScrollByDelta:step];
    }
}

- (void)queuePageScrollByDelta:(CGPoint)delta {
    self.pendingEdgeScroll = CGPointMake(self.pendingEdgeScroll.x + delta.x, self.pendingEdgeScroll.y + delta.y);
    CFTimeInterval now = CACurrentMediaTime();
    if ((now - self.lastEdgeScrollFlushTimestamp) < kBrowserEdgeScrollFlushInterval) {
        return;
    }
    self.lastEdgeScrollFlushTimestamp = now;
    CGPoint scroll = self.pendingEdgeScroll;
    self.pendingEdgeScroll = CGPointZero;
    [self.host browserRemoteInputControllerScrollPageByDelta:scroll];
}

- (BrowserDirectionMask)directionMaskForPressType:(UIPressType)type {
    switch (type) {
        case UIPressTypeUpArrow: return BrowserDirectionMaskUp;
        case UIPressTypeDownArrow: return BrowserDirectionMaskDown;
        case UIPressTypeLeftArrow: return BrowserDirectionMaskLeft;
        case UIPressTypeRightArrow: return BrowserDirectionMaskRight;
        default: return 0;
    }
}

- (NSString *)focusDirectionNameForMask:(BrowserDirectionMask)mask {
    if ((mask & BrowserDirectionMaskUp) != 0) {
        return @"up";
    }
    if ((mask & BrowserDirectionMaskDown) != 0) {
        return @"down";
    }
    if ((mask & BrowserDirectionMaskLeft) != 0) {
        return @"left";
    }
    if ((mask & BrowserDirectionMaskRight) != 0) {
        return @"right";
    }
    return nil;
}

- (CGPoint)cursorDeltaForDirectionMask:(BrowserDirectionMask)mask speed:(CGFloat)speed {
    CGFloat x = 0.0;
    CGFloat y = 0.0;
    if ((mask & BrowserDirectionMaskLeft) != 0) {
        x -= speed;
    }
    if ((mask & BrowserDirectionMaskRight) != 0) {
        x += speed;
    }
    if ((mask & BrowserDirectionMaskUp) != 0) {
        y -= speed;
    }
    if ((mask & BrowserDirectionMaskDown) != 0) {
        y += speed;
    }
    return CGPointMake(x, y);
}

- (void)stepFocusInDirectionMask:(BrowserDirectionMask)mask {
    NSString *direction = [self focusDirectionNameForMask:mask];
    if (direction.length == 0) {
        return;
    }
    [self.host browserRemoteInputControllerMoveFocusInDirection:direction];
}

- (BOOL)cursorIsAtTopEdge {
    return CGRectGetMinY(self.cursorView.frame) <= kBrowserTopBarActivationInset;
}

- (void)ensureDirectionalDisplayLink {
    if (self.directionalDisplayLink != nil) {
        return;
    }
    self.directionalDisplayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(handleDirectionalDisplayLink:)];
    [self.directionalDisplayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)stopDirectionalDisplayLinkIfIdle {
    if (self.heldDirections != 0) {
        return;
    }
    [self.directionalDisplayLink invalidate];
    self.directionalDisplayLink = nil;
}

// tvOS already turns a game controller into presses: D-pad -> arrows, A -> Select (confirm),
// B -> Menu (cancel), X -> Play/Pause (function key). Those arrive through pressesBegan/Ended like
// the Siri Remote, so only the buttons the system leaves unmapped need handlers here.
- (void)handleFunctionKey {
    if ([self.host browserRemoteInputControllerPageVideoActive]) {
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    if (self.gamepadFullscreenButtonDown || (now - self.lastGamepadFullscreenButtonTimestamp) < 0.4) {
        // The system's Play/Pause press for the full screen button, not a request for the Quick Menu.
        BrowserInputTrace(@"function key: ignored (full screen button)");
        return;
    }
    if ((now - self.lastFunctionKeyTimestamp) < 0.3) {
        BrowserInputTrace(@"function key: ignored (repeat within 0.3s)");
        return;
    }
    self.lastFunctionKeyTimestamp = now;
    if (self.gameModeEnabled) {
        BrowserInputTrace(@"function key: ignored (game mode)");
        return;
    }

    UIViewController *presentedViewController = [self.host browserRemoteInputControllerPresentedViewController];
    if (presentedViewController != nil && ![presentedViewController isKindOfClass:[UIAlertController class]]) {
        BrowserInputTrace(@"function key: ignored (presented %@)", NSStringFromClass([presentedViewController class]));
        return;
    }
    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        BrowserInputTrace(@"function key: ignored (tab overview)");
        return;
    }
    BrowserInputTrace(@"function key: opening Quick Menu (presented=%@)", NSStringFromClass([presentedViewController class]) ?: @"-");
    if ([self.host browserRemoteInputControllerTopBarFocusActive]) {
        [self.host browserRemoteInputControllerDeactivateTopBarFocus];
    }
    [self.host browserRemoteInputControllerHandlePlayPausePress];
}

- (void)attachGamepadHandlers {
    for (GCController *controller in GCController.controllers) {
        GCExtendedGamepad *gamepad = controller.extendedGamepad;
        if (gamepad == nil) {
            continue;
        }
        __weak typeof(self) weakSelf = self;
        gamepad.leftThumbstick.valueChangedHandler = ^(GCControllerDirectionPad *directionPad, float xValue, float yValue) {
            (void)directionPad;
            [weakSelf gamepadLeftStickDidChangeToMagnitude:hypotf(xValue, yValue)];
            if (hypotf(xValue, yValue) > kBrowserCursorStickDeadZone) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [weakSelf ensureScrollStickDisplayLink];
                });
            }
        };
        gamepad.dpad.valueChangedHandler = ^(GCControllerDirectionPad *directionPad, float xValue, float yValue) {
            BrowserDirectionMask mask = BrowserDirectionMaskForDpad(directionPad);
            BrowserInputTrace(@"dpad handler -> %@ (%.2f,%.2f)", BrowserDirectionMaskString(mask), xValue, yValue);
            [weakSelf noteGamepadDirectionalActivity];
            [weakSelf gamepadDpadDidReportDirections:mask];
            // Handlers already run on the main queue; calling straight through keeps down/up in order.
            [weakSelf gamepadDpadDidChangeToDirections:mask];
        };
        gamepad.rightThumbstick.valueChangedHandler = ^(GCControllerDirectionPad *directionPad, float xValue, float yValue) {
            (void)directionPad;
            [weakSelf gamepadRightStickDidChangeToMagnitude:hypotf(xValue, yValue)];
            if (fabsf(xValue) > kBrowserScrollStickDeadZone || fabsf(yValue) > kBrowserScrollStickDeadZone) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [weakSelf ensureScrollStickDisplayLink];
                });
            }
        };
        GCControllerButtonValueChangedHandler functionHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
            (void)button;
            (void)value;
            if (!pressed) {
                return;
            }
            [weakSelf handleFunctionKey];
        };
        // Game mode: every button transition goes to the page the moment it happens. Polling alone
        // (once per frame) could miss a tap that starts and ends between two frames.
        gamepad.valueChangedHandler = ^(GCExtendedGamepad *changedGamepad, GCControllerElement *element) {
            [weakSelf.host browserRemoteInputControllerSyncGamepadUIKitInput];
            // Some controllers (Switch Pro / Joy-Con) do not always call the shoulder buttons' own
            // handlers; read the shoulders here too. gamepadShoulderForward ignores repeats.
            if (element == changedGamepad.leftShoulder) {
                [weakSelf gamepadShoulderForward:NO pressed:changedGamepad.leftShoulder.isPressed];
            } else if (element == changedGamepad.rightShoulder) {
                [weakSelf gamepadShoulderForward:YES pressed:changedGamepad.rightShoulder.isPressed];
            }
            [weakSelf sendGamepadStateOnlyIfButtonsChanged:YES];
        };
        // Confirm normally arrives as the Select press tvOS derives from this button. That press is
        // not always delivered, so the button itself is watched as well; whichever comes first clicks.
        gamepad.buttonA.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
            (void)button;
            (void)value;
            [weakSelf gamepadConfirmButtonDidChange:pressed];
        };
        // L1 / L / LB goes back, R1 / R / RB goes forward.
        gamepad.leftShoulder.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
            (void)button;
            (void)value;
            [weakSelf gamepadShoulderForward:NO pressed:pressed];
        };
        gamepad.leftTrigger.pressedChangedHandler = nil;
        gamepad.rightShoulder.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
            (void)button;
            (void)value;
            [weakSelf gamepadShoulderForward:YES pressed:pressed];
        };
        // Cancel: same fallback as confirm, for the Menu press tvOS derives from this button.
        gamepad.buttonB.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
            (void)button;
            (void)value;
            [weakSelf gamepadCancelButtonDidChange:pressed];
        };
        // The left face button (Switch Y, PS5 square, Xbox X) plays the video under the pointer full screen.
        // tvOS also derives a Play/Pause press from it; handleFunctionKey ignores that one.
        GCControllerButtonInput *fullscreenButton = [self kindOfController:controller] == BrowserGamepadKindNintendo ? gamepad.buttonY : gamepad.buttonX;
        fullscreenButton.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
            (void)button;
            (void)value;
            [weakSelf gamepadFullscreenButtonDidChange:pressed];
        };
        if (fullscreenButton == gamepad.buttonX) {
            gamepad.buttonY.pressedChangedHandler = functionHandler;
        } else {
            gamepad.buttonX.pressedChangedHandler = functionHandler;
        }
        // − / Create / View: a short press is the menu key (on release), a long press toggles game mode.
        // Holding this button is also the system screen recording gesture; turn that off so the hold
        // only reaches the app.
        if (@available(tvOS 14.0, *)) {
            gamepad.buttonOptions.preferredSystemGestureState = GCSystemGestureStateDisabled;
        }
        // R3 (press the right stick): voice search of the default site.
        gamepad.rightThumbstickButton.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
            (void)button;
            (void)value;
            if (pressed && !weakSelf.gameModeEnabled) {
                BrowserInputTrace(@"gamepad R3: voice search");
                [weakSelf.host browserRemoteInputControllerOpenVoiceSearch];
            }
        };
        gamepad.buttonOptions.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
            (void)button;
            (void)value;
            [weakSelf optionsButtonDidChange:pressed];
        };
    }
}

#pragma mark - Game controller: D-pad, sticks, triggers

/// YES when tvOS derived this arrow press from a game controller. Such presses are dropped because
/// the same input is already handled from the controller state below.
- (BOOL)arrowPressIsFromGamepad {
    for (GCController *controller in GCController.controllers) {
        GCExtendedGamepad *gamepad = controller.extendedGamepad;
        if (gamepad == nil) {
            continue;
        }
        GCControllerDirectionPad *dpad = gamepad.dpad;
        if (dpad.up.isPressed || dpad.down.isPressed || dpad.left.isPressed || dpad.right.isPressed) {
            return YES;
        }
        if (hypotf(gamepad.leftThumbstick.xAxis.value, gamepad.leftThumbstick.yAxis.value) > kBrowserGamepadPressAttributionThreshold) {
            return YES;
        }
        // tvOS may turn the right stick into arrow presses as well; it only ever scrolls here.
        if (hypotf(gamepad.rightThumbstick.xAxis.value, gamepad.rightThumbstick.yAxis.value) > kBrowserGamepadPressAttributionThreshold) {
            return YES;
        }
    }
    // A quick flick may already read as centred again by the time its arrow press is delivered.
    return (CACurrentMediaTime() - self.lastGamepadDirectionalActivityTimestamp) < kBrowserGamepadPressAttributionWindow;
}

- (void)gamepadLeftStickDidChangeToMagnitude:(float)magnitude {
    BOOL active = magnitude > kBrowserGamepadPressAttributionThreshold;
    if (active || self.gamepadStickWasActive) {
        [self noteGamepadDirectionalActivity];
    }
    self.gamepadStickWasActive = active;
}

- (void)gamepadRightStickDidChangeToMagnitude:(float)magnitude {
    BOOL active = magnitude > kBrowserGamepadPressAttributionThreshold;
    if (active || self.gamepadRightStickWasActive) {
        [self noteGamepadDirectionalActivity];
    }
    self.gamepadRightStickWasActive = active;
}

/// The controller moved. An arrow press that began a moment ago and was taken for a remote press
/// was really made by this controller: hand it back, the controller state drives the cursor.
- (void)noteGamepadDirectionalActivity {
    CFTimeInterval now = CACurrentMediaTime();
    self.lastGamepadDirectionalActivityTimestamp = now;
    for (UIPress *press in self.activeArrowPresses.keyEnumerator.allObjects) {
        CFTimeInterval age = now - [self.activeArrowPresses objectForKey:press].doubleValue;
        if (age >= kBrowserGamepadPressAttributionWindow) {
            continue;
        }
        BrowserInputTrace(@"RECLASSIFY press %p %@ began %.3fs before controller activity", press,
                          BrowserPressTypeString(press.type), age);
        [self.activeArrowPresses removeObjectForKey:press];
        [self.ignoredStickPresses addObject:press];
        [self endDirection:[self directionMaskForPressType:press.type]];
    }
}

/// 1 with no trigger held, up to kBrowserGamepadCursorTriggerBoost with a trigger fully down.
- (CGFloat)gamepadCursorSpeedMultiplier {
    float trigger = 0.0f;
    for (GCController *controller in GCController.controllers) {
        GCExtendedGamepad *gamepad = controller.extendedGamepad;
        if (gamepad == nil) {
            continue;
        }
        trigger = MAX(trigger, MAX(gamepad.leftTrigger.value, gamepad.rightTrigger.value));
        if (gamepad.leftTrigger.isPressed || gamepad.rightTrigger.isPressed) {
            trigger = MAX(trigger, 1.0f);
        }
    }
    return 1.0 + (kBrowserGamepadCursorTriggerBoost - 1.0) * MIN(trigger, 1.0f);
}

/// Counts D-pad presses as GameController reports them, for the gamepad test page.
- (void)gamepadDpadDidReportDirections:(BrowserDirectionMask)directions {
    static BrowserDirectionMask previous = 0;
    NSArray<NSNumber *> *order = @[@(BrowserDirectionMaskUp), @(BrowserDirectionMaskDown), @(BrowserDirectionMaskLeft), @(BrowserDirectionMaskRight)];
    for (NSUInteger index = 0; index < order.count; index++) {
        BrowserDirectionMask direction = order[index].unsignedIntegerValue;
        if ((directions & direction) != 0 && (previous & direction) == 0) {
            self.gamepadDpadDownCounts[index] = @(self.gamepadDpadDownCounts[index].unsignedIntegerValue + 1);
        }
    }
    previous = directions;
}

- (void)gamepadDpadDidChangeToDirections:(BrowserDirectionMask)directions {
    if (self.gameModeEnabled) {
        directions = 0;
    }
    BrowserDirectionMask previous = self.gamepadDpadDirections;
    self.gamepadDpadDirections = directions;
    for (NSNumber *value in @[@(BrowserDirectionMaskUp), @(BrowserDirectionMaskDown), @(BrowserDirectionMaskLeft), @(BrowserDirectionMaskRight)]) {
        BrowserDirectionMask direction = value.unsignedIntegerValue;
        BOOL wasDown = (previous & direction) != 0;
        BOOL isDown = (directions & direction) != 0;
        if (isDown && !wasDown) {
            if ([self directionalInputAllowed]) {
                [self beginDirection:direction];
            }
        } else if (!isDown && wasDown) {
            [self endDirection:direction];
        }
    }
}

- (void)ensureScrollStickDisplayLink {
    if (self.scrollStickDisplayLink != nil) {
        return;
    }
    BrowserInputTrace(@"stick link start %@", [self traceState]);
    self.scrollStickDisplayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(handleScrollStickDisplayLink:)];
    [self.scrollStickDisplayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

static CGFloat BrowserScrollStickSpeed(float value) {
    float magnitude = fabsf(value);
    if (magnitude <= kBrowserScrollStickDeadZone) {
        return 0.0;
    }
    CGFloat amount = (magnitude - kBrowserScrollStickDeadZone) / (1.0f - kBrowserScrollStickDeadZone);
    return (value > 0 ? 1.0 : -1.0) * amount * amount * kBrowserScrollStickMaximumPointsPerSecond;
}

/// Runs while either stick is off centre: left stick moves the cursor, right stick scrolls the page.
- (void)handleScrollStickDisplayLink:(CADisplayLink *)displayLink {
    CFTimeInterval deltaTime = displayLink.duration;
    if (deltaTime <= 0.0 || deltaTime > 0.1) {
        deltaTime = 1.0 / 60.0;
    }
    CGPoint scrollSpeed = CGPointZero;
    CGPoint cursorStick = CGPointZero;
    for (GCController *controller in GCController.controllers) {
        GCExtendedGamepad *gamepad = controller.extendedGamepad;
        if (gamepad == nil) {
            continue;
        }
        if (scrollSpeed.x == 0.0 && scrollSpeed.y == 0.0) {
            scrollSpeed = CGPointMake(BrowserScrollStickSpeed(gamepad.rightThumbstick.xAxis.value),
                                      -BrowserScrollStickSpeed(gamepad.rightThumbstick.yAxis.value));
        }
        float x = gamepad.leftThumbstick.xAxis.value;
        float y = gamepad.leftThumbstick.yAxis.value;
        float magnitude = hypotf(x, y);
        if (cursorStick.x == 0.0 && cursorStick.y == 0.0 && magnitude > kBrowserCursorStickDeadZone) {
            // Rescale so movement starts from zero at the edge of the dead zone.
            float amount = MIN((magnitude - kBrowserCursorStickDeadZone) / (1.0f - kBrowserCursorStickDeadZone), 1.0f);
            cursorStick = CGPointMake(x / magnitude * amount, -y / magnitude * amount);
        }
    }
    // One axis at a time: a push that is mostly vertical must not drag a sideways list along.
    if (fabs(scrollSpeed.x) < fabs(scrollSpeed.y) * 0.6) {
        scrollSpeed.x = 0.0;
    } else if (fabs(scrollSpeed.y) < fabs(scrollSpeed.x) * 0.6) {
        scrollSpeed.y = 0.0;
    }
    BOOL scrolling = scrollSpeed.x != 0.0 || scrollSpeed.y != 0.0;
    BOOL moving = cursorStick.x != 0.0 || cursorStick.y != 0.0;
    if ((!scrolling && !moving) || self.gameModeEnabled) {
        BrowserInputTrace(@"stick link stop %@", [self traceState]);
        self.stickDigitalDirections = 0;
        [self.scrollStickDisplayLink invalidate];
        self.scrollStickDisplayLink = nil;
        return;
    }
    [self reconcileHeldDirections];
    [self traceSnapshotIfDue:@"stick"];
    if (![self directionalInputAllowed]) {
        self.stickDigitalDirections = 0;
        return;
    }
    if (scrolling) {
        [self queuePageScrollByDelta:CGPointMake(scrollSpeed.x * deltaTime, scrollSpeed.y * deltaTime)];
    }

    // A firm push also works as a one-shot "press": seek in a full screen video, open the top bar.
    BrowserDirectionMask digital = 0;
    if (cursorStick.x <= -kBrowserStickDigitalThreshold) { digital |= BrowserDirectionMaskLeft; }
    if (cursorStick.x >= kBrowserStickDigitalThreshold) { digital |= BrowserDirectionMaskRight; }
    if (cursorStick.y <= -kBrowserStickDigitalThreshold) { digital |= BrowserDirectionMaskUp; }
    if (cursorStick.y >= kBrowserStickDigitalThreshold) { digital |= BrowserDirectionMaskDown; }
    BrowserDirectionMask newlyPushed = digital & ~self.stickDigitalDirections;
    self.stickDigitalDirections = digital;

    if ([self.host browserRemoteInputControllerPageVideoActive]) {
        [self seekPageVideoForDirectionMask:newlyPushed];
        return;
    }
    if (!moving || !self.cursorModeEnabled) {
        return;
    }
    if ((newlyPushed & BrowserDirectionMaskUp) != 0 && [self shouldActivateTopBarForUpPress]) {
        [self.host browserRemoteInputControllerActivateTopBarFocus];
        return;
    }
    CGFloat speed = kBrowserGamepadCursorPointsPerSecond * [self gamepadCursorSpeedMultiplier] * deltaTime;
    [self moveCursorByDelta:CGPointMake(cursorStick.x * speed, cursorStick.y * speed)];
}

- (BOOL)shouldActivateTopBarForUpPress {
    UIScrollView *scrollView = [self.host browserRemoteInputControllerActiveScrollView];
    BOOL pageIsScrolledDown = scrollView != nil && scrollView.contentOffset.y > 1.0;
    return self.cursorModeEnabled && [self cursorIsAtTopEdge] && !pageIsScrolledDown &&
        [self.host browserRemoteInputControllerCanActivateTopBarFocus];
}

#pragma mark - Game mode

- (GCController *)primaryGameController {
    for (GCController *controller in GCController.controllers) {
        if (controller.extendedGamepad != nil) {
            return controller;
        }
    }
    return nil;
}

- (BrowserGamepadKind)kindOfController:(GCController *)controller {
    NSString *description = [[NSString stringWithFormat:@"%@ %@", controller.productCategory ?: @"", controller.vendorName ?: @""] lowercaseString];
    GCExtendedGamepad *gamepad = controller.extendedGamepad;
    if ([gamepad isKindOfClass:NSClassFromString(@"GCDualSenseGamepad")] ||
        [gamepad isKindOfClass:NSClassFromString(@"GCDualShockGamepad")] ||
        [description containsString:@"dualsense"] || [description containsString:@"dualshock"] ||
        [description containsString:@"playstation"]) {
        return BrowserGamepadKindPlayStation;
    }
    if ([gamepad isKindOfClass:NSClassFromString(@"GCXboxGamepad")] || [description containsString:@"xbox"]) {
        return BrowserGamepadKindXbox;
    }
    if ([description containsString:@"switch"] || [description containsString:@"nintendo"] ||
        [description containsString:@"joy-con"] || [description containsString:@"pro controller"]) {
        return BrowserGamepadKindNintendo;
    }
    return BrowserGamepadKindGeneric;
}

- (BOOL)gameModeAvailable {
    return [self primaryGameController] != nil;
}

- (NSString *)gameModeToggleButtonName {
    switch ([self kindOfController:[self primaryGameController]]) {
        case BrowserGamepadKindNintendo: return @"−";
        case BrowserGamepadKindPlayStation: return @"Create";
        case BrowserGamepadKindXbox: return @"View";
        default: return @"Options";
    }
}

- (void)optionsButtonDidChange:(BOOL)pressed {
    if (pressed) {
        self.optionsLongPressFired = NO;
        NSUInteger serial = ++self.optionsPressSerial;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kBrowserGameModeHoldDuration * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (strongSelf == nil || strongSelf.optionsPressSerial != serial) {
                return;
            }
            strongSelf.optionsLongPressFired = YES;
            strongSelf.gameModeEnabled = !strongSelf.gameModeEnabled;
        });
        return;
    }
    self.optionsPressSerial += 1;
    if (!self.optionsLongPressFired) {
        [self handleFunctionKey];
    }
}

- (void)setGameModeEnabled:(BOOL)gameModeEnabled {
    if (gameModeEnabled && ![self gameModeAvailable]) {
        gameModeEnabled = NO;
    }
    if (_gameModeEnabled == gameModeEnabled) {
        return;
    }
    NSString *toggleButtonName = self.gameModeToggleButtonName;
    _gameModeEnabled = gameModeEnabled;
    BrowserGameModeSwallowsRemotePresses = gameModeEnabled;

    // Whatever the controller was doing to the browser stops here.
    self.heldDirections = 0;
    self.gamepadDpadDirections = 0;
    self.stickDigitalDirections = 0;
    [self.ignoredStickPresses removeAllObjects];
    [self.activeArrowPresses removeAllObjects];
    [self stopDirectionalDisplayLinkIfIdle];
    BrowserInputTrace(@"game mode -> %d", gameModeEnabled);

    [self.gameModeDisplayLink invalidate];
    self.gameModeDisplayLink = nil;
    self.lastGamepadScript = nil;
    self.lastGamepadButtons = nil;
    if (gameModeEnabled) {
        self.gameModeDisplayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(handleGameModeDisplayLink:)];
        [self.gameModeDisplayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    } else {
        [self.host browserRemoteInputControllerEvaluateGamepadScript:@"window.__tvb&&window.__tvb.pad&&window.__tvb.pad(null);"];
    }
    [self refreshInteractionState];
    [self.host browserRemoteInputControllerGameModeDidChange:gameModeEnabled toggleButtonName:toggleButtonName];
}

static NSString *BrowserGamepadNumber(float value) {
    if (value == 0.0f) { return @"0"; }
    if (value == 1.0f) { return @"1"; }
    return [NSString stringWithFormat:@"%.3f", value];
}

/// The controller as a W3C "standard" gamepad: 17 buttons by position, 4 axes with down/right positive.
- (NSString *)gamepadScriptForController:(GCController *)controller buttons:(NSString **)buttonsOut {
    GCExtendedGamepad *gamepad = controller.extendedGamepad;
    BrowserGamepadKind kind = [self kindOfController:controller];

    // GameController names face buttons by label, the web by position. Nintendo prints A on the
    // right and B at the bottom (X top, Y left), the reverse of Xbox, so they are crossed over here.
    BOOL nintendoLayout = kind == BrowserGamepadKindNintendo;
    GCControllerButtonInput *bottom = nintendoLayout ? gamepad.buttonB : gamepad.buttonA;
    GCControllerButtonInput *right = nintendoLayout ? gamepad.buttonA : gamepad.buttonB;
    GCControllerButtonInput *left = nintendoLayout ? gamepad.buttonY : gamepad.buttonX;
    GCControllerButtonInput *top = nintendoLayout ? gamepad.buttonX : gamepad.buttonY;

    NSMutableArray<GCControllerButtonInput *> *buttons = [NSMutableArray arrayWithArray:@[
        bottom, right, left, top,
        gamepad.leftShoulder, gamepad.rightShoulder, gamepad.leftTrigger, gamepad.rightTrigger,
    ]];
    NSMutableArray<NSString *> *values = [NSMutableArray array];
    for (GCControllerButtonInput *button in buttons) {
        [values addObject:BrowserGamepadNumber(button.isPressed ? MAX(button.value, 1.0f) : button.value)];
    }
    // Trigger depth is analog; everything else is 0 or 1.
    values[6] = BrowserGamepadNumber(gamepad.leftTrigger.isPressed && gamepad.leftTrigger.value == 0.0f ? 1.0f : gamepad.leftTrigger.value);
    values[7] = BrowserGamepadNumber(gamepad.rightTrigger.isPressed && gamepad.rightTrigger.value == 0.0f ? 1.0f : gamepad.rightTrigger.value);
    NSArray<GCControllerButtonInput *> *optional = @[
        (id)gamepad.buttonOptions ?: (id)[NSNull null],          // 8  select / back: −, Create, View
        (id)gamepad.buttonMenu ?: (id)[NSNull null],             // 9  start: +, Options, Menu
        (id)gamepad.leftThumbstickButton ?: (id)[NSNull null],   // 10 L3
        (id)gamepad.rightThumbstickButton ?: (id)[NSNull null],  // 11 R3
        gamepad.dpad.up, gamepad.dpad.down, gamepad.dpad.left, gamepad.dpad.right,  // 12-15
        (id)gamepad.buttonHome ?: (id)[NSNull null],             // 16 Home / PS / Xbox
    ];
    for (id button in optional) {
        BOOL pressed = [button isKindOfClass:[GCControllerButtonInput class]] && [(GCControllerButtonInput *)button isPressed];
        [values addObject:pressed ? @"1" : @"0"];
    }
    if (kind == BrowserGamepadKindPlayStation) {
        // 17: touchpad click (DualSense / DualShock 4).
        id touchpadButton = [gamepad respondsToSelector:NSSelectorFromString(@"touchpadButton")] ? [gamepad valueForKey:@"touchpadButton"] : nil;
        BOOL pressed = [touchpadButton isKindOfClass:[GCControllerButtonInput class]] && [(GCControllerButtonInput *)touchpadButton isPressed];
        [values addObject:pressed ? @"1" : @"0"];
    }

    NSString *identifier = nil;
    switch (kind) {
        case BrowserGamepadKindNintendo:
            identifier = @"Pro Controller (STANDARD GAMEPAD Vendor: 057e Product: 2009)";
            break;
        case BrowserGamepadKindPlayStation:
            identifier = @"DualSense Wireless Controller (STANDARD GAMEPAD Vendor: 054c Product: 0ce6)";
            break;
        case BrowserGamepadKindXbox:
            identifier = @"Xbox Wireless Controller (STANDARD GAMEPAD Vendor: 045e Product: 0b13)";
            break;
        default:
            identifier = @"Game Controller (STANDARD GAMEPAD)";
            break;
    }
    NSString *axes = [@[
        BrowserGamepadNumber(gamepad.leftThumbstick.xAxis.value), BrowserGamepadNumber(-gamepad.leftThumbstick.yAxis.value),
        BrowserGamepadNumber(gamepad.rightThumbstick.xAxis.value), BrowserGamepadNumber(-gamepad.rightThumbstick.yAxis.value),
    ] componentsJoinedByString:@","];
    NSString *buttonValues = [values componentsJoinedByString:@","];
    if (buttonsOut != NULL) {
        *buttonsOut = buttonValues;
    }
    return [NSString stringWithFormat:@"window.__tvb&&window.__tvb.pad&&window.__tvb.pad({id:'%@',b:[%@],a:[%@],n:[%@]});",
            identifier, buttonValues, axes, [self.gamepadDpadDownCounts componentsJoinedByString:@","]];
}

- (void)sendGamepadStateOnlyIfButtonsChanged:(BOOL)onlyIfButtonsChanged {
    if (!self.gameModeEnabled) {
        return;
    }
    GCController *controller = [self primaryGameController];
    if (controller == nil) {
        self.gameModeEnabled = NO;
        return;
    }
    NSString *buttons = nil;
    NSString *script = [self gamepadScriptForController:controller buttons:&buttons];
    CFTimeInterval now = CACurrentMediaTime();
    if (onlyIfButtonsChanged) {
        // Stick and trigger movement is frequent; the per-frame pass below carries it.
        if ([buttons isEqualToString:self.lastGamepadButtons]) {
            return;
        }
    } else if ([script isEqualToString:self.lastGamepadScript] &&
               (now - self.lastGamepadScriptTimestamp) < kBrowserGamepadKeepAliveInterval) {
        return;
    }
    self.lastGamepadButtons = buttons;
    self.lastGamepadScript = script;
    self.lastGamepadScriptTimestamp = now;
    [self.host browserRemoteInputControllerEvaluateGamepadScript:script];
}

- (void)handleGameModeDisplayLink:(CADisplayLink *)displayLink {
    (void)displayLink;
    [self sendGamepadStateOnlyIfButtonsChanged:NO];
}

- (void)controllerDidDisconnect:(NSNotification *)notification {
    GCController *controller = notification.object;
    BrowserInputTrace(@"controller disconnected %@", controller.vendorName ?: @"?");
    // A controller that goes away while a direction is held never reports the release.
    [self reconcileHeldDirections];
    if (self.gameModeEnabled && ![self gameModeAvailable]) {
        // Nothing left that could switch game mode off again.
        self.gameModeEnabled = NO;
    }
}

- (void)controllerDidConnect:(NSNotification *)notification {
    GCController *controller = notification.object;
    BrowserInputTrace(@"controller connected %@ extended=%d micro=%d", controller.vendorName ?: @"?",
                      controller.extendedGamepad != nil, controller.microGamepad != nil);
    [self attachGamepadHandlers];
}

- (void)handleDirectionalDisplayLink:(CADisplayLink *)displayLink {
    CFTimeInterval deltaTime = displayLink.duration;
    if (deltaTime <= 0.0 || deltaTime > 0.1) {
        deltaTime = 1.0 / 60.0;
    }

    [self reconcileHeldDirections];
    if (self.heldDirections == 0) {
        [self stopDirectionalDisplayLinkIfIdle];
        return;
    }
    [self traceSnapshotIfDue:@"direction"];

    if (![self directionalInputAllowed]) {
        self.heldDirections = 0;
        [self stopDirectionalDisplayLinkIfIdle];
        return;
    }

    if ([self.host browserRemoteInputControllerPageVideoActive]) {
        CFTimeInterval now = CACurrentMediaTime();
        BOOL pastInitialDelay = (now - self.cursorHoldStartTimestamp) >= kBrowserPageVideoSeekRepeatDelay;
        if (pastInitialDelay && (now - self.lastFocusStepTimestamp) >= kBrowserPageVideoSeekRepeatInterval) {
            self.lastFocusStepTimestamp = now;
            [self seekPageVideoForDirectionMask:self.heldDirections];
        }
        [self stopDirectionalDisplayLinkIfIdle];
        return;
    }

    if (self.cursorModeEnabled) {
        CFTimeInterval holdDuration = CACurrentMediaTime() - self.cursorHoldStartTimestamp;
        CGFloat pointsPerSecond = BrowserCursorPointsPerSecondForHoldDuration(holdDuration);
        if (self.gamepadDpadDirections != 0) {
            // Controller D-pad: steady and slow, the trigger is the accelerator.
            pointsPerSecond = kBrowserGamepadCursorPointsPerSecond * [self gamepadCursorSpeedMultiplier];
        }
        CGPoint delta = [self cursorDeltaForDirectionMask:self.heldDirections speed:pointsPerSecond * deltaTime];
        [self moveCursorByDelta:delta];
        [self stopDirectionalDisplayLinkIfIdle];
        return;
    }

    CFTimeInterval now = CACurrentMediaTime();
    if (self.heldDirections != 0 && (now - self.lastFocusStepTimestamp) >= kBrowserFocusRepeatInterval) {
        self.lastFocusStepTimestamp = now;
        [self stepFocusInDirectionMask:self.heldDirections];
    }
    [self stopDirectionalDisplayLinkIfIdle];
}

- (void)seekPageVideoForDirectionMask:(BrowserDirectionMask)mask {
    if ((mask & BrowserDirectionMaskLeft) != 0) {
        [self.host browserRemoteInputControllerPageVideoSeekBy:-kBrowserPageVideoSeekStep];
    } else if ((mask & BrowserDirectionMaskRight) != 0) {
        [self.host browserRemoteInputControllerPageVideoSeekBy:kBrowserPageVideoSeekStep];
    }
}

- (BOOL)handleHardwareKeyPress:(UIPress *)press {
    if (self.cursorModeEnabled || ![self directionalInputAllowed]) {
        return NO;
    }
    if (@available(tvOS 13.4, *)) {
        UIKey *key = press.key;
        if (key == nil) {
            return NO;
        }
        if (key.keyCode == UIKeyboardHIDUsageKeyboardDeleteOrBackspace) {
            [self.host browserRemoteInputControllerDeleteBackward];
            return YES;
        }
        NSString *characters = key.characters;
        if (characters.length == 0 || [characters isEqualToString:@"\n"] || [characters isEqualToString:@"\r"]) {
            return NO;
        }
        unichar firstCharacter = [characters characterAtIndex:0];
        if (firstCharacter < 0x20) {
            return NO;
        }
        [self.host browserRemoteInputControllerInsertText:characters];
        return YES;
    }
    return NO;
}

- (void)setCursorModeEnabled:(BOOL)cursorModeEnabled {
    BOOL wasCursorModeEnabled = self.cursorModeEnabled;
    _cursorModeEnabled = cursorModeEnabled;
    self.heldDirections = 0;
    self.lastTouchLocation = CGPointMake(-1, -1);
    [self stopManualScrollInertia];
    [self refreshInteractionState];
    if (!wasCursorModeEnabled && cursorModeEnabled) {
        [self.host browserRemoteInputControllerPersistSession];
    }
}

- (void)refreshInteractionState {
    UIScrollView *scrollView = [self.host browserRemoteInputControllerActiveScrollView];
    BOOL topBarFocusActive = [self.host browserRemoteInputControllerTopBarFocusActive];
    BOOL shouldAllowWebInteraction = !self.cursorModeEnabled &&
        ![self.host browserRemoteInputControllerTabOverviewVisible] &&
        !topBarFocusActive;
    scrollView.scrollEnabled = shouldAllowWebInteraction;
    self.manualScrollPanRecognizer.enabled = shouldAllowWebInteraction;
    [self.host browserRemoteInputControllerSetWebInteractionEnabled:shouldAllowWebInteraction];
    self.cursorView.hidden = [self.host browserRemoteInputControllerTabOverviewVisible] ||
        [self.host browserRemoteInputControllerPageVideoActive] || self.gameModeEnabled;
    if (!self.cursorView.hidden) {
        [self.cursorView.superview bringSubviewToFront:self.cursorView];
    }
}

- (BOOL)applyManualScrollDelta:(CGPoint)delta {
    UIScrollView *scrollView = [self.host browserRemoteInputControllerActiveScrollView];
    if (scrollView == nil) {
        return NO;
    }

    CGPoint contentOffset = scrollView.contentOffset;
    CGFloat maxOffsetX = MAX(0.0, scrollView.contentSize.width - CGRectGetWidth(scrollView.bounds));
    CGFloat maxOffsetY = MAX(0.0, scrollView.contentSize.height - CGRectGetHeight(scrollView.bounds));
    CGFloat nextOffsetX = MIN(MAX(contentOffset.x + delta.x, 0.0), maxOffsetX);
    CGFloat nextOffsetY = MIN(MAX(contentOffset.y + delta.y, 0.0), maxOffsetY);
    CGPoint nextOffset = CGPointMake(nextOffsetX, nextOffsetY);
    [scrollView setContentOffset:nextOffset animated:NO];
    return !CGPointEqualToPoint(contentOffset, nextOffset);
}

- (void)stopManualScrollInertia {
    [self.manualScrollDisplayLink invalidate];
    self.manualScrollDisplayLink = nil;
    self.manualScrollVelocity = CGPointZero;
    self.manualScrollLastTimestamp = 0;
    self.manualScrollLastMovementTimestamp = 0;
}

- (void)startManualScrollInertiaWithVelocity:(CGPoint)velocity {
    [self stopManualScrollInertia];
    if (fabs(velocity.x) < 25.0 && fabs(velocity.y) < 25.0) {
        return;
    }

    self.manualScrollVelocity = velocity;
    self.manualScrollLastTimestamp = 0;
    self.manualScrollDisplayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(handleManualScrollDisplayLink:)];
    [self.manualScrollDisplayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)handleManualScrollDisplayLink:(CADisplayLink *)displayLink {
    if (self.cursorModeEnabled ||
        [self.host browserRemoteInputControllerTabOverviewVisible] ||
        [self.host browserRemoteInputControllerTopBarFocusActive]) {
        [self stopManualScrollInertia];
        return;
    }

    if (self.manualScrollLastTimestamp <= 0) {
        self.manualScrollLastTimestamp = displayLink.timestamp;
        return;
    }

    CFTimeInterval deltaTime = displayLink.timestamp - self.manualScrollLastTimestamp;
    self.manualScrollLastTimestamp = displayLink.timestamp;

    CGPoint step = CGPointMake(self.manualScrollVelocity.x * deltaTime, self.manualScrollVelocity.y * deltaTime);
    BOOL didMove = [self applyManualScrollDelta:step];

    CGFloat decay = pow(0.92, deltaTime * 60.0);
    self.manualScrollVelocity = CGPointMake(self.manualScrollVelocity.x * decay, self.manualScrollVelocity.y * decay);

    if (!didMove ||
        (fabs(self.manualScrollVelocity.x) < 10.0 && fabs(self.manualScrollVelocity.y) < 10.0)) {
        [self stopManualScrollInertia];
        [self.host browserRemoteInputControllerPersistSession];
    }
}

// Select normally reaches -handlePressesEnded:. This notification is the fallback for a press that
// some other responder consumed; the timestamp keeps one physical press from acting twice.
/// Controller confirm button read directly. Waits a moment for the Select press tvOS normally
/// sends for the same button, and clicks only if that press never did the job.
- (void)gamepadConfirmButtonDidChange:(BOOL)pressed {
    BrowserInputTrace(@"gamepad confirm %@ gameMode=%d", pressed ? @"down" : @"up", self.gameModeEnabled);
    if (pressed || self.gameModeEnabled) {
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.gameModeEnabled) {
            return;
        }
        if ((CACurrentMediaTime() - self.lastDirectSelectPressTimestamp) < 0.5) {
            BrowserInputTrace(@"gamepad confirm: Select press already handled it");
            return;
        }
        if ([self.host browserRemoteInputControllerPresentedViewController] != nil ||
            [self.host browserRemoteInputControllerTopBarFocusActive] ||
            [self.host browserRemoteInputControllerTabOverviewVisible]) {
            BrowserInputTrace(@"gamepad confirm: left to the focused control (presented=%@ topBar=%d tabOverview=%d)",
                              NSStringFromClass([[self.host browserRemoteInputControllerPresentedViewController] class]) ?: @"-",
                              [self.host browserRemoteInputControllerTopBarFocusActive],
                              [self.host browserRemoteInputControllerTabOverviewVisible]);
            return;
        }
        BrowserInputTrace(@"gamepad confirm: no Select press arrived -> click");
        [self handleSelectPressEnded];
    });
}

/// Left face button: play the video under the pointer (else the page's main video) full screen.
- (void)gamepadFullscreenButtonDidChange:(BOOL)pressed {
    self.gamepadFullscreenButtonDown = pressed;
    self.lastGamepadFullscreenButtonTimestamp = CACurrentMediaTime();
    BrowserInputTrace(@"gamepad full screen button %@ gameMode=%d", pressed ? @"down" : @"up", self.gameModeEnabled);
    if (!pressed || self.gameModeEnabled || [self.host browserRemoteInputControllerPageVideoActive] ||
        [self.host browserRemoteInputControllerPresentedViewController] != nil ||
        [self.host browserRemoteInputControllerTabOverviewVisible] ||
        [self.host browserRemoteInputControllerTopBarFocusActive]) {
        return;
    }
    [self.host browserRemoteInputControllerEnterPageVideo];
}

/// L1 / L / LB goes back, R1 / R / RB goes forward, once per press whichever callback reports it.
- (void)gamepadShoulderForward:(BOOL)forward pressed:(BOOL)pressed {
    static BOOL leftDown = NO;
    static BOOL rightDown = NO;
    BOOL *down = forward ? &rightDown : &leftDown;
    if (pressed == *down) {
        return;
    }
    *down = pressed;
    if (pressed) {
        [self navigateHistoryForward:forward];
    }
}

- (void)navigateHistoryForward:(BOOL)forward {
    UIViewController *presented = [self.host browserRemoteInputControllerPresentedViewController];
    BOOL blocked = self.gameModeEnabled ||
        (presented != nil && !presented.isBeingDismissed) ||
        [self.host browserRemoteInputControllerTabOverviewVisible];
    BrowserInputTrace(@"gamepad history %@ blocked=%d", forward ? @"forward" : @"back", blocked);
    if (blocked) {
        return;
    }
    if ([self.host browserRemoteInputControllerTopBarFocusActive]) {
        [self.host browserRemoteInputControllerDeactivateTopBarFocus];
    }
    if ([self.host browserRemoteInputControllerPageVideoActive]) {
        [self.host browserRemoteInputControllerPageVideoExit];
    }
    if (forward) {
        [self.host browserRemoteInputControllerGoForward];
    } else {
        [self.host browserRemoteInputControllerGoBack];
    }
}

/// Controller cancel button read directly; acts only if tvOS never delivered its Menu press.
- (void)gamepadCancelButtonDidChange:(BOOL)pressed {
    BrowserInputTrace(@"gamepad cancel %@ gameMode=%d", pressed ? @"down" : @"up", self.gameModeEnabled);
    if (self.gameModeEnabled) {
        return;
    }
    if (pressed) {
        [self noteCancelPressBegan];
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.gameModeEnabled) {
            return;
        }
        if ((CACurrentMediaTime() - BrowserLastMenuPressTimestamp) < 0.5) {
            BrowserInputTrace(@"gamepad cancel: Menu press already handled it");
            return;
        }
        BrowserInputTrace(@"gamepad cancel: no Menu press arrived -> cancel");
        [self noteCancelPressEnded];
    });
}

/// Short press of Menu / B. Closes the current overlay or fullscreen video; on a plain page it opens
/// search. History back is a separate command (Quick Menu, or the gamepad shoulder buttons).
- (void)performCancelAction {
    if ([self.host browserRemoteInputControllerTopBarFocusActive]) {
        [self.host browserRemoteInputControllerDeactivateTopBarFocus];
        return;
    }
    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        [self.host browserRemoteInputControllerDismissTabOverview];
        return;
    }
    UIViewController *presentedViewController = [self.host browserRemoteInputControllerPresentedViewController];
    if (presentedViewController != nil) {
        [presentedViewController dismissViewControllerAnimated:YES completion:nil];
        return;
    }
    if ([self.host browserRemoteInputControllerPageVideoActive]) {
        [self.host browserRemoteInputControllerPageVideoExit];
        return;
    }
    if (!self.gameModeEnabled) {
        BrowserInputTrace(@"cancel on a plain page: search");
        [self.host browserRemoteInputControllerOpenSearch];
    }
}

/// Back / B has no hold action: holding it can make tvOS leave the app.
- (void)noteCancelPressBegan {
    self.menuPressSerial += 1;
    self.menuLongPressFired = NO;
}

- (void)noteCancelPressEnded {
    if (self.menuLongPressFired) {
        self.menuLongPressFired = NO;
        self.menuPressSerial += 1;
        return;
    }
    self.menuPressSerial += 1;
    [self performCancelAction];
}

- (void)handleGlobalSelectPressEndedNotification {
    if ([self.host browserRemoteInputControllerPresentedViewController] != nil) {
        BrowserInputTrace(@"global select skipped: presented %@", NSStringFromClass([[self.host browserRemoteInputControllerPresentedViewController] class]));
        return;
    }

    if ([self.host browserRemoteInputControllerTopBarFocusActive]) {
        BrowserInputTrace(@"global select skipped: top bar focus");
        return;
    }

    if ((CACurrentMediaTime() - self.lastDirectSelectPressTimestamp) < 0.4) {
        BrowserInputTrace(@"global select skipped: already handled directly");
        return;
    }
    BrowserInputTrace(@"global select -> click");

    [self handleSelectPressEnded];
}

- (void)handleSelectPressEnded {
    self.lastDirectSelectPressTimestamp = CACurrentMediaTime();
    BrowserInputTrace(@"select ended presented=%@ tabOverview=%d pageVideo=%d cursorMode=%d cursor=(%.0f,%.0f)",
                      NSStringFromClass([[self.host browserRemoteInputControllerPresentedViewController] class]) ?: @"-",
                      [self.host browserRemoteInputControllerTabOverviewVisible],
                      [self.host browserRemoteInputControllerPageVideoActive],
                      self.cursorModeEnabled, self.cursorView.center.x, self.cursorView.center.y);
    self.lastTouchLocation = CGPointMake(-1, -1);

    if ([self.host browserRemoteInputControllerPresentedViewController] != nil) {
        return;
    }

    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        [self.host browserRemoteInputControllerHandleTabOverviewSelectionAtPoint:self.cursorView.frame.origin];
        return;
    }

    if ([self.host browserRemoteInputControllerPageVideoActive]) {
        [self.host browserRemoteInputControllerPageVideoToggle];
        return;
    }

    [self.host browserRemoteInputControllerHandlePrimaryAction];
}

- (void)handleManualScrollPan:(UIPanGestureRecognizer *)gestureRecognizer {
    if (self.cursorModeEnabled ||
        [self.host browserRemoteInputControllerTabOverviewVisible] ||
        [self.host browserRemoteInputControllerTopBarFocusActive]) {
        return;
    }

    if (gestureRecognizer.state == UIGestureRecognizerStateBegan) {
        [self stopManualScrollInertia];
    }

    CGPoint translation = [gestureRecognizer translationInView:self.rootView];
    if (!CGPointEqualToPoint(translation, CGPointZero)) {
        [self applyManualScrollDelta:CGPointMake(-translation.x, -translation.y)];
        [gestureRecognizer setTranslation:CGPointZero inView:self.rootView];
        self.manualScrollLastMovementTimestamp = CACurrentMediaTime();
    }

    if (gestureRecognizer.state == UIGestureRecognizerStateEnded) {
        CFTimeInterval timeSinceLastMovement = CACurrentMediaTime() - self.manualScrollLastMovementTimestamp;
        CGPoint velocity = [gestureRecognizer velocityInView:self.rootView];
        if (timeSinceLastMovement < 0.08) {
            [self startManualScrollInertiaWithVelocity:CGPointMake(-velocity.x, -velocity.y)];
        } else {
            [self stopManualScrollInertia];
        }
        [self.host browserRemoteInputControllerPersistSession];
    } else if (gestureRecognizer.state == UIGestureRecognizerStateCancelled ||
               gestureRecognizer.state == UIGestureRecognizerStateFailed) {
        [self stopManualScrollInertia];
        [self.host browserRemoteInputControllerPersistSession];
    }
}

/// A plain page with nothing on top: no menu, tab overview, top bar, full screen video or game mode. Only then
/// does a held button do its hold action; otherwise it keeps its normal job.
- (BOOL)idleForHoldGesture {
    return !self.gameModeEnabled &&
        [self.host browserRemoteInputControllerPresentedViewController] == nil &&
        ![self.host browserRemoteInputControllerTabOverviewVisible] &&
        ![self.host browserRemoteInputControllerTopBarFocusActive] &&
        ![self.host browserRemoteInputControllerPageVideoActive];
}

/// Select went down on a plain page: if it stays down, go full screen on the video under the pointer.
- (void)armSelectHold {
    [self.selectHoldTimer invalidate];
    self.selectHoldTimer = nil;
    self.selectHoldFired = NO;
    // In full screen video the hold leaves full screen; on a plain page it enters it.
    BOOL videoActive = [self.host browserRemoteInputControllerPageVideoActive];
    BOOL plainPage = self.cursorModeEnabled && [self idleForHoldGesture];
    BOOL fullScreenIdle = videoActive && !self.gameModeEnabled &&
        [self.host browserRemoteInputControllerPresentedViewController] == nil;
    if (!plainPage && !fullScreenIdle) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    self.selectHoldTimer = [NSTimer scheduledTimerWithTimeInterval:kBrowserHoldDuration repeats:NO block:^(NSTimer *timer) {
        (void)timer;
        typeof(self) strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        strongSelf.selectHoldTimer = nil;
        strongSelf.selectHoldFired = YES;
        strongSelf.lastDirectSelectPressTimestamp = CACurrentMediaTime();
        if ([strongSelf.host browserRemoteInputControllerPageVideoActive]) {
            BrowserInputTrace(@"select held: leave full screen video");
            [strongSelf.host browserRemoteInputControllerPageVideoExit];
        } else {
            BrowserInputTrace(@"select held: full screen video");
            [strongSelf.host browserRemoteInputControllerEnterPageVideo];
        }
    }];
}

- (void)cancelPlayPauseHoldTimer {
    [self.playPauseHoldTimer invalidate];
    self.playPauseHoldTimer = nil;
}

/// Play/Pause opens the Quick Menu on release (presenting it on the way down makes the system cancel
/// the press). WKWebView eats this button once a video is in the page; UIApplication
/// swallows it and calls this first.
- (void)handleInterceptedPlayPausePhase:(UIPressPhase)phase {
    if ([self.host browserRemoteInputControllerPageVideoActive]) {
        // Full screen video: Play/Pause does nothing here, short or held (the page still undoes the media
        // toggle the system sends along, so the video is not paused either).
        if (phase == UIPressPhaseBegan) {
            [self.host browserRemoteInputControllerFunctionKeyDown];
        }
        [self cancelPlayPauseHoldTimer];
        self.playPauseArmed = NO;
        self.playPauseHoldFired = NO;
        return;
    }
    if (phase == UIPressPhaseCancelled) {
        BOOL wasArmed = self.playPauseArmed;
        [self cancelPlayPauseHoldTimer];
        self.playPauseArmed = NO;
        self.playPauseHoldFired = NO;
        if (wasArmed) {
            BrowserInputTrace(@"play/pause cancelled before the hold time: Quick Menu");
            [self handleFunctionKey];
        }
        return;
    }
    if (phase == UIPressPhaseBegan) {
        // The system also sends this button to the page as a media toggle; let the page undo it.
        [self.host browserRemoteInputControllerFunctionKeyDown];
        [self cancelPlayPauseHoldTimer];
        self.playPauseHoldFired = NO;
        self.playPauseArmed = NO;
        // No hold action: on a plain page the release opens the Quick Menu straight away.
        self.playPauseArmed = [self idleForHoldGesture];
        return;
    }
    if (phase != UIPressPhaseEnded) {
        return;
    }
    [self cancelPlayPauseHoldTimer];
    if (self.playPauseHoldFired) {
        // The hold already acted; the release must not act a second time.
        self.playPauseHoldFired = NO;
        return;
    }
    if (self.playPauseArmed) {
        self.playPauseArmed = NO;
        BrowserInputTrace(@"play/pause short press: Quick Menu");
        [self handleFunctionKey];
        return;
    }
    if ([self.host browserRemoteInputControllerTopBarFocusActive]) {
        [self handleFunctionKey];
        return;
    }
    UIViewController *presentedViewController = [self.host browserRemoteInputControllerPresentedViewController];
    if (presentedViewController != nil && ![presentedViewController isKindOfClass:[UIAlertController class]]) {
        if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
            [self.host browserRemoteInputControllerHandleTabOverviewAlternateAction];
        }
        return;
    }
    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        [self.host browserRemoteInputControllerDismissTabOverview];
        return;
    }
    [self handleFunctionKey];
}

- (BOOL)handlePressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    UIPress *press = presses.anyObject;
    if (press != nil && (press.type == UIPressTypeMenu || press.type == UIPressTypePlayPause || press.type == UIPressTypeSelect)) {
        NSLog(@"[InputTrace][Root] pressesBegan type=%@ phase=%@ presented=%@",
              BrowserPressTypeString(press.type),
              BrowserPressPhaseString(press.phase),
              [self.host browserRemoteInputControllerPresentedViewController] == nil ? @"(nil)" : NSStringFromClass([[self.host browserRemoteInputControllerPresentedViewController] class]));
    }
    (void)event;
    if (press == nil) {
        return NO;
    }
    if (press.type == UIPressTypeMenu || press.type == UIPressTypePlayPause || press.type == UIPressTypeSelect) {
        BrowserInputTrace(@"root began %@ count=%lu", BrowserPressTypeString(press.type), (unsigned long)presses.count);
    }

    if (press.type == UIPressTypeMenu) {
        [self noteCancelPressBegan];
    }

    if (press.type == UIPressTypePlayPause) {
        // Normally swallowed in UIApplication before WKWebView can take it as a media key.
        // This path remains for a press that still arrives on the responder chain.
        [self handleInterceptedPlayPausePhase:UIPressPhaseBegan];
    }

    if (press.type == UIPressTypeSelect) {
        [self armSelectHold];
    }

    // One event can carry several arrows (a diagonal); every one of them has to be tracked.
    BOOL handledArrow = NO;
    for (UIPress *candidate in presses) {
        BrowserDirectionMask direction = [self directionMaskForPressType:candidate.type];
        if (direction == 0) {
            continue;
        }
        BOOL allowed = [self directionalInputAllowed];
        BOOL fromGamepad = [self arrowPressIsFromGamepad];
        BrowserInputTrace(@"press began %p %@ count=%lu allowed=%d fromGamepad=%d | %@", candidate,
                          BrowserPressTypeString(candidate.type), (unsigned long)presses.count, allowed, fromGamepad, [self traceState]);
        // UIKit reuses press objects: a stale entry from an earlier press must not hide this one's release.
        [self.ignoredStickPresses removeObject:candidate];
        [self.activeArrowPresses removeObjectForKey:candidate];
        if (!allowed) {
            continue;
        }
        handledArrow = YES;
        if (fromGamepad) {
            [self.ignoredStickPresses addObject:candidate];
            continue;
        }
        [self.activeArrowPresses setObject:@(CACurrentMediaTime()) forKey:candidate];
        [self beginDirection:direction];
    }
    if (handledArrow) {
        return YES;
    }

    if (press.type != UIPressTypeSelect && press.type != UIPressTypeMenu && press.type != UIPressTypePlayPause) {
        return [self handleHardwareKeyPress:press];
    }
    return NO;
}

/// The finger that clicks an edge of the pad also drifts over the touch surface: from now on that touch must not
/// scroll the page, and what is still being let out is dropped. Controller D-pads have no touch surface.
- (void)noteRemoteArrowActivity {
    if (self.gamepadDpadDirections == 0) {
        self.lastRemoteArrowTimestamp = CACurrentMediaTime();
        self.touchIgnored = YES;
        self.touchPendingScroll = CGPointZero;
    }
}

/// A direction went down: remote arrow, keyboard arrow or controller D-pad.
- (void)beginDirection:(BrowserDirectionMask)direction {
    BrowserInputTrace(@"begin %@ (held=%@)", BrowserDirectionMaskString(direction), BrowserDirectionMaskString(self.heldDirections));
    [self noteRemoteArrowActivity];
    if ([self.host browserRemoteInputControllerPageVideoActive]) {
        if (self.heldDirections == 0) {
            self.cursorHoldStartTimestamp = CACurrentMediaTime();
        }
        self.heldDirections |= direction;
        self.lastFocusStepTimestamp = CACurrentMediaTime();
        [self seekPageVideoForDirectionMask:direction];
        [self ensureDirectionalDisplayLink];
        return;
    }

    if (direction == BrowserDirectionMaskUp && [self shouldActivateTopBarForUpPress]) {
        [self.host browserRemoteInputControllerActivateTopBarFocus];
        return;
    }
    if (self.heldDirections == 0) {
        self.cursorHoldStartTimestamp = CACurrentMediaTime();
    }
    if (!self.cursorModeEnabled &&
        ![self.host browserRemoteInputControllerTabOverviewVisible] &&
        [self.host browserRemoteInputControllerPresentedViewController] == nil) {
        [self setCursorModeEnabled:YES];
    }
    self.heldDirections |= direction;
    self.lastFocusStepTimestamp = CACurrentMediaTime();
    if (self.cursorModeEnabled) {
        [self moveCursorByDelta:[self cursorDeltaForDirectionMask:direction speed:6.0]];
    } else {
        [self stepFocusInDirectionMask:direction];
    }
    [self ensureDirectionalDisplayLink];
}

- (void)endDirection:(BrowserDirectionMask)direction {
    BrowserInputTrace(@"end %@ (held=%@)", BrowserDirectionMaskString(direction), BrowserDirectionMaskString(self.heldDirections));
    [self noteRemoteArrowActivity];
    self.heldDirections &= ~direction;
    [self stopDirectionalDisplayLinkIfIdle];
}

- (void)handlePressesCancelled:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    (void)event;
    for (UIPress *press in presses) {
        BrowserInputTrace(@"press cancelled %p %@", press, BrowserPressTypeString(press.type));
        if (press.type == UIPressTypeSelect) {
            [self.selectHoldTimer invalidate];
            self.selectHoldTimer = nil;
            self.selectHoldFired = NO;
        }
        if (press.type == UIPressTypePlayPause) {
            [self handleInterceptedPlayPausePhase:UIPressPhaseCancelled];
        }
        [self.activeArrowPresses removeObjectForKey:press];
        if ([self.ignoredStickPresses containsObject:press]) {
            [self.ignoredStickPresses removeObject:press];
            continue;
        }
        BrowserDirectionMask direction = [self directionMaskForPressType:press.type];
        self.heldDirections &= ~direction;
    }
    [self stopDirectionalDisplayLinkIfIdle];
}

- (BOOL)handlePressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    (void)event;
    UIPress *press = presses.anyObject;
    if (press == nil) {
        return NO;
    }
    // Release every arrow in the event, not only the one handled below.
    for (UIPress *candidate in presses) {
        BrowserDirectionMask direction = [self directionMaskForPressType:candidate.type];
        if (direction == 0) {
            continue;
        }
        BOOL tracked = [self.activeArrowPresses objectForKey:candidate] != nil;
        BOOL ignored = [self.ignoredStickPresses containsObject:candidate];
        BrowserInputTrace(@"press ended %p %@ count=%lu tracked=%d ignored=%d", candidate,
                          BrowserPressTypeString(candidate.type), (unsigned long)presses.count, tracked, ignored);
        [self.activeArrowPresses removeObjectForKey:candidate];
        if (candidate == press) {
            continue;
        }
        if (ignored) {
            [self.ignoredStickPresses removeObject:candidate];
        } else {
            [self endDirection:direction];
        }
    }
    if ([self.ignoredStickPresses containsObject:press]) {
        [self.ignoredStickPresses removeObject:press];
        return YES;
    }
    if (press.type == UIPressTypePlayPause) {
        [self handleInterceptedPlayPausePhase:UIPressPhaseEnded];
        return YES;
    }
    if (press.type == UIPressTypeSelect) {
        [self.selectHoldTimer invalidate];
        self.selectHoldTimer = nil;
        if (self.selectHoldFired) {
            // The hold already went full screen; the release must not click, and the fallback paths
            // (global select, gamepad confirm) must see it as handled.
            self.selectHoldFired = NO;
            self.lastDirectSelectPressTimestamp = CACurrentMediaTime();
            return YES;
        }
    }
    if (press.type == UIPressTypeMenu || press.type == UIPressTypePlayPause || press.type == UIPressTypeSelect) {
        BrowserInputTrace(@"root ended %@ count=%lu topBar=%d presented=%@", BrowserPressTypeString(press.type), (unsigned long)presses.count,
                          [self.host browserRemoteInputControllerTopBarFocusActive],
                          NSStringFromClass([[self.host browserRemoteInputControllerPresentedViewController] class]) ?: @"-");
    }

    if (press.type == UIPressTypeMenu || press.type == UIPressTypePlayPause || press.type == UIPressTypeSelect) {
        NSLog(@"[InputTrace][Root] pressesEnded type=%@ phase=%@ presented=%@ tabOverview=%@",
              BrowserPressTypeString(press.type),
              BrowserPressPhaseString(press.phase),
              [self.host browserRemoteInputControllerPresentedViewController] == nil ? @"(nil)" : NSStringFromClass([[self.host browserRemoteInputControllerPresentedViewController] class]),
              [self.host browserRemoteInputControllerTabOverviewVisible] ? @"YES" : @"NO");
    }

    if ([self.host browserRemoteInputControllerTopBarFocusActive]) {
        if (press.type == UIPressTypeMenu || press.type == UIPressTypeDownArrow) {
            if (press.type == UIPressTypeMenu) {
                [self noteCancelPressEnded];
            } else {
                [self.host browserRemoteInputControllerDeactivateTopBarFocus];
            }
            return YES;
        }
        if (press.type == UIPressTypeSelect ||
            press.type == UIPressTypeLeftArrow ||
            press.type == UIPressTypeRightArrow ||
            press.type == UIPressTypeUpArrow) {
            return NO;
        }
    }

    UIViewController *presentedViewController = [self.host browserRemoteInputControllerPresentedViewController];
    if (presentedViewController != nil && ![presentedViewController isKindOfClass:[UIAlertController class]]) {
        if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
            if (press.type == UIPressTypeMenu) {
                [self noteCancelPressEnded];
                return YES;
            }
            return NO;
        }
        if (press.type == UIPressTypeMenu) {
            [self noteCancelPressEnded];
            return YES;
        }
        return YES;
    }

    if (press.type == UIPressTypeSelect) {
        [self handleSelectPressEnded];
        return YES;
    }

    BrowserDirectionMask direction = [self directionMaskForPressType:press.type];
    if (direction != 0) {
        [self endDirection:direction];
        return YES;
    }

    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        if (press.type == UIPressTypeMenu) {
            [self noteCancelPressEnded];
            return YES;
        }
        if (press.type == UIPressTypeSelect) {
            [self.host browserRemoteInputControllerHandleTabOverviewSelectionAtPoint:self.cursorView.frame.origin];
            return YES;
        }
    }

    if (press.type == UIPressTypeMenu) {
        [self noteCancelPressEnded];
        return YES;
    }
    return NO;
}

- (BOOL)handleTouchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)touches;
    (void)event;
    if ([self.host browserRemoteInputControllerTopBarFocusActive]) {
        return NO;
    }
    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        return NO;
    }
    if (!self.cursorModeEnabled) {
        return NO;
    }
    self.lastTouchLocation = CGPointMake(-1, -1);
    return YES;
}

- (BOOL)handleTouchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    if ([self.host browserRemoteInputControllerTopBarFocusActive]) {
        return NO;
    }
    if ([self.host browserRemoteInputControllerTabOverviewVisible]) {
        return NO;
    }
    if (!self.cursorModeEnabled) {
        return NO;
    }
    if ([self.host browserRemoteInputControllerPageVideoActive]) {
        return YES;
    }

    for (UITouch *touch in touches) {
        // Measured in the root view, which never scrolls. In the page's scroll view the finger position
        // shifts by the scroll offset itself, so scrolling by a swipe fed back into the next movement
        // and jumped by thousands of points.
        CGPoint location = [touch locationInView:self.rootView];

        // A vertical swipe scrolls the page (the content follows the finger); only the arrow keys move the
        // pointer. A swipe that is not steeper than 45 degrees above the horizontal is an accidental touch and
        // does nothing, and so is every swipe that starts and stays inside the dead zone.
        if (self.lastTouchLocation.x == -1 && self.lastTouchLocation.y == -1) {
            self.lastTouchLocation = location;
            self.touchOrigin = location;
            self.touchScrollEngaged = NO;
            CFTimeInterval beganAt = CACurrentMediaTime();
            self.touchBeganTimestamp = beganAt;
            self.touchIgnored = (self.heldDirections != 0 && self.gamepadDpadDirections == 0) ||
                (beganAt - self.lastRemoteArrowTimestamp) < kBrowserTouchArrowLockout;
            if (self.touchIgnored) {
                BrowserInputTrace(@"touch ignored: part of an arrow key click");
            }
            self.touchSmoothedDelta = CGPointZero;
        } else {
            CGFloat yDiff = location.y - self.lastTouchLocation.y;
            CGFloat xDiff = location.x - self.lastTouchLocation.x;
            CGPoint previousLocation = self.lastTouchLocation;
            self.lastTouchLocation = location;
            if (fabs(xDiff) > kBrowserTouchJump || fabs(yDiff) > kBrowserTouchJump) {
                // A jump this big in one event is not a finger movement; following it would throw the page.
                BrowserInputTrace(@"touch jump ignored from=(%.0f,%.0f) to=(%.0f,%.0f)", previousLocation.x, previousLocation.y, location.x, location.y);
                self.touchSmoothedDelta = CGPointZero;
                break;
            }
            if (self.touchIgnored) {
                break;
            }
            if (!self.touchScrollEngaged) {
                // Dead zone around the touch-down point: nothing happens until the finger really leaves it.
                CGFloat dx = location.x - self.touchOrigin.x;
                CGFloat dy = location.y - self.touchOrigin.y;
                if (hypot(dx, dy) < kBrowserTouchDeadZone) {
                    break;
                }
                if ((CACurrentMediaTime() - self.touchBeganTimestamp) > kBrowserTouchSwipeWindow) {
                    self.touchIgnored = YES;
                    BrowserInputTrace(@"touch ignored: too slow to be a swipe");
                    break;
                }
                // The direction is decided once, where the finger leaves the dead zone.
                if (fabs(dy) <= fabs(dx)) {
                    self.touchIgnored = YES;
                    BrowserInputTrace(@"touch ignored: elevation %.0f degrees is not steeper than 45", atan2(fabs(dy), fabs(dx)) * 180.0 / M_PI);
                    break;
                }
                self.touchScrollEngaged = YES;
                break;
            }
            if (fabs(yDiff) < kBrowserTouchNoiseFloor) { yDiff = 0.0; }
            CGFloat smoothedY = self.touchSmoothedDelta.y * kBrowserTouchSmoothing + yDiff * (1.0 - kBrowserTouchSmoothing);
            self.touchSmoothedDelta = CGPointMake(0.0, smoothedY);
            CFTimeInterval now = CACurrentMediaTime();
            if ((now - self.lastTouchTraceTimestamp) >= kBrowserInputTraceSnapshotInterval) {
                self.lastTouchTraceTimestamp = now;
                BrowserInputTrace(@"touch scrolls page type=%ld dy=%.1f smoothed=%.1f", (long)touch.type, yDiff, smoothedY);
            }
            if (smoothedY != 0.0) {
                [self addTouchScroll:CGPointMake(0.0, smoothedY * kBrowserTouchScrollMultiplier)];
            }
        }
        break;
    }

    return YES;
}

- (void)handleTouchesEnded {
    self.lastTouchLocation = CGPointMake(-1, -1);
}

@end
