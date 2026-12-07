#import "AppDelegate.h"
#import "SceneDelegate.h"
#import "LauncherSplitViewController.h"
#import "LauncherPreferencesViewController.h"
#import "AmethystNavigationMenu.h"
#import "CustomControlsViewController.h"
#import "PLLogOutputView.h"
#import "LauncherPreferences.h"
#import "DownloadProgressViewController.h"
#import "MinecraftResourceDownloadTask.h"
#import "UIKit+hook.h"
#import "ios_uikit_bridge.h"
#import "input/KeyboardInput.h"
#import "utils.h"
#import "PLProfiles.h"
#import "customcontrols/ControlLayout.h"
#import "customcontrols/ControlButton.h"
#import "customcontrols/ControlDrawer.h"
#import "customcontrols/ControlSubButton.h"
#include "glfw_keycodes.h"
#include <stdint.h>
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
@property(nonatomic) UIView *touchView;
@property(nonatomic) UIView *rootView;
@property(nonatomic) UIView *surfaceView;
@property(nonatomic) UIScreenEdgePanGestureRecognizer *edgeGesture;
@property(nonatomic) ControlLayout *controlsView;
@property(nonatomic) BOOL controlsHidden;
@property(nonatomic) UITextField *inputTextField;
@property(nonatomic) CGFloat keyboardAvoidanceHeight;
@property(nonatomic) NSMutableArray<ControlButton *> *swipeableButtons;
@property(nonatomic) AmethystNavigationMenu *navigationMenu;
@property(nonatomic) PLLogOutputView *logOutputView;
@property(nonatomic) ControlButton *swipingButton;
- (instancetype)initWithMetadata:(NSDictionary *)metadata;
- (void)didSelectMenuItem:(int)item;
- (void)controlDown:(ControlButton *)button;
- (void)controlUpInside:(ControlButton *)button;
- (void)controlUpOutside:(ControlButton *)button;
- (void)controlCancelled:(ControlButton *)button;
- (void)controlSwipe:(UIPanGestureRecognizer *)recognizer;
- (void)finishControl:(ControlButton *)button outside:(BOOL)outside;
- (void)performControl:(ControlButton *)button pressed:(BOOL)pressed;
- (void)refreshPreferences;
- (void)applyGameplayViewport;
- (void)releaseAllControls;
- (void)setControlsHidden:(BOOL)hidden;
- (void)loadCustomControls;
- (void)rlml_installControls;
- (BOOL)isHideControlsButton:(UIView *)view;
@end

static __weak RLMSurfaceHostViewController *RLMActiveSurfaceHost;
static NSProgress *RLMAmethystDownloadProgress;
static UIAlertController *RLMAmethystSetupAlert;
static volatile int32_t RLMAmethystSetupAction = 0;
static int32_t RLMAmethystSetupState = -1;
static NSString *RLMAmethystSetupFormFirst;
static NSString *RLMAmethystSetupFormSecond;
static NSString *RLMAmethystSetupFormThird;
static volatile int32_t RLMAmethystSetupFormReady;
static MinecraftResourceDownloadTask *RLMHorizonDownloadTask;
static DownloadProgressViewController *RLMHorizonDownloadController;
static char RLMControlOriginalHiddenKey;

@implementation RLMSurfaceHostViewController
- (instancetype)initWithMetadata:(NSDictionary *)metadata {
    self = [self init];
    if (self) {
        _rootView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width + 30.0, self.view.bounds.size.height)];
        _rootView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self.view addSubview:_rootView];
        _touchView = [[UIView alloc] initWithFrame:self.view.bounds];
        _touchView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _touchView.multipleTouchEnabled = YES;
        self.view.multipleTouchEnabled = YES;
        [_rootView addSubview:_touchView];
        _surfaceView = [[UIView alloc] initWithFrame:self.view.bounds];
        _surfaceView.hidden = YES;
        _controlsView = [[ControlLayout alloc] initWithFrame:getSafeArea(self.view.bounds)];
        _controlsView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _controlsView.multipleTouchEnabled = YES;
        _swipeableButtons = [NSMutableArray array];
        [self rlml_installControls];
        [_rootView addSubview:_controlsView];
        _logOutputView = [[PLLogOutputView alloc] initWithFrame:self.view.bounds];
        _logOutputView.navController.additionalSafeAreaInsets = self.view.safeAreaInsets;
        [self addChildViewController:_logOutputView.navController];
        [_rootView addSubview:_logOutputView.navController.view];
        [_logOutputView.navController didMoveToParentViewController:self];
        _navigationMenu = [[AmethystNavigationMenu alloc] initWithOwner:self rootView:_rootView
            touchView:_touchView controlsView:_controlsView logOutputView:_logOutputView];
        [_navigationMenu setup];
        _edgeGesture = _navigationMenu.edgeGesture;
        RLMActiveSurfaceHost = self;
        [KeyboardInput initKeycodeTable];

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
        [self.view addSubview:_inputTextField];
        [[NSNotificationCenter defaultCenter] addObserver:self
            selector:@selector(keyboardFrameWillChange:) name:UIKeyboardWillChangeFrameNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
            selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];
        [self refreshPreferences];
    }
    return self;
}

