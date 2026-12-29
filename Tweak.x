// 灵动岛AI (Dynamic Island AI)
// Author: Pgg
// iOS 15.0 - 17.3.1, all devices, rootless & roothide
//
// How it works:
// Siri still does the listening and transcription (long-press side button or
// "嘿 Siri"). We observe the recognized text on AFConnection (the SpringBoard
// side connection to assistantd), send it to an OpenAI-compatible chat
// completions endpoint (豆包/火山方舟 by default, GPT or a custom relay),
// and show the answer in a Dynamic Island style overlay window. Devices
// without a Dynamic Island get a simulated pill at the top of the screen.
// This is an overlay, not a Live Activity. Since 1.0.1 the stock Siri UI
// is hidden by default (hideSiriUI) so only the island shows; Siri's
// session still listens/transcribes in the background.
//
// No private headers are needed at compile time: private classes are looked
// up by name and only hooked when they exist, and recognized text is pulled
// out defensively with KVC inside @try/@catch.

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import <math.h>
#import <string.h>
#import <sys/utsname.h>

static NSString *const kDIAPrefsDomain = @"com.pgg.dynamicislandai";
static NSString *const kDIAPrefsChanged = @"com.pgg.dynamicislandai.prefsChanged";

static NSString *const kDIADoubaoBase = @"https://ark.cn-beijing.volces.com/api/v3";
static NSString *const kDIADoubaoModel = @"doubao-1-5-pro-32k-250115";
static NSString *const kDIAOpenAIBase = @"https://api.openai.com/v1";
static NSString *const kDIAOpenAIModel = @"gpt-4o-mini";
static NSString *const kDIADefaultPrompt = @"你是灵动岛里的语音助手，回答简洁口语化。";

#pragma mark - Preferences

// PreferenceLoader writes into the mobile user's preferences domain. Read it
// through CFPreferences first (works regardless of rootless/roothide prefix),
// then fall back to the plist file at the known locations.
static id DIAPrefValue(NSString *key) {
    @try {
        CFPreferencesAppSynchronize((__bridge CFStringRef)kDIAPrefsDomain);
        CFPropertyListRef value = CFPreferencesCopyAppValue(
            (__bridge CFStringRef)key, (__bridge CFStringRef)kDIAPrefsDomain);
        if (value) return CFBridgingRelease(value);
    } @catch (__unused NSException *e) {
    }
    static NSArray<NSString *> *paths = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        paths = @[
            @"/var/mobile/Library/Preferences/com.pgg.dynamicislandai.plist",
            @"/var/jb/var/mobile/Library/Preferences/com.pgg.dynamicislandai.plist",
        ];
    });
    for (NSString *path in paths) {
        NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:path];
        if (prefs[key]) return prefs[key];
    }
    return nil;
}

static BOOL DIAPrefBool(NSString *key, BOOL fallback) {
    id value = DIAPrefValue(key);
    return value ? [value boolValue] : fallback;
}

static double DIAPrefDouble(NSString *key, double fallback) {
    id value = DIAPrefValue(key);
    return value ? [value doubleValue] : fallback;
}

static NSString *DIAPrefString(NSString *key, NSString *fallback) {
    id value = DIAPrefValue(key);
    if ([value isKindOfClass:[NSString class]]) {
        NSString *trimmed = [value stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length) return trimmed;
    }
    return fallback;
}

static BOOL DIAEnabled(void) { return DIAPrefBool(@"enabled", YES); }
static BOOL DIAIntercept(void) { return DIAPrefBool(@"interceptSiri", YES); }
static BOOL DIAHideSiriUI(void) { return DIAPrefBool(@"hideSiriUI", YES); }

// Hiding the stock Siri UI only applies while the tweak is actually
// answering through the island.
static BOOL DIAHideSiriUIActive(void) {
    return DIAEnabled() && DIAIntercept() && DIAHideSiriUI();
}

// Resolve provider preset vs. user overrides. The settings fields ship with
// the 豆包 defaults filled in, so when the provider is switched we treat the
// other preset's known default as "not overridden" and swap it. Anything the
// user typed themselves always wins. 自定义 uses the fields exactly as-is.
static void DIAResolveEndpoint(NSString **baseOut, NSString **modelOut) {
    NSString *provider = DIAPrefString(@"provider", @"doubao");
    NSString *base = DIAPrefString(@"baseURL", @"");
    NSString *model = DIAPrefString(@"model", @"");

    if ([provider isEqualToString:@"openai"]) {
        if (!base.length || [base isEqualToString:kDIADoubaoBase]) base = kDIAOpenAIBase;
        if (!model.length || [model isEqualToString:kDIADoubaoModel]) model = kDIAOpenAIModel;
    } else if ([provider isEqualToString:@"custom"]) {
        if (!base.length) base = kDIADoubaoBase;
        if (!model.length) model = kDIADoubaoModel;
    } else { // doubao (default)
        if (!base.length || [base isEqualToString:kDIAOpenAIBase]) base = kDIADoubaoBase;
        if (!model.length || [model isEqualToString:kDIAOpenAIModel]) model = kDIADoubaoModel;
    }
    if (baseOut) *baseOut = base;
    if (modelOut) *modelOut = model;
}

