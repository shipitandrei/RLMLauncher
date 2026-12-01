#import "AppDelegate.h"
#import "SceneDelegate.h"
#import "LauncherSplitViewController.h"
#import "LauncherPreferencesViewController.h"
#import "LauncherPreferences.h"
#import "UIKit+hook.h"
#import "ios_uikit_bridge.h"
#import "utils.h"
#import "PLProfiles.h"
#import "customcontrols/ControlLayout.h"
#import "customcontrols/ControlButton.h"
#import "customcontrols/ControlDrawer.h"
#import "customcontrols/ControlSubButton.h"
#include "glfw_keycodes.h"
#import <objc/message.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <stdio.h>
#import <errno.h>

extern void horizon_launch_game(void) __attribute__((weak_import));

// The Java-era SurfaceViewController is not part of this build. The Horizon embedding bridge
// only needs a controller with these anchors, so provide that host locally, without JNI.
@interface RLMSurfaceHostViewController : UIViewController <UITextFieldDelegate, UIGestureRecognizerDelegate>
@property(nonatomic) UIView *touchView;
@property(nonatomic) UIView *surfaceView;
@property(nonatomic) UIScreenEdgePanGestureRecognizer *edgeGesture;
@property(nonatomic) ControlLayout *controlsView;
@property(nonatomic) BOOL controlsHidden;
@property(nonatomic) UITextField *inputTextField;
@property(nonatomic) NSMutableArray<ControlButton *> *swipeableButtons;
@property(nonatomic) ControlButton *swipingButton;
@property(nonatomic) UIVisualEffectView *gameDownloadToast;
@property(nonatomic) UILabel *gameDownloadLabel;
@property(nonatomic) UIProgressView *gameDownloadBar;
- (void)showGameDownloadProgress:(uint64_t)done total:(uint64_t)total fetched:(uint64_t)fetched files:(uint64_t)files filesTotal:(uint64_t)filesTotal speed:(double)speed eta:(double)eta;
- (void)hideGameDownloadProgress;
- (instancetype)initWithMetadata:(NSDictionary *)metadata;
- (void)controlDown:(ControlButton *)button;
- (void)controlUpInside:(ControlButton *)button;
- (void)controlUpOutside:(ControlButton *)button;
- (void)controlCancelled:(ControlButton *)button;
- (void)controlSwipe:(UIPanGestureRecognizer *)recognizer;
- (void)finishControl:(ControlButton *)button outside:(BOOL)outside;
- (void)performControl:(ControlButton *)button pressed:(BOOL)pressed;
@end

static __weak RLMSurfaceHostViewController *RLMActiveSurfaceHost;