// Loads the selected control layout into the controls view and wires its buttons to this host.
- (void)rlml_installControls {
    NSString *controlFile = [PLProfiles resolveKeyForCurrentProfile:@"defaultTouchCtrl"];
    [self.controlsView loadControlFile:controlFile];
    for (ControlButton *button in self.controlsView.subviews) {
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
            [self.swipeableButtons addObject:button];
        }
    }
}

// The control editor (CustomControlsViewController) calls this on the view controller it was
// opened from when it closes. The menu emptied the controls view to open the editor, so without
// this the player came back to a game with no controls at all.
- (void)loadCustomControls {
    [self.controlsView removeAllButtons];
    [self.swipeableButtons removeAllObjects];
    self.swipingButton = nil;
    _controlsHidden = NO;
    [self rlml_installControls];
    [self refreshPreferences];
    [self.rootView bringSubviewToFront:self.controlsView];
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
        case 0:
            [self.navigationMenu actionForceClose];
            break;
        case 1:
            [self.logOutputView actionToggleLogOutput];
            break;
        case 2: {
            [self.navigationMenu closeMenu];
            [self.controlsView removeAllButtons];
            CustomControlsViewController *vc = [[CustomControlsViewController alloc] init];
            vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
            vc.setDefaultCtrl = ^(NSString *name) {
                if (PLProfiles.current.selectedProfile[@"defaultTouchCtrl"])
                    PLProfiles.current.selectedProfile[@"defaultTouchCtrl"] = name;
                else
                    setPrefObject(@"control.default_ctrl", name);
            };
            vc.getDefaultCtrl = ^{ return [PLProfiles resolveKeyForCurrentProfile:@"defaultTouchCtrl"]; };
            [self presentViewController:vc animated:NO completion:nil];
            break;
        }
        case 3: {
            [self.navigationMenu closeMenu];
            LauncherPreferencesViewController *settings = [[LauncherPreferencesViewController alloc] init];
            [self presentViewController:settings animated:YES completion:nil];
            break;
        }
    }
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