#pragma mark - Island overlay UI

typedef NS_ENUM(NSInteger, DIAState) {
    DIAStateHidden = 0,
    DIAStateListening,
    DIAStateThinking,
    DIAStateAnswer,
    DIAStateError,
};

@class DIAIslandView;

// Passthrough window: only the island itself receives touches, everything
// else falls through to SpringBoard / the app underneath.
@interface DIAIslandWindow : UIWindow
@property (nonatomic, weak) UIView *islandView;
@end

@implementation DIAIslandWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.islandView || self.islandView.hidden) return nil;
    CGPoint inIsland = [self convertPoint:point toView:self.islandView];
    if ([self.islandView pointInside:inIsland withEvent:event]) {
        return [self.islandView hitTest:inIsland withEvent:event] ?: self.islandView;
    }
    return nil;
}
@end

@interface DIAIslandView : UIView
@property (nonatomic, strong) UIView *dotView;
@property (nonatomic, strong) NSMutableArray<UIView *> *bars;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *questionLabel;
@property (nonatomic, strong) UITextView *answerView;
@end

@implementation DIAIslandView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = [UIColor blackColor];
    self.layer.cornerRadius = 28;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.masksToBounds = YES;
    self.layer.borderWidth = 0.5;
    self.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.14].CGColor;
    self.layer.shadowColor = [UIColor blackColor].CGColor;
    self.layer.shadowOpacity = 0.35;
    self.layer.shadowRadius = 18;
    self.layer.shadowOffset = CGSizeMake(0, 6);
    // Shadow needs masksToBounds off; the black fill + radius still clip the
    // corners visually because subviews are inset.
    self.layer.masksToBounds = NO;

    _dotView = [[UIView alloc] initWithFrame:CGRectMake(18, 16, 10, 10)];
    _dotView.backgroundColor = [UIColor colorWithRed:0.35 green:0.75 blue:1 alpha:1];
    _dotView.layer.cornerRadius = 5;
    [self addSubview:_dotView];

    _bars = [NSMutableArray array];
    NSArray<UIColor *> *barColors = @[
        [UIColor colorWithRed:0.35 green:0.75 blue:1 alpha:1],
        [UIColor colorWithRed:0.55 green:0.55 blue:1 alpha:1],
        [UIColor colorWithRed:0.85 green:0.45 blue:1 alpha:1],
        [UIColor colorWithRed:1 green:0.55 blue:0.75 alpha:1],
        [UIColor colorWithRed:1 green:0.75 blue:0.45 alpha:1],
    ];
    for (NSInteger i = 0; i < 5; i++) {
        UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(36 + i * 7, 13, 4, 16)];
        bar.backgroundColor = barColors[i];
        bar.layer.cornerRadius = 2;
        [self addSubview:bar];
        [_bars addObject:bar];
    }

    _statusLabel = [[UILabel alloc] init];
    _statusLabel.font = [UIFont boldSystemFontOfSize:15];
    _statusLabel.textColor = [UIColor whiteColor];
    [self addSubview:_statusLabel];

    _questionLabel = [[UILabel alloc] init];
    _questionLabel.font = [UIFont systemFontOfSize:13];
    _questionLabel.textColor = [UIColor colorWithWhite:1 alpha:0.55];
    _questionLabel.numberOfLines = 2;
    [self addSubview:_questionLabel];

    _answerView = [[UITextView alloc] init];
    _answerView.backgroundColor = [UIColor clearColor];
    _answerView.textColor = [UIColor whiteColor];
    _answerView.font = [UIFont systemFontOfSize:16];
    _answerView.editable = NO;
    _answerView.selectable = NO;
    _answerView.showsVerticalScrollIndicator = NO;
    _answerView.textContainerInset = UIEdgeInsetsZero;
    _answerView.textContainer.lineFragmentPadding = 0;
    [self addSubview:_answerView];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    self.layer.cornerRadius = MIN(28, h / 2);
    self.dotView.frame = CGRectMake(18, 16, 10, 10);
    for (NSInteger i = 0; i < (NSInteger)self.bars.count; i++) {
        self.bars[i].frame = CGRectMake(36 + i * 7, 13, 4, 16);
    }
    self.statusLabel.frame = CGRectMake(78, 9, w - 96, 24);
    CGFloat y = 36;
    if (!self.questionLabel.hidden && self.questionLabel.text.length) {
        CGFloat qh = MIN(36, [self.questionLabel sizeThatFits:
            CGSizeMake(w - 36, CGFLOAT_MAX)].height);
        self.questionLabel.frame = CGRectMake(18, y, w - 36, qh);
        y += qh + 4;
    } else {
        self.questionLabel.frame = CGRectMake(18, y, w - 36, 0);
    }
    self.answerView.frame = CGRectMake(18, y, w - 36, MAX(0, h - y - 14));
}

