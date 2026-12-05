#import "BrowserControlsGuideViewController.h"
#import <GameController/GameController.h>

static NSString * const kBrowserGuideLastActiveDateKey = @"BrowserControlsGuideLastActiveDate";
static NSString * const kBrowserGuideGamepadShownKey = @"BrowserControlsGuideGamepadShown";
static NSString * const kBrowserGuideBuildStampKey = @"BrowserControlsGuideBuildStamp";
static NSTimeInterval const kBrowserGuideReshowInterval = 48.0 * 60.0 * 60.0;

/// The drawing is laid out on a fixed 1920 x 1080 canvas and scaled to the screen.
static CGFloat const kCanvasWidth = 1920.0;
static CGFloat const kCanvasHeight = 1080.0;

typedef NS_ENUM(NSInteger, BrowserCalloutSide) {
    BrowserCalloutSideLeft,
    BrowserCalloutSideRight,
};

@interface BrowserControlsGuideViewController ()
@property (nonatomic) BrowserControlsGuideKind kind;
@property (nonatomic, strong) UIView *canvas;
@property (nonatomic, strong) UIButton *doneButton;
@end

@implementation BrowserControlsGuideViewController

#pragma mark - When to show

+ (BrowserControlsGuideKind)preferredKind {
    for (GCController *controller in GCController.controllers) {
        if (controller.extendedGamepad != nil) {
            return BrowserControlsGuideKindGamepad;
        }
    }
    return BrowserControlsGuideKindRemote;
}

/// Changes with every build: the app executable is relinked, so its modification date moves.
+ (NSString *)currentBuildStamp {
    NSString *path = NSBundle.mainBundle.executablePath;
    NSDate *date = path != nil ? [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil][NSFileModificationDate] : nil;
    return [NSString stringWithFormat:@"%@-%.0f",
            [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"", date.timeIntervalSince1970];
}

+ (BOOL)shouldShowOnLaunch {
    // A new build resets the guide: show both manuals again as on a first launch.
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *stamp = [self currentBuildStamp];
    if (![[defaults stringForKey:kBrowserGuideBuildStampKey] isEqualToString:stamp]) {
        [defaults setObject:stamp forKey:kBrowserGuideBuildStampKey];
        [defaults removeObjectForKey:kBrowserGuideLastActiveDateKey];
        [defaults removeObjectForKey:kBrowserGuideGamepadShownKey];
        return YES;
    }
    NSDate *lastActive = [[NSUserDefaults standardUserDefaults] objectForKey:kBrowserGuideLastActiveDateKey];
    if (![lastActive isKindOfClass:[NSDate class]]) {
        return YES;
    }
    return [[NSDate date] timeIntervalSinceDate:lastActive] > kBrowserGuideReshowInterval;
}

+ (void)markAppActive {
    [[NSUserDefaults standardUserDefaults] setObject:[NSDate date] forKey:kBrowserGuideLastActiveDateKey];
}

+ (BOOL)shouldShowGamepadGuideOnConnect {
    return ![[NSUserDefaults standardUserDefaults] boolForKey:kBrowserGuideGamepadShownKey];
}

+ (void)markGamepadGuideShown {
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kBrowserGuideGamepadShownKey];
}

#pragma mark - Lifecycle

- (instancetype)initWithKind:(BrowserControlsGuideKind)kind {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _kind = kind;
        self.modalPresentationStyle = UIModalPresentationOverFullScreen;
        self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.97];

    self.canvas = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kCanvasWidth, kCanvasHeight)];
    [self.view addSubview:self.canvas];

    if (self.kind == BrowserControlsGuideKindGamepad) {
        [self buildGamepadGuide];
    } else {
        [self buildRemoteGuide];
    }

    self.doneButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.doneButton setTitle:@"Got It" forState:UIControlStateNormal];
    [self.doneButton addTarget:self action:@selector(close) forControlEvents:UIControlEventPrimaryActionTriggered];
    self.doneButton.frame = CGRectMake((kCanvasWidth - 300.0) / 2.0, 990.0, 300.0, 66.0);
    [self.canvas addSubview:self.doneButton];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize size = self.view.bounds.size;
    CGFloat scale = MIN(size.width / kCanvasWidth, size.height / kCanvasHeight);
    self.canvas.transform = CGAffineTransformMakeScale(scale, scale);
    self.canvas.center = CGPointMake(size.width / 2.0, size.height / 2.0);
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    void (^handler)(void) = self.dismissHandler;
    self.dismissHandler = nil;
    if (handler != nil) {
        handler();
    }
}