- (void)setControlsHidden:(BOOL)hidden {
    if (_controlsHidden == hidden) return;
    // The ivar, not `self.controlsHidden = `: this method is the property's setter, so that
    // would call itself forever and overflow the stack.
    _controlsHidden = hidden;
    for (UIView *view in self.controlsView.subviews) {
        if (hidden) {
            objc_setAssociatedObject(view, &RLMControlOriginalHiddenKey, @(view.hidden),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            // Keep the control that toggles visibility alive as the restoration affordance.
            if (![self isHideControlsButton:view]) view.hidden = YES;
        } else {
            NSNumber *previous = objc_getAssociatedObject(view, &RLMControlOriginalHiddenKey);
            if (previous) view.hidden = previous.boolValue;
            objc_setAssociatedObject(view, &RLMControlOriginalHiddenKey, nil,
                                     OBJC_ASSOCIATION_ASSIGN);
        }
    }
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

- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {
    return [self.navigationMenu preferredScreenEdgesDeferringSystemGestures];
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    return [self.navigationMenu prefersHomeIndicatorAutoHidden];
}

- (BOOL)prefersStatusBarHidden {
    return [self.navigationMenu prefersStatusBarHidden];
}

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

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)applyGameplayViewport {
    CGRect bounds = self.view.bounds;
    CGFloat bottomInset = getPrefBool(@"control.keyboard_resize_game_view")
        ? MIN(self.keyboardAvoidanceHeight, MAX(0.0, CGRectGetHeight(bounds) - 1.0)) : 0.0;
    CGRect gameplayBounds = CGRectMake(CGRectGetMinX(bounds), CGRectGetMinY(bounds),
        CGRectGetWidth(bounds), CGRectGetHeight(bounds) - bottomInset);
    self.touchView.frame = gameplayBounds;
    self.surfaceView.frame = bounds;
    self.controlsView.frame = getSafeArea(self.touchView.bounds);
    UIViewController *gameController = self.childViewControllers.lastObject;
    if (gameController) gameController.view.frame = self.touchView.bounds;
}

- (void)keyboardFrameWillChange:(NSNotification *)notification {
    if (!getPrefBool(@"control.keyboard_resize_game_view") || !self.inputTextField.isFirstResponder) {
        self.keyboardAvoidanceHeight = 0.0;
    } else {
        CGRect screenFrame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
        CGRect keyboardFrame = [self.view convertRect:screenFrame fromView:nil];
        CGRect intersection = CGRectIntersection(self.view.bounds, keyboardFrame);
        // Only resize for a keyboard docked to the bottom edge. Floating iPad keyboards
        // should not unexpectedly shrink or move the whole game viewport.
        BOOL dockedToBottom = !CGRectIsNull(intersection) &&
            CGRectGetMaxY(intersection) >= CGRectGetMaxY(self.view.bounds) - 1.0;
        self.keyboardAvoidanceHeight = dockedToBottom
            ? MAX(0.0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(intersection)) : 0.0;
    }

    NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    UIViewAnimationCurve curve = [notification.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue];
    UIViewAnimationOptions options = (UIViewAnimationOptions)(curve << 16) | UIViewAnimationOptionBeginFromCurrentState;
    [UIView animateWithDuration:duration delay:0.0 options:options animations:^{
        [self applyGameplayViewport];
        [self.view layoutIfNeeded];
    } completion:nil];
}

- (void)keyboardWillHide:(NSNotification *)notification {
    self.keyboardAvoidanceHeight = 0.0;
    NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    UIViewAnimationCurve curve = [notification.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue];
    UIViewAnimationOptions options = (UIViewAnimationOptions)(curve << 16) | UIViewAnimationOptionBeginFromCurrentState;
    [UIView animateWithDuration:duration delay:0.0 options:options animations:^{
        [self applyGameplayViewport];
        [self.view layoutIfNeeded];
    } completion:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self applyGameplayViewport];
}

- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    BOOL handled = NO;
    for (UIPress *press in presses) {
        if (press.key && [KeyboardInput sendKeyEvent:press.key down:YES]) handled = YES;
    }
    if (!handled) [super pressesBegan:presses withEvent:event];
}

- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    BOOL handled = NO;
    for (UIPress *press in presses) {
        if (press.key && [KeyboardInput sendKeyEvent:press.key down:NO]) handled = YES;
    }
    if (!handled) [super pressesEnded:presses withEvent:event];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [self.navigationMenu viewWillTransitionToSize:CGRectMake(0, 0, size.width, size.height)];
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
    // Keep UIKit's editing buffer when the player dismisses the keyboard. Horizon keeps the
    // focused game's text too; clearing this hidden field here desynchronizes the two, so the
    // next Backspace only reaches an empty UIKit buffer instead of the existing text.
    (void)textField;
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
                        // Reuse the existing UIKit buffer when reopening the keyboard. The game
                        // text was not cleared when editing ended, so neither should this mirror.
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
            case -5: if (!pressed) horizon_control_virtual_mouse_toggle(); break;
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
        [host applyGameplayViewport];
        host.controlsView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        host.controlsView.multipleTouchEnabled = YES;
        [host.rootView bringSubviewToFront:host.controlsView];
        gameView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        gameView.backgroundColor = UIColor.blackColor;
        ((UIView *)host.surfaceView).hidden = YES;
        [controller didMoveToParentViewController:host];
        [host refreshPreferences];
        for (UIGestureRecognizer *gesture in host.touchView.gestureRecognizers) {
            // Keep Amethyst's right-edge navigation gesture; Winit owns gameplay touch input.
            if (gesture != host.edgeGesture) gesture.enabled = NO;
        }
        rlmlHorizonControlsActive = YES;
        // Receive hardware-keyboard events for gameplay. UIKit text fields take focus
        // normally, so catalog/search and chat editing remain native.
        [host becomeFirstResponder];
    };
    if (NSThread.isMainThread) embed();
    else dispatch_sync(dispatch_get_main_queue(), embed);
}

// Horizon requests the shared Amethyst/UIKit keyboard when an in-game text field
// is actually focused. This keeps chat screen navigation from opening the keyboard
// automatically while still supporting the catalog and other Horizon text fields.
void RLMLauncher_setKeyboardVisible(bool visible) {
    dispatch_async(dispatch_get_main_queue(), ^{
        RLMSurfaceHostViewController *host = RLMActiveSurfaceHost;
        if (!host || !host.inputTextField) return;
        if (visible) {
            if (!host.inputTextField.isFirstResponder) {
                [host.inputTextField becomeFirstResponder];
            }
        } else if (host.inputTextField.isFirstResponder) {
            [host.inputTextField resignFirstResponder];
        }
    });
}