- (void)startBars {
    [self stopBars];
    for (NSInteger i = 0; i < (NSInteger)self.bars.count; i++) {
        CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"transform.scale.y"];
        anim.fromValue = @0.35;
        anim.toValue = @1.0;
        anim.duration = 0.32 + i * 0.07;
        anim.autoreverses = YES;
        anim.repeatCount = HUGE_VALF;
        anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.bars[i].layer addAnimation:anim forKey:@"dia.wave"];
    }
}

- (void)stopBars {
    for (UIView *bar in self.bars) {
        [bar.layer removeAnimationForKey:@"dia.wave"];
        bar.transform = CGAffineTransformIdentity;
    }
}
@end

#pragma mark - Controller

@interface DIAController : NSObject
+ (instancetype)shared;
- (void)showListening;
- (void)dismissListeningIfNeeded;
- (void)dismiss;
- (void)askQuestion:(NSString *)question;
// Stock Siri UI hiding (1.0.1)
- (void)startHideScan;
- (void)stopHideScanRestoring:(BOOL)restore;
- (void)hideSiriView:(UIView *)view;
- (void)siriDismissed;
- (void)hidePrefsChanged;
@end

@interface DIAController ()
@property (nonatomic, strong) DIAIslandWindow *window;
@property (nonatomic, strong) DIAIslandView *island;
@property (nonatomic, assign) DIAState state;
@property (nonatomic, strong) NSTimer *dismissTimer;
@property (nonatomic, strong) AVSpeechSynthesizer *synthesizer;
@property (nonatomic, copy) NSString *lastQuestion;
@property (nonatomic, assign) NSTimeInterval lastQuestionAt;
@property (nonatomic, copy) NSString *currentAnswer;
@property (nonatomic, assign) NSUInteger generation;
@property (nonatomic, strong) NSTimer *hideScanTimer;
@property (nonatomic, strong) NSDate *hideScanUntil;
@property (nonatomic, assign) NSUInteger hideScanTicks;
// Views we hid, with their original alpha/hidden/interaction so they can
// be restored if hiding is switched off mid-session. Weak keys: Siri's
// hierarchy is torn down on dismissal and entries vanish with it.
@property (nonatomic, strong) NSMapTable<UIView *, NSDictionary *> *hiddenSiriViews;
@end

@implementation DIAController

+ (instancetype)shared {
    static DIAController *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[self alloc] init]; });
    return shared;
}

- (void)ensureWindow {
    if (self.window) return;
    CGRect bounds = [UIScreen mainScreen].bounds;
    DIAIslandWindow *window = [[DIAIslandWindow alloc] initWithFrame:bounds];
    window.windowLevel = UIWindowLevelStatusBar + 100;
    window.backgroundColor = [UIColor clearColor];
    window.userInteractionEnabled = YES;
    // Attach to the active scene when there is one (iOS 15+ SpringBoard).
    @try {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]] &&
                scene.activationState == UISceneActivationStateForegroundActive) {
                window.windowScene = (UIWindowScene *)scene;
                break;
            }
        }
    } @catch (__unused NSException *e) {
    }

    DIAIslandView *island = [[DIAIslandView alloc] initWithFrame:CGRectZero];
    island.alpha = 0;
    [window addSubview:island];
    window.islandView = island;

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(islandTapped)];
    [island addGestureRecognizer:tap];
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(islandLongPressed:)];
    [island addGestureRecognizer:press];

    self.window = window;
    self.island = island;
}

- (CGFloat)safeTop {
    CGFloat top = 0;
    @try {
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            if (w == self.window) continue;
            top = MAX(top, w.safeAreaInsets.top);
        }
    } @catch (__unused NSException *e) {
    }
    return top;
}

- (BOOL)hasDynamicIsland {
    // Dynamic Island iPhones report a ~59pt top safe area; notch models are
    // 47/50pt and home-button / iPad models are lower. SpringBoard's own
    // windows do not always report a useful safe area, so also match the
    // known Dynamic Island models that can run iOS 15.0-17.3.1
    // (14 Pro/Max, 15/15 Plus/15 Pro/15 Pro Max).
    if ([self safeTop] >= 54) return YES;
    struct utsname info;
    if (uname(&info) != 0) return NO;
    static const char *islandModels[] = {
        "iPhone15,2", "iPhone15,3", "iPhone15,4", "iPhone15,5",
        "iPhone16,1", "iPhone16,2",
    };
    for (size_t i = 0; i < sizeof(islandModels) / sizeof(islandModels[0]); i++) {
        if (strcmp(info.machine, islandModels[i]) == 0) return YES;
    }
    return NO;
}