- (NSArray<id<UIFocusEnvironment>> *)preferredFocusEnvironments {
    return self.doneButton != nil ? @[self.doneButton] : @[];
}

- (void)close {
    [self.presentingViewController dismissViewControllerAnimated:YES completion:nil];
}

- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    for (UIPress *press in presses) {
        if (press.type == UIPressTypeMenu || press.type == UIPressTypePlayPause) {
            [self close];
            return;
        }
    }
    [super pressesEnded:presses withEvent:event];
}

#pragma mark - Drawing helpers

- (UIColor *)strokeColor {
    return [UIColor colorWithWhite:0.75 alpha:1.0];
}

- (UIColor *)accentColor {
    return [UIColor colorWithRed:0.30 green:0.68 blue:1.0 alpha:1.0];
}

- (CAShapeLayer *)addPath:(UIBezierPath *)path fill:(nullable UIColor *)fill stroke:(nullable UIColor *)stroke width:(CGFloat)width {
    CAShapeLayer *layer = [CAShapeLayer layer];
    layer.path = path.CGPath;
    layer.fillColor = fill.CGColor ?: UIColor.clearColor.CGColor;
    layer.strokeColor = stroke.CGColor ?: UIColor.clearColor.CGColor;
    layer.lineWidth = width;
    [self.canvas.layer addSublayer:layer];
    return layer;
}

- (void)addCircleAt:(CGPoint)center radius:(CGFloat)radius fill:(UIColor *)fill {
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:center radius:radius startAngle:0 endAngle:2.0 * M_PI clockwise:YES];
    [self addPath:path fill:fill stroke:[self strokeColor] width:2.0];
}

- (void)addSymbol:(NSString *)text at:(CGPoint)center size:(CGFloat)size {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:UIFontWeightSemibold];
    label.textColor = UIColor.whiteColor;
    label.textAlignment = NSTextAlignmentCenter;
    [label sizeToFit];
    label.center = center;
    [self.canvas addSubview:label];
}

- (void)addTitle:(NSString *)title footer:(NSString *)footer {
    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 50, kCanvasWidth, 70)];
    titleLabel.text = title;
    titleLabel.font = [UIFont systemFontOfSize:56 weight:UIFontWeightBold];
    titleLabel.textColor = UIColor.whiteColor;
    titleLabel.textAlignment = NSTextAlignmentCenter;
    [self.canvas addSubview:titleLabel];

    UILabel *footerLabel = [[UILabel alloc] initWithFrame:CGRectMake(160, 900, kCanvasWidth - 320, 80)];
    footerLabel.text = footer;
    footerLabel.numberOfLines = 2;
    footerLabel.font = [UIFont systemFontOfSize:26 weight:UIFontWeightRegular];
    footerLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
    footerLabel.textAlignment = NSTextAlignmentCenter;
    [self.canvas addSubview:footerLabel];
}

