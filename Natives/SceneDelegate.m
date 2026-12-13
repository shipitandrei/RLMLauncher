#import "SceneDelegate.h"
#import "ios_uikit_bridge.h"
#import "utils.h"
#import <objc/message.h>

extern UIWindow *mainWindow;

@interface SceneDelegate ()
@property (nonatomic, strong) id horizonWinitSceneDelegate;
@end


@implementation SceneDelegate

// Horizon's vendored winit delegate is registered before UIApplicationMain starts.
// RLMLauncher remains the actual scene delegate and forwards lifecycle events to it.
- (id)horizonWinitDelegate {
    if (!self.horizonWinitSceneDelegate) {
        Class delegateClass = NSClassFromString(@"WinitSceneDelegate");
        if (delegateClass) self.horizonWinitSceneDelegate = [[delegateClass alloc] init];
    }
    return self.horizonWinitSceneDelegate;
}


- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    UIWindowScene *windowScene = (UIWindowScene *)scene;
    self.window = [[UIWindow alloc] initWithWindowScene:windowScene];
    self.window.frame = windowScene.coordinateSpace.bounds;
    self.window.tintColor = [UIColor rlm_periwinkle];
    mainWindow = self.window;
    launchInitialViewController(self.window);
    [self.window makeKeyAndVisible];

    id delegate = [self horizonWinitDelegate];
    if (delegate) {
        ((void (*)(id, SEL, id, id, id))objc_msgSend)(delegate,
            @selector(scene:willConnectToSession:options:), scene, session, connectionOptions);
    }
}


- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)URLContexts {
    id delegate = [self horizonWinitDelegate];
    if (delegate) ((void (*)(id, SEL, id, id))objc_msgSend)(delegate, @selector(scene:openURLContexts:), scene, URLContexts);
}


- (void)sceneDidDisconnect:(UIScene *)scene {
    id delegate = [self horizonWinitDelegate];
    if (delegate) ((void (*)(id, SEL, id))objc_msgSend)(delegate, @selector(sceneDidDisconnect:), scene);
    // Called as the scene is being released by the system.
    // This occurs shortly after the scene enters the background, or when its session is discarded.
    // Release any resources associated with this scene that can be re-created the next time the scene connects.
    // The scene may re-connect later, as its session was not neccessarily discarded (see `application:didDiscardSceneSessions` instead).
}


- (void)sceneDidBecomeActive:(UIScene *)scene {
    id delegate = [self horizonWinitDelegate];
    if (delegate) ((void (*)(id, SEL, id))objc_msgSend)(delegate, @selector(sceneDidBecomeActive:), scene);
    // Called when the scene has moved from an inactive state to an active state.
    // Use this method to restart any tasks that were paused (or not yet started) when the scene was inactive.
}


- (void)sceneWillResignActive:(UIScene *)scene {
    RLMLauncher_releaseHostedControls();
    id delegate = [self horizonWinitDelegate];
    if (delegate) ((void (*)(id, SEL, id))objc_msgSend)(delegate, @selector(sceneWillResignActive:), scene);
    // Called when the scene will move from an active state to an inactive state.
    // This may occur due to temporary interruptions (ex. an incoming phone call).
}


- (void)sceneWillEnterForeground:(UIScene *)scene {
    id delegate = [self horizonWinitDelegate];
    if (delegate) ((void (*)(id, SEL, id))objc_msgSend)(delegate, @selector(sceneWillEnterForeground:), scene);
    // Called as the scene transitions from the background to the foreground.
    // Use this method to undo the changes made on entering the background.
}


- (void)sceneDidEnterBackground:(UIScene *)scene {
    id delegate = [self horizonWinitDelegate];
    if (delegate) ((void (*)(id, SEL, id))objc_msgSend)(delegate, @selector(sceneDidEnterBackground:), scene);
    // Called as the scene transitions from the foreground to the background.
    // Use this method to save data, release shared resources, and store enough scene-specific state information
    // to restore the scene back to its current state.
    CallbackBridge_pauseGameIfNeed();
}

@end