- (CGRect)frameForState:(DIAState)state {
    CGRect screen = [UIScreen mainScreen].bounds;
    CGFloat screenW = CGRectGetWidth(screen);
    BOOL islandDevice = [self hasDynamicIsland];
    CGFloat topY = islandDevice ? 11 : ([self safeTop] > 20 ? [self safeTop] + 6 : 12);

    CGFloat width, height;
    switch (state) {
        case DIAStateListening:
            width = MIN(screenW - 80, 240);
            height = 44;
            break;
        case DIAStateThinking:
            width = MIN(screenW - 40, 320);
            height = self.island.questionLabel.text.length ? 96 : 64;
            break;
        case DIAStateAnswer:
        case DIAStateError: {
            width = MIN(screenW - 24, 360);
            CGFloat textW = width - 36;
            CGFloat answerH = [self.island.answerView sizeThatFits:
                CGSizeMake(textW, CGFLOAT_MAX)].height;
            CGFloat questionH = 0;
            if (!self.island.questionLabel.hidden &&
                self.island.questionLabel.text.length) {
                questionH = MIN(36, [self.island.questionLabel sizeThatFits:
                    CGSizeMake(textW, CGFLOAT_MAX)].height) + 4;
            }
            height = 36 + questionH + answerH + 14;
            height = MAX(92, MIN(height, 260));
            break;
        }
        default:
            width = islandDevice ? 126 : 150;
            height = islandDevice ? 37 : 36;
            break;
    }
    return CGRectMake((screenW - width) / 2, topY, width, height);
}

- (void)presentState:(DIAState)state {
    [self ensureWindow];
    self.state = state;
    self.window.hidden = NO;
    // Start from the collapsed pill so the expansion reads as the island
    // growing, then spring to the target size.
    if (self.island.alpha < 0.05) {
        self.island.frame = [self frameForState:DIAStateHidden];
        self.island.alpha = 1;
    }
    CGRect target = [self frameForState:state];
    [UIView animateWithDuration:0.55 delay:0
        usingSpringWithDamping:0.78 initialSpringVelocity:0.4
        options:UIViewAnimationOptionAllowUserInteraction |
                UIViewAnimationOptionBeginFromCurrentState
        animations:^{
            self.island.frame = target;
            [self.island layoutIfNeeded];
        } completion:nil];
}

- (void)scheduleDismissAfter:(NSTimeInterval)seconds {
    [self.dismissTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.dismissTimer = [NSTimer scheduledTimerWithTimeInterval:seconds
        repeats:NO block:^(__unused NSTimer *timer) {
            [weakSelf dismiss];
        }];
}

#pragma mark - Hiding the stock Siri UI

// We never block Siri's presentation or session: listening and
// transcription keep working exactly as stock, only the visuals (orb,
// answer cards, Siri's own voice via _handleCommand) are suppressed so
// the island is the only thing on screen.

- (void)hideSiriView:(UIView *)view {
    if (!view || view == self.island) return;
    @try {
        if (!self.hiddenSiriViews) {
            self.hiddenSiriViews = [NSMapTable weakToStrongObjectsMapTable];
        }
        if (![self.hiddenSiriViews objectForKey:view]) {
            [self.hiddenSiriViews setObject:@{
                @"alpha": @(view.alpha),
                @"hidden": @(view.hidden),
                @"interaction": @(view.userInteractionEnabled),
            } forKey:view];
        }
        view.alpha = 0;
        view.hidden = YES;
        view.userInteractionEnabled = NO;
    } @catch (__unused NSException *e) {
    }
}

- (void)restoreHiddenSiriViews {
    @try {
        for (UIView *view in [[self.hiddenSiriViews keyEnumerator] allObjects]) {
            NSDictionary *original = [self.hiddenSiriViews objectForKey:view];
            if (!original) continue;
            view.alpha = [original[@"alpha"] doubleValue];
            view.hidden = [original[@"hidden"] boolValue];
            view.userInteractionEnabled = [original[@"interaction"] boolValue];
        }
    } @catch (__unused NSException *e) {
    }
    [self.hiddenSiriViews removeAllObjects];
}

- (BOOL)isSiriClassName:(NSString *)className {
    NSString *lower = className.lowercaseString;
    return [lower containsString:@"siri"] ||
           [lower containsString:@"assistant"] ||
           [lower containsString:@"suic"] ||
           [lower containsString:@"afui"];
}

- (void)scanAndHideSiriViews {
    @try {
        for (UIWindow *window in [UIApplication sharedApplication].windows) {
            if (window == self.window) continue;
            if ([window isKindOfClass:[DIAIslandWindow class]]) continue;
            // Iterative walk; a matched Siri subtree is hidden whole and
            // not descended into. The window itself is never hidden.
            NSMutableArray<UIView *> *stack =
                [NSMutableArray arrayWithArray:window.subviews];
            while (stack.count) {
                UIView *view = stack.lastObject;
                [stack removeLastObject];
                if (view == self.island) continue;
                if ([self isSiriClassName:NSStringFromClass([view class])]) {
                    [self hideSiriView:view];
                } else {
                    [stack addObjectsFromArray:view.subviews];
                }
            }
        }
    } @catch (__unused NSException *e) {
    }
}

- (void)startHideScan {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!DIAHideSiriUIActive()) return;
        NSDate *until = [NSDate dateWithTimeIntervalSinceNow:20];
        if (!self.hideScanUntil ||
            [until compare:self.hideScanUntil] == NSOrderedDescending) {
            self.hideScanUntil = until;
        }
        [self scanAndHideSiriViews];
        if (self.hideScanTimer) return;
        __weak typeof(self) weakSelf = self;
        self.hideScanTimer = [NSTimer scheduledTimerWithTimeInterval:0.1
            repeats:YES block:^(__unused NSTimer *timer) {
                DIAController *strongSelf = weakSelf;
                if (!strongSelf) return;
                // Re-check prefs about twice a second so turning the
                // switch off mid-session stops and restores promptly,
                // without reading preferences on every tick.
                if (++strongSelf.hideScanTicks % 5 == 0 &&
                    !DIAHideSiriUIActive()) {
                    [strongSelf stopHideScanRestoring:YES];
                    return;
                }
                if (strongSelf.hideScanUntil &&
                    [[NSDate date] compare:strongSelf.hideScanUntil] ==
                        NSOrderedDescending) {
                    // Timed out: stop scanning but leave views hidden;
                    // Siri's hierarchy is torn down on dismissal.
                    [strongSelf stopHideScanRestoring:NO];
                    return;
                }
                [strongSelf scanAndHideSiriViews];
            }];
    });
}