/// A label block on one side of the drawing with a leader line to `anchor` on the device.
- (void)addCalloutTitle:(NSString *)title detail:(NSString *)detail anchor:(CGPoint)anchor side:(BrowserCalloutSide)side labelEdgeX:(CGFloat)edgeX labelY:(CGFloat)labelY {
    CGFloat width = 440.0;
    CGFloat x = side == BrowserCalloutSideLeft ? edgeX - width : edgeX;
    NSTextAlignment alignment = side == BrowserCalloutSideLeft ? NSTextAlignmentRight : NSTextAlignmentLeft;

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(x, labelY - 20.0, width, 36.0)];
    titleLabel.text = title;
    titleLabel.font = [UIFont systemFontOfSize:30 weight:UIFontWeightBold];
    titleLabel.textColor = [self accentColor];
    titleLabel.textAlignment = alignment;
    [self.canvas addSubview:titleLabel];

    UILabel *detailLabel = [[UILabel alloc] initWithFrame:CGRectMake(x, labelY + 16.0, width, 64.0)];
    detailLabel.text = detail;
    detailLabel.numberOfLines = 2;
    detailLabel.font = [UIFont systemFontOfSize:23 weight:UIFontWeightRegular];
    detailLabel.textColor = [UIColor colorWithWhite:0.88 alpha:1.0];
    detailLabel.textAlignment = alignment;
    [detailLabel sizeToFit];
    CGRect frame = detailLabel.frame;
    frame.size.width = width;
    frame.origin.x = x;
    detailLabel.frame = frame;
    [self.canvas addSubview:detailLabel];

    CGFloat gap = 16.0;
    CGPoint start = CGPointMake(side == BrowserCalloutSideLeft ? edgeX + gap : edgeX - gap, labelY);
    CGPoint elbow = CGPointMake(start.x + (side == BrowserCalloutSideLeft ? 40.0 : -40.0), labelY);
    UIBezierPath *line = [UIBezierPath bezierPath];
    [line moveToPoint:start];
    [line addLineToPoint:elbow];
    [line addLineToPoint:anchor];
    [self addPath:line fill:nil stroke:[[self accentColor] colorWithAlphaComponent:0.8] width:2.0];
    [self addCircleDotAt:anchor];
}

- (void)addCircleDotAt:(CGPoint)point {
    UIBezierPath *dot = [UIBezierPath bezierPathWithArcCenter:point radius:7.0 startAngle:0 endAngle:2.0 * M_PI clockwise:YES];
    [self addPath:dot fill:[self accentColor] stroke:UIColor.whiteColor width:2.0];
}

#pragma mark - Siri Remote

