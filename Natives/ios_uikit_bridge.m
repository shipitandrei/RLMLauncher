#import "AppDelegate.h"
#import "SceneDelegate.h"
#import "LauncherSplitViewController.h"
#import "LauncherNavigationController.h"
#import "LauncherPreferencesViewController.h"
#import "CustomControlsViewController.h"
#import "PLLogOutputView.h"
#import "LauncherPreferences.h"
#import "UIKit+hook.h"
#import "ios_uikit_bridge.h"

@interface AmethystNavigationMenu : NSObject
@property(nonatomic, readonly) UITableView *menuView;
@property(nonatomic, readonly) UIScreenEdgePanGestureRecognizer *edgeGesture;
- (instancetype)initWithOwner:(UIViewController *)owner rootView:(UIView *)rootView touchView:(UIView *)touchView controlsView:(UIView *)controlsView logOutputView:(PLLogOutputView *)logOutputView;
- (void)setup;
- (void)closeMenu;
- (void)invalidate;
- (void)viewWillTransitionToSize:(CGRect)frame;
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures;
- (BOOL)prefersHomeIndicatorAutoHidden;
- (BOOL)prefersStatusBarHidden;
- (void)actionForceClose;
@end
#import "utils.h"
#import "PLProfiles.h"
#import "customcontrols/ControlLayout.h"
#import "customcontrols/ControlButton.h"
#import "customcontrols/ControlDrawer.h"
#import "customcontrols/ControlSubButton.h"
#include "glfw_keycodes.h"
#import <objc/message.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <QuartzCore/CAMetalLayer.h>
#import <stdio.h>
#import <errno.h>

extern void horizon_launch_game(void) __attribute__((weak_import));

// The Java-era SurfaceViewController is not part of this build. The Horizon embedding bridge
// only needs a controller with these anchors, so provide that host locally, without JNI.
// The game's text buffer can contain characters that were entered before UIKit's hidden
// field was focused. UITextField's delegate range therefore cannot be the source of truth
// for Backspace: when its own buffer is empty, range.length is zero even though the game
// still has text to delete. Forward the physical delete operation independently.
@interface RLMGameInputTextField : UITextField
@end

@implementation RLMGameInputTextField
- (void)deleteBackward {
    horizon_control_key(GLFW_KEY_BACKSPACE, true);
    horizon_control_key(GLFW_KEY_BACKSPACE, false);
    [super deleteBackward];
}
@end

@interface RLMPasswordVisibilityButton : UIButton
@property(nonatomic, weak) UITextField *textField;
@end

@implementation RLMPasswordVisibilityButton
- (void)toggleVisibility:(id)sender {
    UITextField *field = self.textField;
    if (!field) return;
    UITextRange *selection = field.selectedTextRange;
    field.secureTextEntry = !field.secureTextEntry;
    [self setTitle:(field.secureTextEntry ? @"Show" : @"Hide") forState:UIControlStateNormal];
    if (selection) field.selectedTextRange = selection;
}
@end

@interface RLMSurfaceHostViewController : UIViewController <UITextFieldDelegate, UIGestureRecognizerDelegate>
@property(nonatomic) UIView *gameRootView;
@property(nonatomic) UIView *touchView;
@property(nonatomic) UIView *surfaceView;
@property(nonatomic) UIView *launcherCoverView;
@property(nonatomic, strong) AmethystNavigationMenu *amethystNavigationMenu;
@property(nonatomic, strong) PLLogOutputView *hostedLogOutputView;
@property(nonatomic) UIScreenEdgePanGestureRecognizer *edgeGesture;
@property(nonatomic) ControlLayout *controlsView;
@property(nonatomic) BOOL controlsHidden;
@property(nonatomic) UITextField *inputTextField;
@property(nonatomic) NSMutableArray<ControlButton *> *swipeableButtons;
@property(nonatomic) ControlButton *swipingButton;
- (instancetype)initWithMetadata:(NSDictionary *)metadata;
- (void)controlDown:(ControlButton *)button;
- (void)controlUpInside:(ControlButton *)button;
- (void)controlUpOutside:(ControlButton *)button;
- (void)controlCancelled:(ControlButton *)button;
- (void)controlSwipe:(UIPanGestureRecognizer *)recognizer;
- (void)finishControl:(ControlButton *)button outside:(BOOL)outside;
- (void)performControl:(ControlButton *)button pressed:(BOOL)pressed;
- (void)refreshPreferences;
- (void)releaseAllControls;
- (void)didSelectMenuItem:(int)item;
- (void)setControlsHidden:(BOOL)hidden;
- (void)applyHostedControlVisibility;
- (void)configureHostedControls;
- (BOOL)isHideControlsButton:(UIView *)view;
@end