- (void)stopHideScanRestoring:(BOOL)restore {
    [self.hideScanTimer invalidate];
    self.hideScanTimer = nil;
    self.hideScanUntil = nil;
    self.hideScanTicks = 0;
    if (restore) [self restoreHiddenSiriViews];
}

// Answer is on the island: keep sweeping briefly for late Siri cards,
// then stop.
- (void)finishHideScanAfterAnswer {
    if (!self.hideScanTimer) return;
    self.hideScanUntil = [NSDate dateWithTimeIntervalSinceNow:2];
}

- (void)siriDismissed {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self stopHideScanRestoring:NO];
        if (self.state == DIAStateListening) [self dismiss];
        // Restore after the dismissal animation so stock UI does not
        // flash back on screen while Siri is going away. If a new Siri
        // session started in the meantime (scan running again), leave
        // the views hidden for that session.
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!weakSelf.hideScanTimer) {
                [weakSelf restoreHiddenSiriViews];
            }
        });
    });
}

- (void)hidePrefsChanged {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!DIAHideSiriUIActive()) [self stopHideScanRestoring:YES];
    });
}

- (void)dismiss {
    // Island going away stops the sweep; hidden Siri views stay hidden
    // until Siri itself dismisses (restoring here would flash stock UI).
    [self stopHideScanRestoring:NO];
    [self.dismissTimer invalidate];
    self.dismissTimer = nil;
    [self.synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
    self.state = DIAStateHidden;
    self.generation++; // ignore any in-flight answer
    [self.island stopBars];
    CGRect collapsed = [self frameForState:DIAStateHidden];
    [UIView animateWithDuration:0.4 delay:0
        usingSpringWithDamping:0.85 initialSpringVelocity:0.2
        options:UIViewAnimationOptionBeginFromCurrentState
        animations:^{
            self.island.frame = collapsed;
            self.island.alpha = 0;
        } completion:^(__unused BOOL finished) {
            if (self.state == DIAStateHidden) self.window.hidden = YES;
        }];
}

- (void)islandTapped {
    [self dismiss];
}

- (void)islandLongPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    if (!self.currentAnswer.length) return;
    [UIPasteboard generalPasteboard].string = self.currentAnswer;
    UIImpactFeedbackGenerator *haptic =
        [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [haptic impactOccurred];
    NSString *previous = self.island.statusLabel.text;
    self.island.statusLabel.text = @"已复制回答";
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
            if (weakSelf.state == DIAStateAnswer) {
                weakSelf.island.statusLabel.text = previous;
            }
        });
}

- (void)showListening {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!DIAEnabled() || !DIAIntercept()) return;
        if (self.state == DIAStateThinking || self.state == DIAStateAnswer) return;
        [self ensureWindow];
        self.island.statusLabel.text = @"正在听…";
        self.island.questionLabel.text = nil;
        self.island.questionLabel.hidden = YES;
        self.island.answerView.text = nil;
        self.currentAnswer = nil;
        [self presentState:DIAStateListening];
        [self startHideScan];
        [self.island startBars];
        [self scheduleDismissAfter:20]; // Siri gave up / nothing recognized
    });
}

- (void)dismissListeningIfNeeded {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.state == DIAStateListening) [self dismiss];
    });
}

- (void)showThinking:(NSString *)question {
    [self ensureWindow];
    self.island.statusLabel.text = @"思考中…";
    BOOL showQ = DIAPrefBool(@"showQuestion", YES);
    self.island.questionLabel.text = showQ ? question : nil;
    self.island.questionLabel.hidden = !showQ;
    self.island.answerView.text = nil;
    [self presentState:DIAStateThinking];
    [self.island startBars];
    [self.dismissTimer invalidate];
}