- (void)buildRemoteGuide {
    [self addTitle:@"Remote Guide"
            footer:@"In full screen video: Left / Right skip 10 seconds, click pauses or plays, hold click or press Back to leave.\nGo back a page: Quick Menu > Go Back. Leave the app: TV button. Open this guide again: Quick Menu > Usage Guide."];

    UIColor *body = [UIColor colorWithWhite:0.18 alpha:1.0];
    UIColor *button = [UIColor colorWithWhite:0.10 alpha:1.0];
    CGFloat cx = 960.0;

    UIBezierPath *shell = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(cx - 125.0, 125.0, 250.0, 755.0) cornerRadius:60.0];
    [self addPath:shell fill:body stroke:[self strokeColor] width:3.0];

    // Clickpad: an outer ring (the arrow edges) and a touch surface in the middle.
    CGPoint pad = CGPointMake(cx, 320.0);
    [self addCircleAt:pad radius:105.0 fill:button];
    [self addCircleAt:pad radius:48.0 fill:[UIColor colorWithWhite:0.14 alpha:1.0]];
    [self addSymbol:@"▲" at:CGPointMake(cx, 238.0) size:20];
    [self addSymbol:@"▼" at:CGPointMake(cx, 402.0) size:20];
    [self addSymbol:@"◀" at:CGPointMake(cx - 82.0, 320.0) size:20];
    [self addSymbol:@"▶" at:CGPointMake(cx + 82.0, 320.0) size:20];

    CGPoint back = CGPointMake(cx - 60.0, 510.0);
    CGPoint tv = CGPointMake(cx + 60.0, 510.0);
    CGPoint play = CGPointMake(cx - 60.0, 610.0);
    // The microphone (Siri) button is on the right side of the remote, near the top.
    CGPoint mic = CGPointMake(cx + 127.0, 270.0);
    [self addCircleAt:back radius:38.0 fill:button];
    [self addCircleAt:tv radius:38.0 fill:button];
    [self addCircleAt:play radius:38.0 fill:button];
    // Mute: the round button at the bottom left, beside the volume rocker.
    CGPoint mute = CGPointMake(cx - 60.0, 710.0);
    [self addCircleAt:mute radius:38.0 fill:button];
    [self addSymbol:@"🔇" at:mute size:26];
    [self addSymbol:@"‹" at:back size:44];
    [self addSymbol:@"▭" at:tv size:34];
    [self addSymbol:@"▶︎❙❙" at:play size:20];

    UIBezierPath *micButton = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(mic.x - 5.0, mic.y - 40.0, 14.0, 80.0) cornerRadius:7.0];
    [self addPath:micButton fill:button stroke:[self strokeColor] width:2.0];

    UIBezierPath *volume = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(tv.x - 38.0, 580.0, 76.0, 170.0) cornerRadius:38.0];
    [self addPath:volume fill:button stroke:[self strokeColor] width:2.0];
    [self addSymbol:@"+" at:CGPointMake(tv.x, 620.0) size:36];
    [self addSymbol:@"−" at:CGPointMake(tv.x, 710.0) size:36];

    CGFloat leftEdge = 720.0;
    CGFloat rightEdge = 1200.0;
    [self addCalloutTitle:@"Swipe Up / Down"
                   detail:@"Slide on the touch surface to scroll the page"
                   anchor:CGPointMake(cx - 20.0, 280.0) side:BrowserCalloutSideLeft labelEdgeX:leftEdge labelY:200.0];
    [self addCalloutTitle:@"Arrows (press the edges)"
                   detail:@"Move the cursor; hold to speed up. Press Up / Down twice to scroll"
                   anchor:CGPointMake(cx - 82.0, 320.0) side:BrowserCalloutSideLeft labelEdgeX:leftEdge labelY:330.0];
    [self addCalloutTitle:@"Back"
                   detail:@"Search. Closes menus and leaves full screen video"
                   anchor:back side:BrowserCalloutSideLeft labelEdgeX:leftEdge labelY:480.0];
    [self addCalloutTitle:@"Play / Pause"
                   detail:@"Open the Quick Menu"
                   anchor:play side:BrowserCalloutSideLeft labelEdgeX:leftEdge labelY:620.0];

    [self addCalloutTitle:@"Mute"
                   detail:@"Turn TV sound off / on"
                   anchor:mute side:BrowserCalloutSideLeft labelEdgeX:leftEdge labelY:760.0];

    [self addCalloutTitle:@"Microphone (right side)"
                   detail:@"Hold and speak to type into a search field"
                   anchor:CGPointMake(mic.x + 9.0, mic.y) side:BrowserCalloutSideRight labelEdgeX:rightEdge labelY:180.0];
    [self addCalloutTitle:@"Click (short press)"
                   detail:@"Confirm: click the link or button under the cursor"
                   anchor:CGPointMake(cx + 20.0, 320.0) side:BrowserCalloutSideRight labelEdgeX:rightEdge labelY:300.0];
    [self addCalloutTitle:@"Click (long press)"
                   detail:@"Full screen video on / off"
                   anchor:CGPointMake(cx + 10.0, 345.0) side:BrowserCalloutSideRight labelEdgeX:rightEdge labelY:420.0];
    [self addCalloutTitle:@"TV"
                   detail:@"Back to the Apple TV home screen"
                   anchor:tv side:BrowserCalloutSideRight labelEdgeX:rightEdge labelY:540.0];
    [self addCalloutTitle:@"Volume"
                   detail:@"TV volume"
                   anchor:CGPointMake(tv.x, 665.0) side:BrowserCalloutSideRight labelEdgeX:rightEdge labelY:660.0];
}