@implementation RLMSurfaceHostViewController
- (instancetype)initWithMetadata:(NSDictionary *)metadata {
    self = [self init];
    if (self) {
        _touchView = [[UIView alloc] initWithFrame:self.view.bounds];
        _touchView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _touchView.multipleTouchEnabled = YES;
        self.view.multipleTouchEnabled = YES;
        [self.view addSubview:_touchView];
        _surfaceView = [[UIView alloc] initWithFrame:self.view.bounds];
        _surfaceView.hidden = YES;
        _edgeGesture = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(handleRightEdgeSettings:)];
        _edgeGesture.edges = UIRectEdgeRight;
        _edgeGesture.delegate = self;
        _edgeGesture.cancelsTouchesInView = NO;
        _edgeGesture.allowedTouchTypes = @[@(UITouchTypeDirect)];
        // Attach to the actual gameplay surface. A recognizer on the host controller's
        // outer view was being bypassed/competed with by the embedded Winit child view.
        [_touchView addGestureRecognizer:_edgeGesture];
        _controlsView = [[ControlLayout alloc] initWithFrame:getSafeArea(self.view.bounds)];
        _controlsView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _controlsView.multipleTouchEnabled = YES;
        NSString *controlFile = [PLProfiles resolveKeyForCurrentProfile:@"defaultTouchCtrl"];
        [_controlsView loadControlFile:controlFile];
        _swipeableButtons = [NSMutableArray array];
        for (ControlButton *button in _controlsView.subviews) {
            button.multipleTouchEnabled = YES;
            button.canBeHidden = YES;
            [button addTarget:self action:@selector(controlDown:) forControlEvents:UIControlEventTouchDown];
            [button addTarget:self action:@selector(controlUpInside:) forControlEvents:UIControlEventTouchUpInside];
            [button addTarget:self action:@selector(controlUpOutside:) forControlEvents:UIControlEventTouchUpOutside];
            [button addTarget:self action:@selector(controlCancelled:) forControlEvents:UIControlEventTouchCancel];
            if ([button.properties[@"isSwipeable"] boolValue]) {
                UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(controlSwipe:)];
                pan.delegate = self;
                [button addGestureRecognizer:pan];
                [_swipeableButtons addObject:button];
            }
        }
        [self.view addSubview:_controlsView];
        RLMActiveSurfaceHost = self;

        // Native Amethyst-style compact progress pill replaces Horizon's full-screen setup card.
        _gameDownloadToast = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark]];
        _gameDownloadToast.translatesAutoresizingMaskIntoConstraints = NO;
        _gameDownloadToast.layer.cornerRadius = 24.0;
        _gameDownloadToast.layer.masksToBounds = YES;
        _gameDownloadToast.hidden = YES;
        _gameDownloadLabel = [UILabel new];
        _gameDownloadLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _gameDownloadLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular];
        _gameDownloadLabel.textColor = UIColor.whiteColor;
        _gameDownloadLabel.numberOfLines = 2;
        _gameDownloadBar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        _gameDownloadBar.translatesAutoresizingMaskIntoConstraints = NO;
        _gameDownloadBar.progressTintColor = [UIColor colorWithRed:0.56 green:0.48 blue:1.0 alpha:1.0];
        _gameDownloadBar.trackTintColor = [UIColor colorWithWhite:1.0 alpha:0.20];
        [_gameDownloadToast.contentView addSubview:_gameDownloadBar];
        [_gameDownloadToast.contentView addSubview:_gameDownloadLabel];
        [self.view addSubview:_gameDownloadToast];
        [NSLayoutConstraint activateConstraints:@[
            [_gameDownloadToast.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
            [_gameDownloadToast.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-12.0],
            [_gameDownloadToast.widthAnchor constraintLessThanOrEqualToAnchor:self.view.widthAnchor constant:-32.0],
            [_gameDownloadToast.widthAnchor constraintGreaterThanOrEqualToConstant:260.0],
            [_gameDownloadLabel.leadingAnchor constraintEqualToAnchor:_gameDownloadToast.contentView.leadingAnchor constant:16.0],
            [_gameDownloadLabel.trailingAnchor constraintEqualToAnchor:_gameDownloadToast.contentView.trailingAnchor constant:-16.0],
            [_gameDownloadLabel.topAnchor constraintEqualToAnchor:_gameDownloadToast.contentView.topAnchor constant:13.0],
            [_gameDownloadBar.leadingAnchor constraintEqualToAnchor:_gameDownloadLabel.leadingAnchor],
            [_gameDownloadBar.trailingAnchor constraintEqualToAnchor:_gameDownloadLabel.trailingAnchor],
            [_gameDownloadBar.topAnchor constraintEqualToAnchor:_gameDownloadLabel.bottomAnchor constant:9.0],
            [_gameDownloadBar.bottomAnchor constraintEqualToAnchor:_gameDownloadToast.contentView.bottomAnchor constant:-13.0]
        ]];

        // Keep Amethyst's legacy keyboard control working in the hosted view. The field stays
        // outside the visible game area; UIKit owns the keyboard and Horizon receives committed
        // text and editing keys through the same native input bridge as the controls.
        _inputTextField = [[UITextField alloc] initWithFrame:CGRectMake(0, -40, 1, 1)];
        _inputTextField.delegate = self;
        _inputTextField.alpha = 0.01;
        _inputTextField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        _inputTextField.autocorrectionType = UITextAutocorrectionTypeNo;
        _inputTextField.spellCheckingType = UITextSpellCheckingTypeNo;
        _inputTextField.textContentType = nil;
        _inputTextField.returnKeyType = UIReturnKeyDone;
        [self.view addSubview:_inputTextField];
    }
    return self;
}