- (void)showAnswer:(NSString *)answer question:(NSString *)question isError:(BOOL)isError {
    [self ensureWindow];
    self.island.statusLabel.text = isError ? @"出错了" : @"灵动岛AI";
    BOOL showQ = DIAPrefBool(@"showQuestion", YES);
    self.island.questionLabel.text = showQ ? question : nil;
    self.island.questionLabel.hidden = !showQ;
    self.island.answerView.text = answer;
    self.currentAnswer = isError ? nil : answer;
    [self presentState:isError ? DIAStateError : DIAStateAnswer];
    [self finishHideScanAfterAnswer];
    [self.island stopBars];
    [self.island.answerView setContentOffset:CGPointZero animated:NO];

    double seconds = DIAPrefDouble(@"autoDismissSeconds", 10);
    seconds = MAX(3, MIN(seconds, 30));
    [self scheduleDismissAfter:seconds];

    if (!isError && DIAPrefBool(@"speakAnswer", YES) && answer.length) {
        if (!self.synthesizer) self.synthesizer = [[AVSpeechSynthesizer alloc] init];
        [self.synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
        AVSpeechUtterance *utterance =
            [AVSpeechUtterance speechUtteranceWithString:answer];
        utterance.voice = [AVSpeechSynthesisVoice voiceWithLanguage:@"zh-CN"];
        utterance.rate = 0.52;
        [self.synthesizer speakUtterance:utterance];
    }
}

- (void)askQuestion:(NSString *)rawQuestion {
    NSString *question = [rawQuestion stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!question.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!DIAEnabled()) return;
        [self startHideScan];
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if ([question isEqualToString:self.lastQuestion] &&
            now - self.lastQuestionAt < 3) {
            return; // same recognition delivered twice
        }
        self.lastQuestion = question;
        self.lastQuestionAt = now;
        NSUInteger generation = ++self.generation;

        [self showThinking:question];

        NSString *apiKey = DIAPrefString(@"apiKey", @"");
        if (!apiKey.length) {
            [self showAnswer:@"请先在「设置 → 灵动岛AI」里填 API Key，豆包、GPT 或中转站的都可以。"
                    question:question isError:YES];
            return;
        }

        NSString *base = nil, *model = nil;
        DIAResolveEndpoint(&base, &model);
        NSString *endpoint = base;
        while ([endpoint hasSuffix:@"/"]) {
            endpoint = [endpoint substringToIndex:endpoint.length - 1];
        }
        if (![endpoint hasSuffix:@"/chat/completions"]) {
            endpoint = [endpoint stringByAppendingString:@"/chat/completions"];
        }
        NSURL *url = [NSURL URLWithString:endpoint];
        if (!url) {
            [self showAnswer:@"接口地址不对，去设置里检查一下 Base URL。"
                    question:question isError:YES];
            return;
        }

        NSString *prompt = DIAPrefString(@"systemPrompt", kDIADefaultPrompt);
        NSDictionary *payload = @{
            @"model": model ?: @"",
            @"messages": @[
                @{@"role": @"system", @"content": prompt},
                @{@"role": @"user", @"content": question},
            ],
            @"temperature": @0.7,
            @"stream": @NO,
        };
        NSError *jsonError = nil;
        NSData *body = [NSJSONSerialization dataWithJSONObject:payload
                                                       options:0 error:&jsonError];
        if (!body) {
            [self showAnswer:@"请求组装失败，再试一次。" question:question isError:YES];
            return;
        }

        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
        request.HTTPMethod = @"POST";
        request.timeoutInterval = 60;
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [request setValue:[NSString stringWithFormat:@"Bearer %@", apiKey]
       forHTTPHeaderField:@"Authorization"];
        request.HTTPBody = body;

        __weak typeof(self) weakSelf = self;
        NSURLSessionDataTask *task = [[NSURLSession sharedSession]
            dataTaskWithRequest:request
            completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    DIAController *strongSelf = weakSelf;
                    if (!strongSelf || generation != strongSelf.generation) return;
                    if (error) {
                        [strongSelf showAnswer:[NSString stringWithFormat:
                            @"网络请求失败：%@", error.localizedDescription ?: @"未知错误"]
                                question:question isError:YES];
                        return;
                    }
                    NSInteger status = [(NSHTTPURLResponse *)response statusCode];
                    id json = data.length
                        ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil]
                        : nil;
                    NSString *answer = nil;
                    NSString *serverMessage = nil;
                    if ([json isKindOfClass:[NSDictionary class]]) {
                        NSDictionary *root = (NSDictionary *)json;
                        id choices = root[@"choices"];
                        if ([choices isKindOfClass:[NSArray class]] &&
                            [(NSArray *)choices count] &&
                            [[(NSArray *)choices firstObject]
                                isKindOfClass:[NSDictionary class]]) {
                            NSDictionary *firstChoice =
                                (NSDictionary *)[(NSArray *)choices firstObject];
                            id message = firstChoice[@"message"];
                            if ([message isKindOfClass:[NSDictionary class]]) {
                                id content = [(NSDictionary *)message objectForKey:@"content"];
                                if ([content isKindOfClass:[NSString class]]) {
                                    answer = content;
                                } else if ([content isKindOfClass:[NSArray class]]) {
                                    NSMutableString *joined = [NSMutableString string];
                                    for (id part in (NSArray *)content) {
                                        if ([part isKindOfClass:[NSDictionary class]]) {
                                            id partText = [(NSDictionary *)part
                                                objectForKey:@"text"];
                                            if ([partText isKindOfClass:[NSString class]]) {
                                                [joined appendString:partText];
                                            }
                                        }
                                    }
                                    answer = joined;
                                }
                            }
                        }
                        id errObj = root[@"error"];
                        if ([errObj isKindOfClass:[NSDictionary class]]) {
                            id errMessage = [(NSDictionary *)errObj
                                objectForKey:@"message"];
                            if ([errMessage isKindOfClass:[NSString class]]) {
                                serverMessage = errMessage;
                            }
                        }
                    }
                    answer = [answer stringByTrimmingCharactersInSet:
                        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    if (status >= 200 && status < 300 && answer.length) {
                        [strongSelf showAnswer:answer question:question isError:NO];
                    } else {
                        NSString *detail = serverMessage.length
                            ? serverMessage
                            : (answer.length ? answer : @"服务器没有返回内容");
                        if (detail.length > 160) {
                            detail = [[detail substringToIndex:160]
                                stringByAppendingString:@"…"];
                        }
                        [strongSelf showAnswer:[NSString stringWithFormat:
                            @"请求失败（HTTP %ld）：%@\n检查一下 API Key、模型名和接口地址。",
                            (long)status, detail]
                                question:question isError:YES];
                    }
                });
            }];
        [task resume];
    });
}