static __weak RLMSurfaceHostViewController *RLMActiveSurfaceHost;
static UIAlertController *RLMAmethystSetupAlert;
static volatile int32_t RLMAmethystSetupAction = 0;
static int32_t RLMAmethystSetupState = -1;
static NSString *RLMAmethystSetupFormFirst;
static NSString *RLMAmethystSetupFormSecond;
static NSString *RLMAmethystSetupFormThird;
static volatile int32_t RLMAmethystSetupFormReady;

@implementation RLMSurfaceHostViewController
- (instancetype)initWithMetadata:(NSDictionary *)metadata {
    self = [self init];
    if (self) {
        _gameRootView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width + 30.0, self.view.bounds.size.height)];
        _gameRootView.autoresizingMask = UIViewAutoresizingFlexibleHeight;
        [self.view addSubview:_gameRootView];
        _touchView = [[UIView alloc] initWithFrame:self.view.bounds];
        _touchView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _touchView.multipleTouchEnabled = YES;
        self.view.multipleTouchEnabled = YES;
        [_gameRootView addSubview:_touchView];
        _surfaceView = [[UIView alloc] initWithFrame:self.view.bounds];
        _surfaceView.hidden = YES;
        _controlsView = [[ControlLayout alloc] initWithFrame:getSafeArea(self.view.bounds)];
        _controlsView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _controlsView.multipleTouchEnabled = YES;
        NSString *controlFile = [PLProfiles resolveKeyForCurrentProfile:@"defaultTouchCtrl"];
        [_controlsView loadControlFile:controlFile];
        _swipeableButtons = [NSMutableArray array];
        [_gameRootView addSubview:_controlsView];
        [self configureHostedControls];
        RLMActiveSurfaceHost = self;

        // Keep Amethyst's legacy keyboard control working in the hosted view. The field stays
        // outside the visible game area; UIKit owns the keyboard and Horizon receives committed
        // text and editing keys through the same native input bridge as the controls.
        _inputTextField = [[RLMGameInputTextField alloc] initWithFrame:CGRectMake(0, -40, 1, 1)];
        _inputTextField.delegate = self;
        _inputTextField.alpha = 0.01;
        // Keep Minecraft chat's casing under the user's control, but use the native
        // iOS correction and spelling services just like a normal text field.
        _inputTextField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        _inputTextField.autocorrectionType = UITextAutocorrectionTypeDefault;
        _inputTextField.spellCheckingType = UITextSpellCheckingTypeDefault;
        _inputTextField.smartQuotesType = UITextSmartQuotesTypeNo;
        _inputTextField.smartDashesType = UITextSmartDashesTypeNo;
        _inputTextField.textContentType = nil;
        _inputTextField.returnKeyType = UIReturnKeyDone;
        [_gameRootView addSubview:_inputTextField];

        _hostedLogOutputView = [[PLLogOutputView alloc] initWithFrame:self.view.frame];
        _hostedLogOutputView.navController.additionalSafeAreaInsets = self.view.safeAreaInsets;
        [self addChildViewController:_hostedLogOutputView.navController];
        [_gameRootView addSubview:_hostedLogOutputView.navController.view];
        [_hostedLogOutputView.navController didMoveToParentViewController:self];
        _amethystNavigationMenu = [[AmethystNavigationMenu alloc] initWithOwner:self rootView:self.gameRootView touchView:self.touchView controlsView:self.controlsView logOutputView:self.hostedLogOutputView];
        [_amethystNavigationMenu setup];
        _edgeGesture = _amethystNavigationMenu.edgeGesture;
        _edgeGesture.cancelsTouchesInView = YES;
        [self refreshPreferences];
    }
    return self;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
 shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    // Do not let the settings swipe run at the same time as gameplay/control pans. The edge
    // recognizer owns this gesture; after it wins, UIKit cancels the corresponding game touch.
    // This prevents a single swipe from both manipulating the world and presenting Settings.
    (void)gestureRecognizer;
    (void)otherGestureRecognizer;
    return NO;
}