// Called by the embedded Horizon engine after its game window is torn down.
// RLMLauncher's launcher window remains alive underneath it.
void RLMLauncher_returnToLauncher(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        RLMSurfaceHostViewController *host = rlmlGameplayHost;
        [host releaseAllControls];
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



// Who to tell when the import ends. Amethyst's own setup (LauncherNavigationController) passes one
// and carries on with the download; with none, the engine's own request is answered by starting it.
static void (^RLMAssetImportCompletion)(BOOL imported);
static void RLMFinishAssetImport(BOOL imported) {
    void (^completion)(BOOL) = RLMAssetImportCompletion;
    RLMAssetImportCompletion = nil;
    if (completion) completion(imported);
    else if (imported && horizon_launch_game) horizon_launch_game();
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
        RLMFinishAssetImport(NO);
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
        NSString *message = [NSString stringWithFormat:@"Imported: %@\nMissing: %@\nFailed: %@\n\nTap Play again to select the remaining archives.",
            copied.count ? [copied componentsJoinedByString:@", "] : @"none",
            missing.count ? [missing componentsJoinedByString:@", "] : @"none",
            failed.count ? [failed componentsJoinedByString:@"\n"] : @"none"];
        showDialog(@"Asset import incomplete", message);
        RLMFinishAssetImport(NO);
        return;
    }
    // Don't leave a modal success alert in front of what comes next.
    RLMFinishAssetImport(YES);
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    showDialog(@"Import cancelled", @"RLMLauncher needs its game data archives to continue. Tap Play again to import them.");
    RLMFinishAssetImport(NO);
}
@end

void RLMLauncher_requestAssetImport(void) {
    RLMLauncher_requestAssetImportWithCompletion(nil);
}