@end

#pragma mark - Recognized text extraction

static BOOL DIAIsCJK(unichar c) {
    return (c >= 0x4E00 && c <= 0x9FFF) || (c >= 0x3400 && c <= 0x4DBF);
}

static void DIAAppendToken(NSMutableString *result, NSString *token) {
    if (!token.length) return;
    if (result.length) {
        unichar last = [result characterAtIndex:result.length - 1];
        unichar first = [token characterAtIndex:0];
        BOOL needsSpace = !DIAIsCJK(last) && !DIAIsCJK(first) &&
            last != ' ' && first != ' ';
        if (needsSpace) [result appendString:@" "];
    }
    [result appendString:token];
}

// SASSpeechRecognized -> recognition.phrases[].interpretations[].tokens[].text
// Only the first interpretation of each phrase is used; the rest are
// alternates and would duplicate the sentence.
static NSString *DIAExtractRecognizedText(id speechRecognized) {
    if (!speechRecognized) return nil;
    if ([speechRecognized isKindOfClass:[NSString class]]) return speechRecognized;
    @try {
        id recognition = [speechRecognized valueForKey:@"recognition"];
        id phrases = recognition ? [recognition valueForKey:@"phrases"] : nil;
        if ([phrases isKindOfClass:[NSArray class]] && [phrases count]) {
            NSMutableString *result = [NSMutableString string];
            for (id phrase in phrases) {
                id interpretations = [phrase valueForKey:@"interpretations"];
                if (![interpretations isKindOfClass:[NSArray class]] ||
                    ![interpretations count]) continue;
                id tokens = [[(NSArray *)interpretations firstObject]
                    valueForKey:@"tokens"];
                if (![tokens isKindOfClass:[NSArray class]]) continue;
                for (id token in tokens) {
                    id text = [token valueForKey:@"text"];
                    if ([text isKindOfClass:[NSString class]]) {
                        DIAAppendToken(result, text);
                    }
                }
            }
            NSString *trimmed = [result stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (trimmed.length) return trimmed;
        }
        // Fallbacks for other iOS versions / object shapes.
        for (NSString *key in @[@"utterance", @"recognizedText", @"text",
                                @"transcription", @"bestTranscription"]) {
            id value = nil;
            @try { value = [speechRecognized valueForKey:key]; }
            @catch (__unused NSException *e) { value = nil; }
            if ([value isKindOfClass:[NSString class]] && [value length]) {
                return value;
            }
        }
    } @catch (__unused NSException *e) {
    }
    return nil;
}

#pragma mark - Hooks

%group DIAAFConnection
%hook AFConnection

// Voice path: Siri has transcribed the sentence. We always call %orig so
// Siri's own pipeline keeps working; our island answers alongside it.
- (void)_tellSpeechDelegateSpeechRecognized:(id)speechRecognized {
    %orig;
    if (!DIAEnabled() || !DIAIntercept()) return;
    NSString *text = DIAExtractRecognizedText(speechRecognized);
    if (text.length) [[DIAController shared] askQuestion:text];
}

// Siri's own answer cards and voice arrive as commands on this
// connection. While hiding, swallow them (answering the reply block so
// assistantd does not wait) so stock Siri UI/TTS never overlaps the
// island. The session itself is untouched: listening/transcription and
// the recognized-text hook above keep working.
- (void)_handleCommand:(id)command reply:(id)reply {
    if (DIAHideSiriUIActive()) {
        if (reply) {
            @try {
                void (^replyBlock)(void) = (void (^)(void))reply;
                replyBlock();
            } @catch (__unused NSException *e) {
            }
        }
        return;
    }
    %orig;
}

// Type to Siri path: the typed text starts here, so swallowing it stops the
// native request entirely and only the AI answers.
- (void)startRequestWithText:(id)text {
    if (DIAEnabled() && DIAIntercept() &&
        [text isKindOfClass:[NSString class]] && [text length]) {
        [[DIAController shared] askQuestion:text];
        return;
    }
    %orig;
}

%end
%end

%group DIAAssistant
%hook SBAssistantController

// Siri is presenting (long-press side button / "嘿 Siri"): show the
// listening pill and start hiding the stock Siri UI. Observe only: the
// presentation and session proceed so Siri still listens/transcribes.
- (void)siriPresentation:(id)presentation
    requestsPresentationWithOptions:(id)options
    withHandler:(id)handler {
    %orig;
    if (DIAEnabled() && DIAIntercept()) {
        [[DIAController shared] showListening];
    }
}

- (void)siriPresentation:(id)presentation
    requestsDismissalWithOptions:(id)options
    withHandler:(id)handler {
    %orig;
    [[DIAController shared] siriDismissed];
}

%end
%end

// Siri view controllers: hide their whole view as soon as it appears.
// One group per class so a class missing on some iOS version is simply
// never initialized. (Written out per class: %orig inside a #define
// macro is not reliably expanded by Logos.)
%group DIASiriPresentationVC
%hook SiriPresentationSpringBoardMainScreenViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (DIAHideSiriUIActive()) {
        [[DIAController shared] hideSiriView:((UIViewController *)self).view];
    }
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (DIAHideSiriUIActive()) {
        [[DIAController shared] hideSiriView:((UIViewController *)self).view];
    }
}
- (void)viewDidLayoutSubviews {
    %orig;
    if (DIAHideSiriUIActive()) {
        [[DIAController shared] hideSiriView:((UIViewController *)self).view];
    }
}
%end
%end