- (void)showGameDownloadProgress:(uint64_t)done total:(uint64_t)total fetched:(uint64_t)fetched files:(uint64_t)files filesTotal:(uint64_t)filesTotal speed:(double)speed eta:(double)eta {
    double mbDone = (double)done / 1000000.0, mbTotal = (double)total / 1000000.0;
    NSString *speedText = speed > 0.01 ? [NSString stringWithFormat:@" (%.1f MB/s)", speed] : @"";
    NSString *etaText = eta >= 0.0 ? [NSString stringWithFormat:@"About %.0f seconds remaining", eta] : @"Calculating remaining time";
    self.gameDownloadLabel.text = [NSString stringWithFormat:@"%.1f MB of %.1f MB%@\n%llu of %llu files · %@", mbDone, mbTotal, speedText, files, filesTotal, etaText];
    self.gameDownloadBar.progress = total ? MIN(1.0, (float)done / (float)total) : 0.0;
    self.gameDownloadToast.hidden = NO;
    [self.view bringSubviewToFront:self.gameDownloadToast];
}
- (void)hideGameDownloadProgress { self.gameDownloadToast.hidden = YES; }

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
 shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    // The edge gesture must coexist with Winit's gameplay recognizers and Amethyst controls.
    return gestureRecognizer == self.edgeGesture || otherGestureRecognizer == self.edgeGesture;
}

- (void)handleRightEdgeSettings:(UIScreenEdgePanGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateEnded) return;
    CGPoint translation = [gesture translationInView:self.touchView];
    CGPoint velocity = [gesture velocityInView:self.touchView];
    // Right-edge gestures travel inward (negative X). Require a deliberate swipe, but
    // don't depend solely on a large translation which can be truncated on fast swipes.
    if (translation.x > -35.0 && velocity.x > -250.0) return;
    UIViewController *presented = self.presentedViewController;
    if (presented != nil) return;

    LauncherPreferencesViewController *settings = [[LauncherPreferencesViewController alloc] init];
    settings.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(closeHostedSettings:)];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:settings];
    navigation.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)closeHostedSettings:(id)sender {
    (void)sender;
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.touchView.frame = self.view.bounds;
    self.surfaceView.frame = self.view.bounds;
    self.controlsView.frame = getSafeArea(self.view.bounds);
    UIViewController *gameController = self.childViewControllers.lastObject;
    if (gameController) gameController.view.frame = self.touchView.bounds;
}

- (BOOL)textField:(UITextField *)textField shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)string {
    if (range.length > 0) {
        for (NSUInteger i = 0; i < range.length; i++) {
            horizon_control_key(GLFW_KEY_BACKSPACE, true);
            horizon_control_key(GLFW_KEY_BACKSPACE, false);
        }
    }
    if (string.length > 0) horizon_control_text(string.UTF8String);
    // Let UIKit keep its own text buffer. Returning NO leaves the keyboard believing
    // the field is empty, which causes repeated auto-capitalization and broken deletes.
    return YES;
}

- (void)textFieldDidEndEditing:(UITextField *)textField {
    textField.text = @"";
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    horizon_control_key(GLFW_KEY_ENTER, true);
    horizon_control_key(GLFW_KEY_ENTER, false);
    textField.text = @"";
    [textField resignFirstResponder];
    return YES;
}

- (void)controlDown:(ControlButton *)button {
    if (button.savedBackgroundColor == nil) [self performControl:button pressed:YES];
    if ([self.swipeableButtons containsObject:button]) self.swipingButton = button;
}

- (void)finishControl:(ControlButton *)button outside:(BOOL)outside {
    if (!button) return;
    if (self.swipingButton == button) {
        [self performControl:button pressed:NO];
        self.swipingButton = nil;
        return;
    }
    if (button.savedBackgroundColor == nil) {
        [self performControl:button pressed:NO];
        return;
    }
    if (outside) return;

    button.isToggleOn = !button.isToggleOn;
    if (button.isToggleOn) {
        button.backgroundColor = [self.view.tintColor colorWithAlphaComponent:CGColorGetAlpha(button.savedBackgroundColor.CGColor)];
        [self performControl:button pressed:YES];
    } else {
        button.backgroundColor = button.savedBackgroundColor;
        [self performControl:button pressed:NO];
    }
}

- (void)controlUpInside:(ControlButton *)button { [self finishControl:button outside:NO]; }
- (void)controlUpOutside:(ControlButton *)button { [self finishControl:button outside:YES]; }
- (void)controlCancelled:(ControlButton *)button { [self finishControl:button outside:YES]; }

- (void)controlSwipe:(UIPanGestureRecognizer *)recognizer {
    if (recognizer.state == UIGestureRecognizerStateCancelled || recognizer.state == UIGestureRecognizerStateEnded) {
        [self finishControl:self.swipingButton outside:NO];
        return;
    }
    CGPoint location = [recognizer locationInView:self.controlsView];
    for (ControlButton *button in self.swipeableButtons) {
        if (CGRectContainsPoint(button.frame, location) && self.swipingButton != button) {
            [self finishControl:self.swipingButton outside:NO];
            self.swipingButton = button;
            [self performControl:button pressed:YES];
            break;
        }
    }
}