#pragma mark - Gamepad

- (void)buildGamepadGuide {
    [self addTitle:@"Game Controller Guide"
            footer:@"Switch Pro: use the button with the same letter (A click, B search / close, X Quick Menu, Y full screen).\nIn full screen video the D-pad skips 10 seconds. Open this guide again from Quick Menu > Usage Guide."];

    UIColor *body = [UIColor colorWithWhite:0.18 alpha:1.0];
    UIColor *button = [UIColor colorWithWhite:0.10 alpha:1.0];

    // Triggers and shoulders sit behind the body.
    UIBezierPath *l2 = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(660, 250, 130, 50) cornerRadius:18];
    UIBezierPath *r2 = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(1130, 250, 130, 50) cornerRadius:18];
    UIBezierPath *l1 = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(640, 300, 170, 40) cornerRadius:14];
    UIBezierPath *r1 = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(1110, 300, 170, 40) cornerRadius:14];
    for (UIBezierPath *path in @[l2, r2, l1, r1]) {
        [self addPath:path fill:button stroke:[self strokeColor] width:2.0];
    }
    [self addSymbol:@"L2" at:CGPointMake(725, 272) size:20];
    [self addSymbol:@"R2" at:CGPointMake(1195, 272) size:20];
    [self addSymbol:@"L1" at:CGPointMake(725, 320) size:20];
    [self addSymbol:@"R1" at:CGPointMake(1195, 320) size:20];

    UIBezierPath *shell = [UIBezierPath bezierPath];
    [shell moveToPoint:CGPointMake(700, 330)];
    [shell addLineToPoint:CGPointMake(1220, 330)];
    [shell addQuadCurveToPoint:CGPointMake(1340, 450) controlPoint:CGPointMake(1320, 330)];
    [shell addQuadCurveToPoint:CGPointMake(1290, 760) controlPoint:CGPointMake(1380, 650)];
    [shell addQuadCurveToPoint:CGPointMake(1170, 730) controlPoint:CGPointMake(1230, 810)];
    [shell addQuadCurveToPoint:CGPointMake(1060, 630) controlPoint:CGPointMake(1120, 640)];
    [shell addLineToPoint:CGPointMake(860, 630)];
    [shell addQuadCurveToPoint:CGPointMake(750, 730) controlPoint:CGPointMake(800, 640)];
    [shell addQuadCurveToPoint:CGPointMake(630, 760) controlPoint:CGPointMake(690, 810)];
    [shell addQuadCurveToPoint:CGPointMake(580, 450) controlPoint:CGPointMake(540, 650)];
    [shell addQuadCurveToPoint:CGPointMake(700, 330) controlPoint:CGPointMake(600, 330)];
    [shell closePath];
    [self addPath:shell fill:body stroke:[self strokeColor] width:3.0];

    CGPoint leftStick = CGPointMake(720, 450);
    CGPoint rightStick = CGPointMake(1100, 560);
    CGPoint dpad = CGPointMake(820, 560);
    [self addCircleAt:leftStick radius:50 fill:button];
    [self addCircleAt:leftStick radius:30 fill:[UIColor colorWithWhite:0.22 alpha:1.0]];
    [self addCircleAt:rightStick radius:50 fill:button];
    [self addCircleAt:rightStick radius:30 fill:[UIColor colorWithWhite:0.22 alpha:1.0]];

    UIBezierPath *cross = [UIBezierPath bezierPath];
    [cross appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(dpad.x - 18, dpad.y - 54, 36, 108) cornerRadius:6]];
    [cross appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(dpad.x - 54, dpad.y - 18, 108, 36) cornerRadius:6]];
    cross.usesEvenOddFillRule = NO;
    [self addPath:cross fill:button stroke:[self strokeColor] width:2.0];

    CGPoint face = CGPointMake(1210, 450);
    CGPoint yButton = CGPointMake(face.x, face.y - 52);
    CGPoint xButton = CGPointMake(face.x - 52, face.y);
    CGPoint bButton = CGPointMake(face.x + 52, face.y);
    CGPoint aButton = CGPointMake(face.x, face.y + 52);
    NSArray *faceButtons = @[[NSValue valueWithCGPoint:yButton], [NSValue valueWithCGPoint:xButton],
                             [NSValue valueWithCGPoint:bButton], [NSValue valueWithCGPoint:aButton]];
    NSArray *faceLabels = @[@"Y", @"X", @"B", @"A"];
    for (NSUInteger i = 0; i < faceButtons.count; i++) {
        CGPoint point = [faceButtons[i] CGPointValue];
        [self addCircleAt:point radius:26 fill:button];
        [self addSymbol:faceLabels[i] at:point size:24];
    }

    CGPoint view = CGPointMake(890, 430);
    CGPoint menu = CGPointMake(1030, 430);
    [self addCircleAt:view radius:16 fill:button];
    [self addCircleAt:menu radius:16 fill:button];

    CGFloat leftEdge = 540.0;
    CGFloat rightEdge = 1380.0;
    [self addCalloutTitle:@"L2 / LT (hold)"
                   detail:@"Move the cursor faster"
                   anchor:CGPointMake(690, 272) side:BrowserCalloutSideLeft labelEdgeX:leftEdge labelY:180.0];
    [self addCalloutTitle:@"L1 / LB"
                   detail:@"Go back a page"
                   anchor:CGPointMake(670, 320) side:BrowserCalloutSideLeft labelEdgeX:leftEdge labelY:200.0];
    [self addCalloutTitle:@"Left Stick"
                   detail:@"Move the cursor"
                   anchor:leftStick side:BrowserCalloutSideLeft labelEdgeX:leftEdge labelY:330.0];
    [self addCalloutTitle:@"D-Pad"
                   detail:@"Move the cursor; press Up / Down twice to scroll"
                   anchor:CGPointMake(dpad.x - 40, dpad.y) side:BrowserCalloutSideLeft labelEdgeX:leftEdge labelY:560.0];
    [self addCalloutTitle:@"View / Create / −"
                   detail:@"Short press: Quick Menu. Hold: Game Mode on / off"
                   anchor:view side:BrowserCalloutSideLeft labelEdgeX:leftEdge labelY:700.0];

    [self addCalloutTitle:@"R2 / RT (hold)"
                   detail:@"Move the cursor faster"
                   anchor:CGPointMake(1230, 272) side:BrowserCalloutSideRight labelEdgeX:rightEdge labelY:180.0];
    [self addCalloutTitle:@"R1 / RB"
                   detail:@"Go forward a page"
                   anchor:CGPointMake(1250, 320) side:BrowserCalloutSideRight labelEdgeX:rightEdge labelY:285.0];
    [self addCalloutTitle:@"Y / △"
                   detail:@"Open the Quick Menu"
                   anchor:yButton side:BrowserCalloutSideRight labelEdgeX:rightEdge labelY:385.0];
    [self addCalloutTitle:@"B / ○"
                   detail:@"Search. Closes menus and leaves full screen video"
                   anchor:bButton side:BrowserCalloutSideRight labelEdgeX:rightEdge labelY:480.0];
    [self addCalloutTitle:@"X / □"
                   detail:@"Play the video under the cursor full screen"
                   anchor:xButton side:BrowserCalloutSideRight labelEdgeX:rightEdge labelY:580.0];
    [self addCalloutTitle:@"A / ✕"
                   detail:@"Click / confirm"
                   anchor:aButton side:BrowserCalloutSideRight labelEdgeX:rightEdge labelY:680.0];
    [self addCalloutTitle:@"Right Stick"
                   detail:@"Scroll the page. Press it in (R3): voice search"
                   anchor:rightStick side:BrowserCalloutSideRight labelEdgeX:rightEdge labelY:790.0];
}

@end
