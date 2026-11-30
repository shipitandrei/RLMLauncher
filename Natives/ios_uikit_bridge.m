#import "AppDelegate.h"
#import "SceneDelegate.h"
#import "LauncherSplitViewController.h"
#import "LauncherPreferencesViewController.h"
#import "LauncherPreferences.h"
#import "UIKit+hook.h"
#import "customcontrols/ControlLayout.h"
#import "customcontrols/ControlButton.h"
#import "glfw_keycodes.h"
#import "ios_uikit_bridge.h"
#import "utils.h"

extern void horizon_launch_game(void) __attribute__((weak_import));

static ControlLayout *rlmlHorizonControls;
static BOOL rlmlHorizonControlsActive = NO;
static BOOL rlmlHorizonControlsHidden = NO;
static id rlmlSettingsGestureTarget;
static UIScreenEdgePanGestureRecognizer *rlmlSettingsEdgeGesture;

bool RLMLauncher_horizonControlsActive(void) {
    return rlmlHorizonControlsActive;
}

// Amethyst's Hide GUI control must operate on the overlay actually attached to Horizon's
// Winit view, not the legacy SurfaceViewController's separate ControlLayout.
void RLMLauncher_toggleControls(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!rlmlHorizonControlsActive || !rlmlHorizonControls) return;
        rlmlHorizonControlsHidden = !rlmlHorizonControlsHidden;
        for (UIView *view in rlmlHorizonControls.subviews) {
            if (![view isKindOfClass:ControlButton.class]) continue;
            ControlButton *button = (ControlButton *)view;
            NSArray *keys = button.properties[@"keycodes"];
            int keycode = keys.count ? [keys[0] intValue] : 0;
            // Keep the Hide GUI control available so the overlay can be restored.
            if (keycode == SPECIALBTN_TOGGLECTRL) {
                button.hidden = NO;
            } else {
                button.hidden = rlmlHorizonControlsHidden || !button.displayInGame;
            }
        }
    });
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
    (void)window;
    (void)metadata;
    if (horizon_launch_game) {
        horizon_launch_game();
    } else {
        showDialog(@"Horizon engine", @"The Horizon engine library is not linked yet.");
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


// Install Amethyst's configured touch controls over Horizon's Winit view after the engine
// creates its gameplay window. The renderer and game remain entirely Horizon-owned.
@interface RLMLauncherSettingsGestureTarget : NSObject
- (void)handle:(UIScreenEdgePanGestureRecognizer *)gesture;
@end

@implementation RLMLauncherSettingsGestureTarget
- (void)handle:(UIScreenEdgePanGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateEnded) return;
    if ([gesture velocityInView:gesture.view].x >= 0) return;
    UIWindow *window = UIWindow.mainWindow;
    UIViewController *presenter = window.rootViewController;
    while (presenter.presentedViewController) presenter = presenter.presentedViewController;
    if ([presenter isKindOfClass:LauncherPreferencesViewController.class]) return;
    LauncherPreferencesViewController *settings = [[LauncherPreferencesViewController alloc] init];
    [presenter presentViewController:settings animated:YES completion:nil];
}
@end

void RLMLauncher_attachControls(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *launcherWindow = UIWindow.mainWindow;
        for (UIWindow *candidate in launcherWindow.windowScene.windows) {
            UIViewController *controller = candidate.rootViewController;
            if (![NSStringFromClass(controller.class) isEqualToString:@"WinitUIViewController"]) continue;

            UIView *hostView = controller.view;
            [rlmlHorizonControls removeFromSuperview];
            rlmlHorizonControls = [[ControlLayout alloc] initWithFrame:hostView.bounds];
            rlmlHorizonControls.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            rlmlHorizonControls.backgroundColor = UIColor.clearColor;
            rlmlHorizonControls.userInteractionEnabled = YES;
            NSString *layout = getPrefObject(@"control.default_ctrl");
            if (![layout isKindOfClass:NSString.class] || layout.length == 0) layout = @"default.json";
            [rlmlHorizonControls loadControlFile:layout];
            for (UIView *view in rlmlHorizonControls.subviews) {
                if ([view isKindOfClass:ControlButton.class]) {
                    ControlButton *button = (ControlButton *)view;
                    button.hidden = !button.displayInGame;
                }
            }
            [hostView addSubview:rlmlHorizonControls];
            [hostView bringSubviewToFront:rlmlHorizonControls];
            // The Horizon Winit surface replaces Amethyst's old GameSurfaceView. Restore
            // Amethyst's right-edge navigation entry point on the real gameplay surface.
            if (!rlmlSettingsGestureTarget) {
                rlmlSettingsGestureTarget = [RLMLauncherSettingsGestureTarget new];
            }
            if (rlmlSettingsEdgeGesture.view != hostView) {
                [rlmlSettingsEdgeGesture.view removeGestureRecognizer:rlmlSettingsEdgeGesture];
                rlmlSettingsEdgeGesture = [[UIScreenEdgePanGestureRecognizer alloc]
                    initWithTarget:rlmlSettingsGestureTarget
                    action:@selector(handle:)];
                rlmlSettingsEdgeGesture.edges = UIRectEdgeRight;
                [hostView addGestureRecognizer:rlmlSettingsEdgeGesture];
            }
            rlmlHorizonControlsHidden = NO;
            rlmlHorizonControlsActive = YES;
            break;
        }
    });
}

// Called by the embedded Horizon engine after its game window is torn down.
// RLMLauncher's launcher window remains alive underneath it.
void RLMLauncher_returnToLauncher(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = UIWindow.mainWindow;
        Class winitController = NSClassFromString(@"WinitUIViewController");
        for (UIWindow *candidate in window.windowScene.windows) {
            if (candidate != window && winitController &&
                [candidate.rootViewController isKindOfClass:winitController]) {
                candidate.hidden = YES;
            }
        }
        rlmlHorizonControlsActive = NO;
        rlmlHorizonControlsHidden = NO;
        [rlmlHorizonControls removeFromSuperview];
        rlmlHorizonControls = nil;
        if (window) [window makeKeyAndVisible];
    });
}

void RLMLauncher_showRestartNotice(void) {
    showDialog(@"Restart required", @"Horizon currently needs a fresh app launch before another Minecraft session. Close and reopen RLMLauncher to play again.");
}