- (void)performControl:(ControlButton *)button pressed:(BOOL)pressed {
    for (NSNumber *number in button.properties[@"keycodes"]) {
        int key = number.intValue;
        if (key > 0) { horizon_control_key(key, pressed); continue; }
        switch (key) {
            case -1:
                if (!pressed) {
                    if (self.inputTextField.isFirstResponder) {
                        [self.inputTextField resignFirstResponder];
                    } else {
                        self.inputTextField.text = @"";
                        [self.inputTextField becomeFirstResponder];
                    }
                }
                break;
            case -2: if (pressed) { self.controlsHidden = !self.controlsHidden; self.controlsView.hidden = self.controlsHidden; } break;
            case -3: horizon_control_button(2, pressed); break;
            case -4: horizon_control_button(3, pressed); break;
            case -6: if (pressed) horizon_control_tap(6); break;
            case -7: horizon_control_key(GLFW_KEY_PAGE_UP, pressed); break;
            case -8: horizon_control_key(GLFW_KEY_PAGE_DOWN, pressed); break;
            case -9: if (!pressed) horizon_control_tap(3); break; // Open Horizon's in-game pause menu.
            default: break;
        }
    }
}

@end

static __weak RLMSurfaceHostViewController *rlmlGameplayHost;
static BOOL rlmlHorizonControlsActive = NO;

bool RLMLauncher_horizonControlsActive(void) {
    return rlmlHorizonControlsActive;
}

bool RLMLauncher_isGameplayWindowFocused(void) {
    return UIApplication.sharedApplication.applicationState == UIApplicationStateActive &&
        UIWindow.mainWindow.isKeyWindow;
}

void internal_showDialog(NSString *title, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
        message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil)
        style:UIAlertActionStyleDefault handler:nil]];
    UIViewController *presenter = UIWindow.mainWindow.rootViewController;
    while (presenter.presentedViewController) presenter = presenter.presentedViewController;
    [presenter presentViewController:alert animated:YES completion:nil];
}

void showDialog(NSString *title, NSString *message) {
    dispatch_async(dispatch_get_main_queue(), ^{
        internal_showDialog(title, message);
    });
}

// Legacy GLFW pause hook: Horizon handles scene backgrounding through the winit delegate, and
// the old mouse-grab state is never set, so there is nothing left for this to do.
void CallbackBridge_pauseGameIfNeed(void) {
}

void UIKit_launchMinecraftSurfaceVC(UIWindow *window, NSDictionary *metadata) {
    if (!window) window = UIWindow.mainWindow;
    if (!window) return;
    NSMutableDictionary *hostMetadata = [metadata mutableCopy] ?: [NSMutableDictionary dictionary];
    hostMetadata[@"engine"] = @"horizon";
    RLMSurfaceHostViewController *host = [[RLMSurfaceHostViewController alloc] initWithMetadata:hostMetadata];
    rlmlGameplayHost = host;
    window.rootViewController = host;
    [window makeKeyAndVisible];
    if (horizon_launch_game) {
        horizon_launch_game();
    } else {
        showDialog(@"RLMLauncher", @"The game engine is not available yet.");
    }
}

void UIKit_returnToSplitView(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = UIWindow.mainWindow;
        if (![window.rootViewController isKindOfClass:LauncherSplitViewController.class]) {
            window.rootViewController = [[LauncherSplitViewController alloc]
                initWithStyle:UISplitViewControllerStyleDoubleColumn];
            [window makeKeyAndVisible];
        }
    });
}

void launchInitialViewController(UIWindow *window) {
    window.rootViewController = [[LauncherSplitViewController alloc]
        initWithStyle:UISplitViewControllerStyleDoubleColumn];
}