- (void)didSelectMenuItem:(int)item {
    switch (item) {
        case 0: [self.amethystNavigationMenu actionForceClose]; break;
        case 1: [self.hostedLogOutputView actionToggleLogOutput]; break;
        case 2: {
            [self.amethystNavigationMenu closeMenu];
            [self.controlsView removeAllButtons];
            CustomControlsViewController *editor = [[CustomControlsViewController alloc] init];
            editor.modalPresentationStyle = UIModalPresentationOverFullScreen;
            editor.setDefaultCtrl = ^(NSString *name) {
                if (PLProfiles.current.selectedProfile[@"defaultTouchCtrl"]) PLProfiles.current.selectedProfile[@"defaultTouchCtrl"] = name;
                else setPrefObject(@"control.default_ctrl", name);
            };
            editor.getDefaultCtrl = ^{ return [PLProfiles resolveKeyForCurrentProfile:@"defaultTouchCtrl"]; };
            [self presentViewController:editor animated:NO completion:nil];
            break;
        }
        case 3: {
            [self.amethystNavigationMenu closeMenu];
            LauncherPreferencesViewController *settings = [[LauncherPreferencesViewController alloc] init];
            settings.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(closeHostedSettings:)];
            UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:settings];
            navigation.modalPresentationStyle = UIModalPresentationFullScreen;
            [self presentViewController:navigation animated:YES completion:nil];
            break;
        }
    }
}

- (void)closeHostedSettings:(id)sender { (void)sender; [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)configureHostedControls {
    [self.swipeableButtons removeAllObjects];
    for (UIView *view in self.controlsView.subviews) {
        if (![view isKindOfClass:ControlButton.class]) continue;
        ControlButton *button = (ControlButton *)view;
        button.multipleTouchEnabled = YES;

        // Match Amethyst's own special-control policy: Hide GUI (-2) and Virtual
        // Mouse (-5) must remain available while ordinary controls are hidden.
        button.canBeHidden = YES;
        NSArray *keycodes = [button.properties[@"keycodes"] isKindOfClass:NSArray.class] ? button.properties[@"keycodes"] : @[];
        for (NSNumber *keycode in keycodes) {
            if (keycode.intValue == -2 || keycode.intValue == -5) {
                button.canBeHidden = NO;
                break;
            }
        }

        // Reconfiguration must not accumulate duplicate target/action registrations.
        [button removeTarget:self action:@selector(controlDown:) forControlEvents:UIControlEventTouchDown];
        [button removeTarget:self action:@selector(controlUpInside:) forControlEvents:UIControlEventTouchUpInside];
        [button removeTarget:self action:@selector(controlUpOutside:) forControlEvents:UIControlEventTouchUpOutside];
        [button removeTarget:self action:@selector(controlCancelled:) forControlEvents:UIControlEventTouchCancel];
        [button addTarget:self action:@selector(controlDown:) forControlEvents:UIControlEventTouchDown];
        [button addTarget:self action:@selector(controlUpInside:) forControlEvents:UIControlEventTouchUpInside];
        [button addTarget:self action:@selector(controlUpOutside:) forControlEvents:UIControlEventTouchUpOutside];
        [button addTarget:self action:@selector(controlCancelled:) forControlEvents:UIControlEventTouchCancel];

        if ([button.properties[@"isSwipeable"] boolValue]) {
            UIPanGestureRecognizer *pan = nil;
            for (UIGestureRecognizer *recognizer in button.gestureRecognizers) {
                if ([recognizer isKindOfClass:UIPanGestureRecognizer.class] && recognizer.delegate == self) {
                    pan = (UIPanGestureRecognizer *)recognizer;
                    break;
                }
            }
            if (!pan) {
                pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(controlSwipe:)];
                pan.delegate = self;
                [button addGestureRecognizer:pan];
            }
            [self.swipeableButtons addObject:button];
        }
    }
    [self applyHostedControlVisibility];
}

- (void)loadCustomControls {
    NSString *controlFile = [PLProfiles resolveKeyForCurrentProfile:@"defaultTouchCtrl"];
    [self.controlsView loadControlFile:controlFile];
    [self configureHostedControls];
    [self refreshPreferences];
}

// ControlButton's legacy pass-through mode forwards touches to currentVC(). In the hosted
// launcher, currentVC() is this controller rather than the old SurfaceViewController, so
// explicitly deliver those touches to Winit's embedded game view. Without this bridge, a
// pass-through control intercepts the finger but Horizon never receives the underlying touch.
- (UIView *)rlml_gameInputView {
    return self.childViewControllers.lastObject.view;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [[self rlml_gameInputView] touchesBegan:touches withEvent:event];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [[self rlml_gameInputView] touchesMoved:touches withEvent:event];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [[self rlml_gameInputView] touchesEnded:touches withEvent:event];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [[self rlml_gameInputView] touchesCancelled:touches withEvent:event];
}

- (BOOL)isHideControlsButton:(UIView *)view {
    if (![view isKindOfClass:ControlButton.class]) return NO;
    ControlButton *button = (ControlButton *)view;
    for (NSNumber *number in button.properties[@"keycodes"]) {
        if (number.intValue == -2) return YES;
    }
    return NO;
}