void RLMLauncher_requestAssetImportWithCompletion(void (^completion)(BOOL imported)) {
    void (^handler)(BOOL) = [completion copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        RLMAssetImportCompletion = handler;
        UIWindow *window = UIWindow.mainWindow;
        UIViewController *presenter = window.rootViewController;
        while (presenter.presentedViewController) presenter = presenter.presentedViewController;
        if (!window || !presenter) {
            showDialog(@"Asset import unavailable", @"RLMLauncher has no active window to present the file picker.");
            RLMFinishAssetImport(NO);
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
        [instructions addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel
            handler:^(UIAlertAction *action) { RLMFinishAssetImport(NO); }]];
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

void RLMLauncher_updateAmethystSetup(int32_t state, const char *rawTitle, const char *rawDetail, double progress, uint64_t downloadedBytes, uint64_t totalBytes) {
    NSString *title = rawTitle ? [NSString stringWithUTF8String:rawTitle] : @"Minecraft setup";
    NSString *detail = rawDetail ? [NSString stringWithUTF8String:rawDetail] : @"";
    if ((state == 2 || state == 3) && progress >= 0.0) detail = [detail stringByAppendingFormat:@"\n%.0f%%", MIN(100.0, MAX(0.0, progress * 100.0))];
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *root = UIWindow.mainWindow.rootViewController;
        // Download and preparation are both backend setup stages. Keep the same native
        // Amethyst progress controller visible across the transition; Horizon's frontend
        // remains hidden until setup reports Done (state 5).
        if (state == 2 || state == 3) {
            UIViewController *presenter = root;
            while (presenter.presentedViewController) presenter = presenter.presentedViewController;
            if (!RLMHorizonDownloadController) {
                RLMHorizonDownloadTask = [MinecraftResourceDownloadTask new];
                RLMHorizonDownloadTask.textProgress = [NSProgress new];
                RLMHorizonDownloadTask.textProgress.kind = NSProgressKindFile;
                RLMHorizonDownloadTask.textProgress.fileOperationKind = NSProgressFileOperationKindDownloading;
                [RLMHorizonDownloadTask.textProgress setUserInfoObject:title forKey:@"NSProgressLocalizedDescriptionKey"];
                RLMHorizonDownloadTask.progress = [NSProgress new];
                RLMHorizonDownloadTask.fileList = [NSMutableArray arrayWithObject:(state == 3 ? @"Preparing game resources" : @"Minecraft game files")];
                NSProgress *fileProgress = [NSProgress progressWithTotalUnitCount:1000];
                fileProgress.kind = NSProgressKindFile;
                fileProgress.fileOperationKind = (state == 3 ? NSProgressFileOperationKindCopying : NSProgressFileOperationKindDownloading);
                RLMHorizonDownloadTask.progressList = [NSMutableArray arrayWithObject:fileProgress];
                int64_t progressUnits = (state == 2 && totalBytes > 0) ? (int64_t)MIN(totalBytes, (uint64_t)INT64_MAX) : 1000;
                fileProgress.totalUnitCount = progressUnits;
                RLMHorizonDownloadTask.textProgress.totalUnitCount = progressUnits;
                [RLMHorizonDownloadTask.textProgress addChild:fileProgress withPendingUnitCount:progressUnits];
                RLMHorizonDownloadController = [[DownloadProgressViewController alloc] initWithTask:RLMHorizonDownloadTask];
                UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:RLMHorizonDownloadController];
                navigation.modalPresentationStyle = UIModalPresentationFullScreen;
                if (RLMAmethystSetupAlert) { [RLMAmethystSetupAlert dismissViewControllerAnimated:NO completion:nil]; RLMAmethystSetupAlert = nil; }
                if (presenter && !presenter.isBeingDismissed) [presenter presentViewController:navigation animated:YES completion:nil];
            }
            BOOL stageChanged = RLMAmethystSetupState != state;
            RLMAmethystSetupState = state;
            [RLMHorizonDownloadTask.textProgress setUserInfoObject:title forKey:@"NSProgressLocalizedDescriptionKey"];
            if (stageChanged) {
                RLMHorizonDownloadTask.fileList[0] = (state == 3 ? @"Preparing game resources" : @"Minecraft game files");
                ((NSProgress *)RLMHorizonDownloadTask.progressList.firstObject).fileOperationKind = (state == 3 ? NSProgressFileOperationKindCopying : NSProgressFileOperationKindDownloading);
                [RLMHorizonDownloadController.tableView reloadData];
            }
            NSProgress *stageProgress = (NSProgress *)RLMHorizonDownloadTask.progressList.firstObject;
            if (state == 2 && totalBytes > 0) {
                int64_t byteTotal = (int64_t)MIN(totalBytes, (uint64_t)INT64_MAX);
                stageProgress.totalUnitCount = byteTotal;
                RLMHorizonDownloadTask.textProgress.totalUnitCount = byteTotal;
                stageProgress.completedUnitCount = (int64_t)MIN(downloadedBytes, totalBytes);
            } else {
                stageProgress.totalUnitCount = 1000;
                RLMHorizonDownloadTask.textProgress.totalUnitCount = 1000;
                double fraction = progress >= 0.0 ? MIN(1.0, MAX(0.0, progress)) : 0.0;
                stageProgress.completedUnitCount = (int64_t)llround(fraction * 1000.0);
            }
            [RLMHorizonDownloadTask.textProgress setUserInfoObject:detail forKey:@"NSProgressLocalizedAdditionalDescriptionKey"];
            [(NSProgress *)RLMHorizonDownloadTask.progressList.firstObject setUserInfoObject:detail forKey:@"NSProgressLocalizedAdditionalDescriptionKey"];
            return;
        }
        if (RLMHorizonDownloadController) {
            [RLMHorizonDownloadController.navigationController dismissViewControllerAnimated:YES completion:nil];
            RLMHorizonDownloadController = nil;
            RLMHorizonDownloadTask = nil;
        }
        if (state == RLMAmethystSetupState && RLMAmethystSetupAlert) {
            RLMAmethystSetupAlert.message = detail;
            return;
        }
        RLMAmethystSetupState = state;
        if (state == 0 || state == 5) {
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
        if (!RLMAmethystDownloadProgress) {
            RLMAmethystDownloadProgress = [NSProgress progressWithTotalUnitCount:(total ? (int64_t)total : -1)];
            RLMAmethystDownloadProgress.kind = NSProgressKindFile;
            RLMAmethystDownloadProgress.fileOperationKind = NSProgressFileOperationKindDownloading;
        }
        RLMAmethystDownloadProgress.totalUnitCount = total ? (int64_t)total : -1;
        RLMAmethystDownloadProgress.completedUnitCount = (int64_t)done;
    });
}
void RLMLauncher_finishAmethystDownloadProgress(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (RLMAmethystDownloadProgress) {
            RLMAmethystDownloadProgress.completedUnitCount = RLMAmethystDownloadProgress.totalUnitCount;
            RLMAmethystDownloadProgress = nil;
        }
    });
}