// Winit retains a logical UIWindow for event identity, but its controller is
// embedded as a child of Amethyst's SurfaceViewController. Amethyst's ControlLayout
// remains the only visible control layer.
void RLMLauncher_embedWinitController(void *rawController) {
    if (!rawController) return;
    void (^embed)(void) = ^{
        RLMSurfaceHostViewController *host = rlmlGameplayHost;
        UIViewController *controller = (__bridge UIViewController *)rawController;
        if (!host || !controller) {
            NSLog(@"[RLMLauncher] Horizon embed failed: gameplay host or Winit controller is nil");
            showDialog(@"RLMLauncher could not launch", @"The gameplay host or game window controller was unavailable.");
            return;
        }
        (void)host.view; // Force SurfaceViewController's normal view/control setup first.
        [host.view layoutIfNeeded];
        [host.touchView layoutIfNeeded];
        UIView *gameView = controller.view;
        if (!gameView) {
            NSLog(@"[RLMLauncher] Horizon embed failed: Winit controller has no view");
            showDialog(@"RLMLauncher could not launch", @"The game window controller was created without a game view.");
            return;
        }
        [host addChildViewController:controller];
        [host.touchView addSubview:gameView];
        // Apply the host's final laid-out bounds only after the Winit view is attached.
        // Its flexible autoresizing then follows Amethyst's gameplay area, not Horizon's
        // detached logical UIWindow/screen geometry.
        gameView.frame = host.touchView.bounds;
        host.controlsView.frame = getSafeArea(host.view.bounds);
        host.controlsView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        host.controlsView.multipleTouchEnabled = YES;
        [host.view bringSubviewToFront:host.controlsView];
        gameView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        gameView.backgroundColor = UIColor.blackColor;
        ((UIView *)host.surfaceView).hidden = YES;
        [controller didMoveToParentViewController:host];
        for (UIGestureRecognizer *gesture in host.touchView.gestureRecognizers) {
            // Keep Amethyst's right-edge navigation gesture; Winit owns gameplay touch input.
            if (gesture != host.edgeGesture) gesture.enabled = NO;
        }
        rlmlHorizonControlsActive = YES;
    };
    if (NSThread.isMainThread) embed();
    else dispatch_sync(dispatch_get_main_queue(), embed);
}

// Called by the embedded Horizon engine after its game window is torn down.
// RLMLauncher's launcher window remains alive underneath it.
void RLMLauncher_returnToLauncher(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        RLMSurfaceHostViewController *host = rlmlGameplayHost;
        UIViewController *child = host.childViewControllers.lastObject;
        if (child) {
            [child willMoveToParentViewController:nil];
            [child.view removeFromSuperview];
            [child removeFromParentViewController];
        }
        [host.inputTextField resignFirstResponder];
        rlmlGameplayHost = nil;
        rlmlHorizonControlsActive = NO;
        UIWindow *window = UIWindow.mainWindow;
        if (window) {
            window.rootViewController = [[LauncherSplitViewController alloc]
                initWithStyle:UISplitViewControllerStyleDoubleColumn];
            [window makeKeyAndVisible];
        }
    });
}



// Import Horizon archives into its writable private directory. Each archive is staged and
// signature-checked and staged before replacing an existing copy, so a failed copy cannot corrupt a prior one.
@interface RLMLauncherAssetPicker : NSObject <UIDocumentPickerDelegate>
@end