- (void)applyHostedControlVisibility {
    // This deliberately mirrors SurfaceViewController.updateControlHiddenState:
    // sub-buttons are siblings in ControlLayout, but their visibility is owned by
    // their parent drawer. Do not independently unhide them after drawer restore.
    for (UIView *view in self.controlsView.subviews) {
        if (![view isKindOfClass:ControlButton.class]) continue;
        ControlButton *button = (ControlButton *)view;
        if (!button.canBeHidden) continue;

        BOOL hidden = self.controlsHidden || !button.displayInGame;
        if (!hidden && [button isKindOfClass:ControlSubButton.class]) {
            // ControlDrawer.restoreButtonVisibility owns this child's visible state.
            continue;
        }

        button.hidden = hidden;
        if (!hidden && [button isKindOfClass:ControlDrawer.class]) {
            [(ControlDrawer *)button restoreButtonVisibility];
        }
    }
}

- (void)setControlsHidden:(BOOL)hidden {
    self.controlsHidden = hidden;
    [self applyHostedControlVisibility];
}

- (void)releaseAllControls {
    [self.inputTextField resignFirstResponder];
    for (UIView *view in self.controlsView.subviews) {
        if (![view isKindOfClass:ControlButton.class]) continue;
        ControlButton *button = (ControlButton *)view;
        for (NSNumber *number in button.properties[@"keycodes"]) {
            int key = number.intValue;
            if (key > 0) {
                horizon_control_key(key, false);
                continue;
            }
            switch (key) {
                case -3: horizon_control_button(2, false); break;
                case -4: horizon_control_button(3, false); break;
                default: break;
            }
        }
        if (button.isToggleOn && ![self isHideControlsButton:button]) {
            button.isToggleOn = NO;
            button.backgroundColor = button.savedBackgroundColor;
        }
    }
    self.swipingButton = nil;
    // The joystick sends analog movement independently of the button keycode array.
    horizon_control_stick(0.0f, 0.0f);
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        CGRect frame = self.view.frame;
        frame.size = size;
        self.gameRootView.frame = CGRectMake(0, 0, size.width + 30.0, size.height);
        self.touchView.frame = CGRectMake(0, 0, size.width, size.height);
        [self.amethystNavigationMenu viewWillTransitionToSize:frame];
        self.controlsView.frame = getSafeArea(self.view.bounds);
    } completion:nil];
}

- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures { return [self.amethystNavigationMenu preferredScreenEdgesDeferringSystemGestures]; }
- (BOOL)prefersHomeIndicatorAutoHidden { return [self.amethystNavigationMenu prefersHomeIndicatorAutoHidden]; }
- (BOOL)prefersStatusBarHidden { return [self.amethystNavigationMenu prefersStatusBarHidden]; }