%group DIAAFUISiriVC
%hook AFUISiriViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (DIAHideSiriUIActive()) {
        [[DIAController shared] hideSiriView:((UIViewController *)self).view];
    }
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (DIAHideSiriUIActive()) {
        [[DIAController shared] hideSiriView:((UIViewController *)self).view];
    }
}
- (void)viewDidLayoutSubviews {
    %orig;
    if (DIAHideSiriUIActive()) {
        [[DIAController shared] hideSiriView:((UIViewController *)self).view];
    }
}
%end
%end

%group DIASUICOrb
%hook SUICOrbView
- (void)didMoveToWindow {
    %orig;
    if (DIAHideSiriUIActive()) {
        [[DIAController shared] hideSiriView:(UIView *)self];
    }
}
- (void)layoutSubviews {
    %orig;
    if (DIAHideSiriUIActive()) {
        [[DIAController shared] hideSiriView:(UIView *)self];
    }
}
%end
%end

%group DIASiriUIOrb
%hook SiriUIOrbView
- (void)didMoveToWindow {
    %orig;
    if (DIAHideSiriUIActive()) {
        [[DIAController shared] hideSiriView:(UIView *)self];
    }
}
- (void)layoutSubviews {
    %orig;
    if (DIAHideSiriUIActive()) {
        [[DIAController shared] hideSiriView:(UIView *)self];
    }
}
%end
%end

static void DIAPrefsChangedCallback(CFNotificationCenterRef center, void *observer,
                                    CFStringRef name, const void *object,
                                    CFDictionaryRef userInfo) {
    // Preferences are read fresh on every use; nothing cached to reload.
    // If the tweak was just switched off, take the island down.
    [[DIAController shared] hidePrefsChanged];
    if (!DIAEnabled()) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[DIAController shared] dismiss];
        });
    }
}

%ctor {
    @autoreleasepool {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), NULL,
            DIAPrefsChangedCallback, (__bridge CFStringRef)kDIAPrefsChanged,
            NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        if (NSClassFromString(@"AFConnection")) {
            %init(DIAAFConnection);
        }
        if (NSClassFromString(@"SBAssistantController")) {
            %init(DIAAssistant);
        }
        if (NSClassFromString(
                @"SiriPresentationSpringBoardMainScreenViewController")) {
            %init(DIASiriPresentationVC);
        }
        if (NSClassFromString(@"AFUISiriViewController")) {
            %init(DIAAFUISiriVC);
        }
        if (NSClassFromString(@"SUICOrbView")) {
            %init(DIASUICOrb);
        }
        if (NSClassFromString(@"SiriUIOrbView")) {
            %init(DIASiriUIOrb);
        }
    }
}