@implementation RLMLauncherAssetPicker
- (void)documentPicker:(UIDocumentPickerViewController *)controller
 didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSSet<NSString *> *required = [NSSet setWithArray:@[@"engine-data.zip", @"lowbudget.zip", @"StarlingVisuals.zip"]];
    NSURL *base = [[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
                                                        inDomains:NSUserDomainMask] firstObject];
    NSURL *destination = [base URLByAppendingPathComponent:@"Starling/assets" isDirectory:YES];
    NSError *error = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtURL:destination
                            withIntermediateDirectories:YES attributes:nil error:&error]) {
        showDialog(@"Asset import failed", error.localizedDescription ?: @"Could not create Horizon's asset folder.");
        return;
    }
    NSMutableArray<NSString *> *copied = [NSMutableArray array];
    NSMutableArray<NSString *> *failed = [NSMutableArray array];
    for (NSURL *source in urls) {
        NSString *name = source.lastPathComponent;
        if (![required containsObject:name]) continue;
        BOOL access = [source startAccessingSecurityScopedResource];
        NSError *itemError = nil;
        NSFileHandle *handle = [NSFileHandle fileHandleForReadingFromURL:source error:&itemError];
        NSData *header = handle ? [handle readDataOfLength:4] : nil;
        [handle closeFile];
        const unsigned char *bytes = header.bytes;
        NSNumber *fileSize = [[[NSFileManager defaultManager] attributesOfItemAtPath:source.path error:nil] objectForKey:NSFileSize];
        BOOL zipHeader = fileSize.unsignedLongLongValue >= 22 && header.length == 4 && bytes[0] == 'P' && bytes[1] == 'K' &&
            ((bytes[2] == 3 && bytes[3] == 4) || (bytes[2] == 5 && bytes[3] == 6) ||
             (bytes[2] == 7 && bytes[3] == 8));
        if (!zipHeader) {
            [failed addObject:[NSString stringWithFormat:@"%@ (not a ZIP file)", name]];
            if (access) [source stopAccessingSecurityScopedResource];
            continue;
        }
        NSURL *staged = [destination URLByAppendingPathComponent:[NSString stringWithFormat:@".%@.importing", name]];
        NSURL *target = [destination URLByAppendingPathComponent:name];
        [[NSFileManager defaultManager] removeItemAtURL:staged error:nil];
        if (![[NSFileManager defaultManager] copyItemAtURL:source toURL:staged error:&itemError]) {
            [failed addObject:[NSString stringWithFormat:@"%@ (%@)", name, itemError.localizedDescription ?: @"copy failed"]];
            if (access) [source stopAccessingSecurityScopedResource];
            continue;
        }
        // rename(2) replaces an existing destination atomically on the same filesystem.
        if (rename(staged.path.fileSystemRepresentation, target.path.fileSystemRepresentation) != 0) {
            itemError = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
            [failed addObject:[NSString stringWithFormat:@"%@ (%@)", name, itemError.localizedDescription ?: @"replace failed"]];
            [[NSFileManager defaultManager] removeItemAtURL:staged error:nil];
        } else {
            [copied addObject:name];
        }
        if (access) [source stopAccessingSecurityScopedResource];
    }
    NSMutableArray<NSString *> *missing = [NSMutableArray array];
    for (NSString *name in required) {
        if (![[NSFileManager defaultManager] fileExistsAtPath:[destination URLByAppendingPathComponent:name].path])
            [missing addObject:name];
    }
    [missing sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    if (missing.count || failed.count) {
        NSString *message = [NSString stringWithFormat:@"Imported: %@\nMissing: %@\nFailed: %@\n\nSelect the remaining archives to continue.",
            copied.count ? [copied componentsJoinedByString:@", "] : @"none",
            missing.count ? [missing componentsJoinedByString:@", "] : @"none",
            failed.count ? [failed componentsJoinedByString:@"\n"] : @"none"];
        showDialog(@"Asset import incomplete", message);
        return;
    }
    // Don't leave a modal success alert in front of the engine as it begins creating its view.
    if (horizon_launch_game) horizon_launch_game();
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    showDialog(@"Import cancelled", @"RLMLauncher needs its game data archives to continue. Tap Play again to import them.");
}
@end

void RLMLauncher_requestAssetImport(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = UIWindow.mainWindow;
        UIViewController *presenter = window.rootViewController;
        while (presenter.presentedViewController) presenter = presenter.presentedViewController;
        if (!window || !presenter) {
            showDialog(@"Asset import unavailable", @"RLMLauncher has no active window to present the file picker.");
            return;
        }
        RLMLauncherAssetPicker *delegate = [RLMLauncherAssetPicker new];
        UTType *zipType = [UTType typeWithIdentifier:@"public.zip-archive"];
        UIDocumentPickerViewController *picker =
            [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[zipType] asCopy:YES];
        picker.allowsMultipleSelection = YES;
        picker.delegate = delegate;
        objc_setAssociatedObject(picker, @selector(RLMLauncher_requestAssetImport), delegate,
                                OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [presenter presentViewController:picker animated:YES completion:nil];
    });
}

void RLMLauncher_showHorizonLaunchError(const char *message) {
    NSString *detail = message ? [NSString stringWithUTF8String:message] : nil;
    if (detail.length == 0) detail = @"The game failed to start. Check the game log for details.";
    showDialog(@"RLMLauncher could not launch", detail);
}

void RLMLauncher_showRestartNotice(void) {
    showDialog(@"Restart required", @"A fresh app launch is required before another Minecraft session. Close and reopen RLMLauncher to play again.");
}

void RLMLauncher_showGameDownloadProgress(uint64_t done, uint64_t total, uint64_t fetched, uint64_t files, uint64_t filesTotal, double speedMBps, double secondsRemaining) {
    dispatch_async(dispatch_get_main_queue(), ^{ [RLMActiveSurfaceHost showGameDownloadProgress:done total:total fetched:fetched files:files filesTotal:filesTotal speed:speedMBps eta:secondsRemaining]; });
}
void RLMLauncher_hideGameDownloadProgress(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ [RLMActiveSurfaceHost hideGameDownloadProgress]; });
}