- (void)refreshPreferences {
    self.inputTextField.autocorrectionType = getPrefBool(@"debug.debug_auto_correction")
        ? UITextAutocorrectionTypeDefault : UITextAutocorrectionTypeNo;
    self.controlsView.frame = getSafeArea(self.view.bounds);
    [self.controlsView hideViewFromCapture:getPrefBool(@"control.recording_hide")];
    [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    [self setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
    [self setNeedsStatusBarAppearanceUpdate];
    UIView *gameView = self.childViewControllers.lastObject.view;
    if (@available(iOS 16.0, tvOS 16.0, *)) {
        if ([gameView.layer isKindOfClass:CAMetalLayer.class]) {
            BOOL enabled = getPrefBool(@"video.performance_hud");
            ((CAMetalLayer *)gameView.layer).developerHUDProperties =
                enabled ? @{@"mode": @"default"} : nil;
        }
    }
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
    // A normal Backspace is forwarded by RLMGameInputTextField.deleteBackward. Do not
    // forward empty replacements here as well, or each physical delete would be doubled.
    // Non-empty replacements with a range are different: iOS uses these for autocorrect
    // (and other text substitutions), so mirror the replacement into the game buffer.
    if (string.length > 0) {
        NSString *currentText = textField.text ?: @"";
        if (range.length > 0 && NSMaxRange(range) <= currentText.length) {
            __block NSUInteger deletedCharacters = 0;
            [currentText enumerateSubstringsInRange:range
                                            options:NSStringEnumerationByComposedCharacterSequences
                                         usingBlock:^(NSString *substring, NSRange substringRange, NSRange enclosingRange, BOOL *stop) {
                (void)substring; (void)substringRange; (void)enclosingRange; (void)stop;
                deletedCharacters++;
            }];
            for (NSUInteger i = 0; i < deletedCharacters; i++) {
                horizon_control_key(GLFW_KEY_BACKSPACE, true);
                horizon_control_key(GLFW_KEY_BACKSPACE, false);
            }
        }
        horizon_control_text(string.UTF8String);
    }
    // Let UIKit maintain its real text buffer; predictive text and autocorrection depend
    // on UIKit seeing the edits rather than an always-empty hidden field.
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
            case -2:
                if (button.savedBackgroundColor != nil) {
                    // Toggle-style control: finishControl passes its new toggle state.
                    [self setControlsHidden:button.isToggleOn];
                } else if (pressed) {
                    // Momentary control: hide on press, ignore its release.
                    [self setControlsHidden:!self.controlsHidden];
                }
                break;
            case -3: horizon_control_button(2, pressed); break;
            case -4: horizon_control_button(3, pressed); break;
            case -6: if (pressed) horizon_control_tap(6); break;
            case -7: if (!pressed) horizon_control_scroll(0.0f, -1.0f); break;
            case -8: if (!pressed) horizon_control_scroll(0.0f, 1.0f); break;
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

void RLMLauncher_refreshHostedPreferences(void) {
    RLMSurfaceHostViewController *host = rlmlGameplayHost;
    if (!host) return;
    if (NSThread.isMainThread) [host refreshPreferences];
    else dispatch_async(dispatch_get_main_queue(), ^{ [host refreshPreferences]; });
}

void RLMLauncher_releaseHostedControls(void) {
    RLMSurfaceHostViewController *host = rlmlGameplayHost;
    if (!host) return;
    if (NSThread.isMainThread) [host releaseAllControls];
    else dispatch_async(dispatch_get_main_queue(), ^{ [host releaseAllControls]; });
}

bool RLMLauncher_isGameplayWindowFocused(void) {
    return rlmlHorizonControlsActive &&
        UIApplication.sharedApplication.applicationState == UIApplicationStateActive &&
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

static LauncherNavigationController *RLMFindLauncherNavigationController(UIViewController *controller) {
    if ([controller isKindOfClass:LauncherNavigationController.class]) return (LauncherNavigationController *)controller;
    for (UIViewController *child in controller.childViewControllers) {
        LauncherNavigationController *found = RLMFindLauncherNavigationController(child);
        if (found) return found;
    }
    if (controller.presentedViewController) return RLMFindLauncherNavigationController(controller.presentedViewController);
    return nil;
}

void UIKit_launchMinecraftSurfaceVC(UIWindow *window, NSDictionary *metadata) {
    if (!window) window = UIWindow.mainWindow;
    if (!window) return;
    NSMutableDictionary *hostMetadata = [metadata mutableCopy] ?: [NSMutableDictionary dictionary];
    hostMetadata[@"engine"] = @"horizon";
    LauncherNavigationController *navigation = RLMFindLauncherNavigationController(window.rootViewController);
    if (!navigation) {
        showDialog(@"RLMLauncher could not launch", @"Amethyst's navigation controller is unavailable.");
        return;
    }
    UIViewController *launcherController = navigation.topViewController;
    if (!launcherController) {
        showDialog(@"RLMLauncher could not launch", @"Amethyst's active launcher screen is unavailable.");
        return;
    }
    RLMSurfaceHostViewController *host = [[RLMSurfaceHostViewController alloc] initWithMetadata:hostMetadata];
    rlmlGameplayHost = host;
    // Keep Amethyst's current screen on top while Horizon downloads and prepares files.
    // The live Winit host is attached behind it so the engine can initialise its surface.
    [launcherController addChildViewController:host];
    host.view.frame = launcherController.view.bounds;
    host.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    host.view.userInteractionEnabled = NO;
    host.controlsView.hidden = YES;
    [launcherController.view insertSubview:host.view atIndex:0];
    // Keep the Metal surface attached and drawable, but mask it behind Amethyst's
    // own screen until setup reaches Done. The cover passes touches through.
    host.launcherCoverView = [[UIView alloc] initWithFrame:launcherController.view.bounds];
    host.launcherCoverView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    host.launcherCoverView.backgroundColor = launcherController.view.backgroundColor ?: UIColor.blackColor;
    host.launcherCoverView.userInteractionEnabled = NO;
    [launcherController.view insertSubview:host.launcherCoverView aboveSubview:host.view];
    [host didMoveToParentViewController:launcherController];
    [window makeKeyAndVisible];
    if (horizon_launch_game) {
        horizon_launch_game();
    } else {
        showDialog(@"RLMLauncher", @"The game engine is not available yet.");
    }
}

void RLMLauncher_showHostedGameplay(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        RLMSurfaceHostViewController *host = rlmlGameplayHost;
        UIViewController *parent = host.parentViewController;
        if (!host || !parent || rlmlHorizonControlsActive) return;
        [host.launcherCoverView removeFromSuperview];
        host.launcherCoverView = nil;
        [parent.view bringSubviewToFront:host.view];
        host.view.userInteractionEnabled = YES;
        host.controlsView.hidden = NO;
        [host refreshPreferences];
        LauncherNavigationController *navigation = RLMFindLauncherNavigationController(UIWindow.mainWindow.rootViewController);
        [navigation setNavigationBarHidden:YES animated:NO];
        [navigation setToolbarHidden:YES animated:NO];
        rlmlHorizonControlsActive = YES;
        UIViewController *winitController = host.childViewControllers.lastObject;
        [winitController.view becomeFirstResponder];
    });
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
        [host refreshPreferences];
        for (UIGestureRecognizer *gesture in host.touchView.gestureRecognizers) {
            // Keep Amethyst's right-edge navigation gesture; Winit owns gameplay touch input.
            if (gesture != host.edgeGesture) gesture.enabled = NO;
        }
        // Keep launcher preferences in launcher mode until Step::Done promotes the host.
        rlmlHorizonControlsActive = NO;
    };
    if (NSThread.isMainThread) embed();
    else dispatch_sync(dispatch_get_main_queue(), embed);
}

// Called by the embedded Horizon engine after its game window is torn down.
// RLMLauncher's launcher window remains alive underneath it.
void RLMLauncher_returnToLauncher(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        RLMSurfaceHostViewController *host = rlmlGameplayHost;
        [host releaseAllControls];
        [host.amethystNavigationMenu invalidate];
        rlmlHorizonControlsActive = NO;
        host.controlsView.hidden = YES;
        UIViewController *child = host.childViewControllers.lastObject;
        [child.view resignFirstResponder];
        if (child) {
            [child willMoveToParentViewController:nil];
            [child.view removeFromSuperview];
            [child removeFromParentViewController];
        }
        [host.inputTextField resignFirstResponder];
        [host.launcherCoverView removeFromSuperview];
        host.launcherCoverView = nil;
        [host willMoveToParentViewController:nil];
        [host.view removeFromSuperview];
        [host removeFromParentViewController];
        rlmlGameplayHost = nil;
        rlmlHorizonControlsActive = NO;
        UIWindow *window = UIWindow.mainWindow;
        LauncherNavigationController *navigation = RLMFindLauncherNavigationController(window.rootViewController);
        if (navigation) {
            [navigation setNavigationBarHidden:NO animated:NO];
            [navigation setToolbarHidden:NO animated:NO];
        } else if (window) {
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
        UIAlertController *instructions = [UIAlertController alertControllerWithTitle:@"Select Minecraft game archives"
            message:@"Choose these THREE ZIP files from Files. You can select all three together, then tap Open:\n\n\u2022 engine-data.zip\n\u2022 lowbudget.zip\n\u2022 StarlingVisuals.zip\n\nMake sure the filenames match exactly. RLMLauncher will import them and continue automatically once all three are available."
            preferredStyle:UIAlertControllerStyleAlert];
        [instructions addAction:[UIAlertAction actionWithTitle:@"Choose ZIPs" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) {
                RLMLauncherAssetPicker *delegate = [RLMLauncherAssetPicker new];
                UTType *zipType = [UTType typeWithIdentifier:@"public.zip-archive"];
                UIDocumentPickerViewController *picker =
                    [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[zipType] asCopy:YES];
                picker.allowsMultipleSelection = YES;
                picker.delegate = delegate;
                objc_setAssociatedObject(picker, @selector(RLMLauncher_requestAssetImport), delegate,
                                        OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [presenter presentViewController:picker animated:YES completion:nil];
            }]];
        [instructions addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [presenter presentViewController:instructions animated:YES completion:nil];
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

int32_t RLMLauncher_takeAmethystSetupAction(void) {
    return __atomic_exchange_n(&RLMAmethystSetupAction, 0, __ATOMIC_SEQ_CST);
}

int32_t RLMLauncher_takeAmethystSetupForm(char *first, size_t firstCapacity, char *second, size_t secondCapacity, char *third, size_t thirdCapacity) {
    if (!__atomic_load_n(&RLMAmethystSetupFormReady, __ATOMIC_ACQUIRE)) return 0;
    strlcpy(first, RLMAmethystSetupFormFirst.UTF8String ?: "", firstCapacity);
    strlcpy(second, RLMAmethystSetupFormSecond.UTF8String ?: "", secondCapacity);
    strlcpy(third, RLMAmethystSetupFormThird.UTF8String ?: "", thirdCapacity);
    RLMAmethystSetupFormFirst = nil;
    RLMAmethystSetupFormSecond = nil;
    RLMAmethystSetupFormThird = nil;
    __atomic_store_n(&RLMAmethystSetupFormReady, 0, __ATOMIC_RELEASE);
    return 1;
}

void RLMLauncher_updateAmethystSetup(int32_t state, const char *rawTitle, const char *rawDetail, double progress) {
    NSString *title = rawTitle ? [NSString stringWithUTF8String:rawTitle] : @"Minecraft setup";
    NSString *detail = rawDetail ? [NSString stringWithUTF8String:rawDetail] : @"";
    if (state == 2 && progress >= 0.0) detail = [detail stringByAppendingFormat:@"\n%.0f%%", MIN(100.0, MAX(0.0, progress * 100.0))];
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *root = UIWindow.mainWindow.rootViewController;
        // Downloading and preparing are non-modal Amethyst operations. Their progress is
        // published through RLMLauncher_updateAmethystDownloadProgress; never present
        // Horizon's setup screen or a second full-screen download controller here.
        if (state == 5) {
            if (RLMAmethystSetupAlert) {
                [RLMAmethystSetupAlert dismissViewControllerAnimated:NO completion:nil];
                RLMAmethystSetupAlert = nil;
            }
            RLMAmethystSetupState = state;
            RLMLauncher_showHostedGameplay();
            return;
        }
        if (state == 2 || state == 3) {
            if (RLMAmethystSetupAlert) {
                [RLMAmethystSetupAlert dismissViewControllerAnimated:NO completion:nil];
                RLMAmethystSetupAlert = nil;
            }
            LauncherNavigationController *navigation = RLMFindLauncherNavigationController(root);
            if (state == 3) [navigation updateHostedDownloadStatus:title detail:detail];
            RLMAmethystSetupState = state;
            return;
        }
        if (state == RLMAmethystSetupState && RLMAmethystSetupAlert) {
            RLMAmethystSetupAlert.message = detail;
            return;
        }
        RLMAmethystSetupState = state;
        if (state == 0) {
            if (RLMAmethystSetupAlert) [RLMAmethystSetupAlert dismissViewControllerAnimated:YES completion:nil];
            RLMAmethystSetupAlert = nil;
            return;
        }
        UIViewController *presenter = root;
        while (presenter.presentedViewController && presenter.presentedViewController != RLMAmethystSetupAlert)
            presenter = presenter.presentedViewController;
        if (RLMAmethystSetupAlert) {
            [RLMAmethystSetupAlert dismissViewControllerAnimated:NO completion:nil];
            RLMAmethystSetupAlert = nil;
        }
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:detail preferredStyle:UIAlertControllerStyleAlert];
        __weak UIAlertController *weakAlert = alert;
        void (^addAction)(NSString *, UIAlertActionStyle, int32_t) = ^(NSString *label, UIAlertActionStyle style, int32_t actionCode) {
            [weakAlert addAction:[UIAlertAction actionWithTitle:label style:style handler:^(UIAlertAction *action) {
                __atomic_store_n(&RLMAmethystSetupAction, actionCode, __ATOMIC_SEQ_CST);
                RLMAmethystSetupState = -1;
                RLMAmethystSetupAlert = nil;
            }]];
        };
        switch (state) {
            case 1: case 2: case 3:
                addAction(@"Settings", UIAlertActionStyleDefault, 6);
                addAction(@"Diagnostics", UIAlertActionStyleDefault, 3);
                break;
            case 4:
                addAction(@"Try Again", UIAlertActionStyleDefault, 1);
                addAction(@"Import Files", UIAlertActionStyleDefault, 2);
                addAction(@"Diagnostics", UIAlertActionStyleDefault, 3);
                break;
            case 6:
                addAction(@"Try Again", UIAlertActionStyleDefault, 1);
                addAction(@"Back", UIAlertActionStyleCancel, 4);
                addAction(@"Play Offline", UIAlertActionStyleDefault, 5);
                addAction(@"Diagnostics", UIAlertActionStyleDefault, 3);
                break;
            case 7:
                addAction(@"Sign in with Microsoft", UIAlertActionStyleDefault, 7);
                addAction(@"Sign in with Ely.by", UIAlertActionStyleDefault, 8);
                addAction(@"Play Offline", UIAlertActionStyleDefault, 9);
                addAction(@"Import Game Files", UIAlertActionStyleDefault, 2);
                break;
            case 8:
                addAction(@"Play Offline", UIAlertActionStyleDefault, 10);
                addAction(@"Go Back", UIAlertActionStyleCancel, 11);
                break;
            case 9:
                addAction(@"Open Sign-in Page", UIAlertActionStyleDefault, 12);
                addAction(@"Copy Code", UIAlertActionStyleDefault, 13);
                addAction(@"Cancel Sign-in", UIAlertActionStyleCancel, 14);
                break;
            case 10:
                addAction(@"Cancel", UIAlertActionStyleCancel, 14);
                break;
            case 11:
                addAction(@"Bring Worlds & Packs Over", UIAlertActionStyleDefault, 15);
                addAction(@"Skip", UIAlertActionStyleCancel, 16);
                break;
            case 12:
                addAction(@"Next", UIAlertActionStyleDefault, 16);
                addAction(@"Pick Folder Again", UIAlertActionStyleDefault, 15);
                break;
            case 13: case 14: {
                [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
                    field.placeholder = state == 13 ? @"Username or email" : @"Player name";
                    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
                    field.autocorrectionType = UITextAutocorrectionTypeNo;
                    if (state == 13) {
                        field.keyboardType = UIKeyboardTypeEmailAddress;
                        field.textContentType = UITextContentTypeUsername;
                    }
                }];
                UITextField *firstField = alert.textFields.firstObject;
                UITextField *secondField = nil;
                UITextField *thirdField = nil;
                if (state == 13) {
                    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
                        field.placeholder = @"Password";
                        field.secureTextEntry = YES;
                        field.textContentType = UITextContentTypePassword;
                        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
                        field.autocorrectionType = UITextAutocorrectionTypeNo;
                        RLMPasswordVisibilityButton *visibility = [RLMPasswordVisibilityButton buttonWithType:UIButtonTypeSystem];
                        visibility.frame = CGRectMake(0, 0, 54, 30);
                        visibility.textField = field;
                        [visibility setTitle:@"Show" forState:UIControlStateNormal];
                        [visibility addTarget:visibility action:@selector(toggleVisibility:) forControlEvents:UIControlEventTouchUpInside];
                        field.rightView = visibility;
                        field.rightViewMode = UITextFieldViewModeAlways;
                    }];
                    secondField = alert.textFields.count > 1 ? alert.textFields[1] : nil;
                    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
                        field.placeholder = @"One-time code (if required)";
                        field.keyboardType = UIKeyboardTypeNumberPad;
                        field.textContentType = UITextContentTypeOneTimeCode;
                        field.autocorrectionType = UITextAutocorrectionTypeNo;
                    }];
                    thirdField = alert.textFields.count > 2 ? alert.textFields[2] : nil;
                }
                __weak UITextField *weakFirst = firstField;
                __weak UITextField *weakSecond = secondField;
                __weak UITextField *weakThird = thirdField;
                [alert addAction:[UIAlertAction actionWithTitle:(state == 13 ? @"Sign In" : @"Create Profile") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                    RLMAmethystSetupFormFirst = weakFirst.text ?: @"";
                    RLMAmethystSetupFormSecond = weakSecond.text ?: @"";
                    RLMAmethystSetupFormThird = weakThird.text ?: @"";
                    __atomic_store_n(&RLMAmethystSetupFormReady, 1, __ATOMIC_RELEASE);
                    __atomic_store_n(&RLMAmethystSetupAction, state == 13 ? 17 : 18, __ATOMIC_SEQ_CST);
                    RLMAmethystSetupState = -1;
                    RLMAmethystSetupAlert = nil;
                }]];
                addAction(@"Cancel", UIAlertActionStyleCancel, 19);
                if (state == 13) addAction(@"Register", UIAlertActionStyleDefault, 20);
                break;
            }
            default:
                addAction(@"Diagnostics", UIAlertActionStyleDefault, 3);
                break;
        }
        RLMAmethystSetupAlert = alert;
        if (presenter && !presenter.isBeingDismissed) [presenter presentViewController:alert animated:YES completion:nil];
    });
}

void RLMLauncher_updateAmethystDownloadProgress(uint64_t done, uint64_t total) {
    dispatch_async(dispatch_get_main_queue(), ^{
        LauncherNavigationController *navigation = RLMFindLauncherNavigationController(UIWindow.mainWindow.rootViewController);
        [navigation updateHostedDownloadProgress:done total:total];
    });
}
void RLMLauncher_finishAmethystDownloadProgress(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        LauncherNavigationController *navigation = RLMFindLauncherNavigationController(UIWindow.mainWindow.rootViewController);
        [navigation finishHostedDownloadProgress];
    });
}
