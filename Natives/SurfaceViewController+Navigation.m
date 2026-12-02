#import <objc/runtime.h>
#import <objc/message.h>
#import "CustomControlsViewController.h"
#import "LauncherPreferences.h"
#import "LauncherPreferencesViewController.h"
#import "PLProfiles.h"
#import "SurfaceViewController.h"
#import "utils.h"

@interface AmethystNavigationMenu () <UIGestureRecognizerDelegate, UITableViewDataSource, UITableViewDelegate>
@property(nonatomic, weak) UIViewController *owner;
@property(nonatomic, strong) UIView *rootView;
@property(nonatomic, strong) UIView *touchView;
@property(nonatomic, strong) UIView *controlsView;
@property(nonatomic, strong) PLLogOutputView *logOutputView;
@property(nonatomic, strong) UIView *menuSwipeView;
@property(nonatomic, strong) UITableView *menuView;
@property(nonatomic, strong) UIScreenEdgePanGestureRecognizer *edgeGesture;
@property(nonatomic, strong) NSArray *menuArray;
@property(nonatomic) CGPoint lastCenterPoint;
@end

@implementation AmethystNavigationMenu

- (instancetype)initWithOwner:(UIViewController *)owner rootView:(UIView *)rootView
                    touchView:(UIView *)touchView controlsView:(UIView *)controlsView
                 logOutputView:(PLLogOutputView *)logOutputView {
    self = [super init];
    if (!self) return nil;
    _owner = owner;
    _rootView = rootView;
    _touchView = touchView;
    _controlsView = controlsView;
    _logOutputView = logOutputView;

    UIPanGestureRecognizer *menuPanGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleRightEdge:)];
    menuPanGesture.delegate = self;

    UIView *menuSwipeLineView = [[UIView alloc] initWithFrame:CGRectMake(11.0, rootView.frame.size.height/2 - 100.0, 8.0, 200.0)];
    menuSwipeLineView.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    menuSwipeLineView.backgroundColor = UIColor.whiteColor;
    menuSwipeLineView.layer.cornerRadius = 4;
    menuSwipeLineView.userInteractionEnabled = NO;

    UIView *menuSwipeView = [[UIView alloc] initWithFrame:CGRectMake(owner.view.frame.size.width, 0, 30.0, owner.view.frame.size.height)];
    menuSwipeView.autoresizingMask = UIViewAutoresizingFlexibleHeight | UIViewAutoresizingFlexibleLeftMargin;
    menuSwipeView.backgroundColor = [UIColor colorWithRed:0 green:0 blue:0 alpha:0.1];
    [menuSwipeView addGestureRecognizer:menuPanGesture];
    [menuSwipeView addSubview:menuSwipeLineView];
    [rootView addSubview:menuSwipeView];
    _menuSwipeView = menuSwipeView;

    _menuArray = @[@"game.menu.force_close", @"game.menu.log_output", @"game.menu.custom_controls", @"Settings"];
    _menuView = [[UITableView alloc] initWithFrame:CGRectMake(owner.view.frame.size.width + 30.0, 0,
        owner.view.frame.size.width * 0.3 - 36.0 * 0.7, owner.view.frame.size.height)];
    _menuView.dataSource = self;
    _menuView.delegate = self;
    _menuView.hidden = YES;
    _menuView.layer.cornerRadius = 12;
    _menuView.scrollEnabled = NO;
    _menuView.separatorInset = UIEdgeInsetsZero;
    [owner.view addSubview:_menuView];
    return self;
}

- (void)setup {
    self.edgeGesture = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(handleRightEdge:)];
    self.edgeGesture.edges = UIRectEdgeRight;
    self.edgeGesture.delegate = self;
    [self.touchView addGestureRecognizer:self.edgeGesture];
}

- (void)animateMenuScale:(CGFloat)scale duration:(CGFloat)duration {
    CGFloat centerX = self.rootView.bounds.size.width / 2;
    CGFloat centerY = self.rootView.bounds.size.height / 2;
    [UIView animateWithDuration:duration delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.lastCenterPoint = CGPointMake(centerX * scale, self.lastCenterPoint.y);
        self.rootView.center = CGPointMake(self.lastCenterPoint.x, centerY);
        self.rootView.transform = CGAffineTransformScale(CGAffineTransformIdentity, scale, scale);
        self.menuView.transform = CGAffineTransformScale(CGAffineTransformIdentity, (1.1-scale)*2.5, (1.1-scale)*2.5);
        self.menuView.frame = CGRectMake(self.rootView.frame.size.width, self.rootView.frame.origin.y, self.menuView.frame.size.width, self.menuView.contentSize.height);
    } completion:^(BOOL finished) {
        self.menuView.hidden = scale == 1.0;
        [self.owner setNeedsUpdateOfHomeIndicatorAutoHidden];
        [self.owner setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
        [self.owner setNeedsStatusBarAppearanceUpdate];
    }];
}

- (void)handleRightEdge:(UIPanGestureRecognizer *)sender {
    if (self.lastCenterPoint.y == 0) {
        self.lastCenterPoint = self.rootView.center;
        self.lastCenterPoint = CGPointMake(self.lastCenterPoint.x, 1);
    }
    CGFloat centerX = self.rootView.bounds.size.width / 2;
    CGFloat centerY = self.rootView.bounds.size.height / 2;
    CGPoint translation = [sender translationInView:sender.view];
    if (sender.state == UIGestureRecognizerStateBegan) {
        self.menuView.hidden = NO;
    } else if (sender.state == UIGestureRecognizerStateChanged) {
        self.rootView.center = CGPointMake(self.lastCenterPoint.x + translation.x/2, centerY + translation.y/10.0);
        CGFloat scale = MAX(0.7, self.rootView.center.x / centerX);
        self.rootView.transform = CGAffineTransformScale(CGAffineTransformIdentity, scale, scale);
        self.menuView.frame = CGRectMake(self.rootView.frame.size.width, self.rootView.frame.origin.y, self.menuView.frame.size.width, self.menuView.contentSize.height);
        self.menuView.transform = CGAffineTransformScale(CGAffineTransformIdentity, (1.1-scale)*2.5, (1.1-scale)*2.5);
    } else {
        CGPoint velocity = [sender velocityInView:sender.view];
        CGFloat scale = velocity.x >= 0 ? 1 : 0.7;
        CGFloat duration = fabs(self.rootView.center.x - centerX * scale) / centerX + 0.1;
        duration = MIN(0.4, duration);
        [self animateMenuScale:scale duration:duration];
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.menuArray.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"];
    if (cell == nil) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"cell"];
    cell.backgroundColor = UIColor.systemFillColor;
    cell.textLabel.text = localize(self.menuArray[indexPath.row], nil);
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    if ([self.owner respondsToSelector:@selector(didSelectMenuItem:)]) {
        ((void (*)(id, SEL, int))objc_msgSend)(self.owner, @selector(didSelectMenuItem:), (int)indexPath.row);
    }
}

- (void)closeMenu {
    [self animateMenuScale:1.0 duration:0.5];
}

- (void)invalidate {
    [self.edgeGesture.view removeGestureRecognizer:self.edgeGesture];
    [self.menuSwipeView removeFromSuperview];
    [self.menuView removeFromSuperview];
}

- (void)actionForceClose {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil
        message:localize(@"game.menu.confirm.force_close", nil) preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleDefault handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [UIView animateWithDuration:0.4 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
            self.rootView.center = CGPointMake(self.rootView.bounds.size.width / -2.0, self.rootView.center.y);
            self.menuView.frame = CGRectMake(self.owner.view.frame.size.width, 0, 0, 0);
        } completion:^(BOOL finished) {
            if (fatalExitGroup == nil) exit(0); else dispatch_group_leave(fatalExitGroup);
        }];
    }]];
    [self.owner presentViewController:alert animated:YES completion:nil];
}

- (void)viewWillTransitionToSize:(CGRect)frame {
    if (self.rootView.transform.a != 0) {
        CGFloat centerX = self.rootView.bounds.size.width / 2;
        CGFloat centerY = self.rootView.bounds.size.height / 2;
        self.rootView.center = self.lastCenterPoint = CGPointMake(centerX * self.rootView.transform.a, centerY);
    }
    self.menuView.frame = CGRectMake(self.rootView.frame.size.width, self.rootView.frame.origin.y,
        frame.size.width*0.3 - 30.0*0.7, self.menuView.contentSize.height);
}

- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {
    return self.menuView.hidden ? (UIRectEdgeBottom | UIRectEdgeRight) : 0;
}
- (BOOL)prefersHomeIndicatorAutoHidden {
    return self.menuView.hidden && getPrefBool(@"debug.debug_hide_home_indicator");
}
- (BOOL)prefersStatusBarHidden { return self.menuView.hidden; }

@end

@implementation SurfaceViewController(Navigation)

static char RLMAmethystNavigationMenuKey;
- (AmethystNavigationMenu *)amethystNavigationMenu {
    return objc_getAssociatedObject(self, &RLMAmethystNavigationMenuKey);
}
- (void)setAmethystNavigationMenu:(AmethystNavigationMenu *)menu {
    objc_setAssociatedObject(self, &RLMAmethystNavigationMenuKey, menu, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)initCategory_Navigation {
    self.amethystNavigationMenu = [[AmethystNavigationMenu alloc] initWithOwner:self rootView:self.rootView
        touchView:self.touchView controlsView:self.ctrlView logOutputView:self.logOutputView];
    self.menuView = self.amethystNavigationMenu.menuView;
    self.menuArray = @[@"game.menu.force_close", @"game.menu.log_output", @"game.menu.custom_controls", @"Settings"];
}
- (void)setupCategory_Navigation { [self.amethystNavigationMenu setup]; self.edgeGesture = self.amethystNavigationMenu.edgeGesture; }
- (void)animateMenuScale:(CGFloat)scale duration:(CGFloat)duration { [self.amethystNavigationMenu animateMenuScale:scale duration:duration]; }
- (void)handleRightEdge:(UIPanGestureRecognizer *)sender { [self.amethystNavigationMenu handleRightEdge:sender]; }
- (void)actionOpenNavigationMenu { [self.amethystNavigationMenu animateMenuScale:0.7 duration:0.3]; }

- (void)actionForceClose { [self.amethystNavigationMenu actionForceClose]; }
- (void)actionOpenCustomControls {
    [self animateMenuScale:1 duration:0.5];
    [self.ctrlView removeAllButtons];
    CustomControlsViewController *vc = [[CustomControlsViewController alloc] init];
    vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
    vc.setDefaultCtrl = ^(NSString *name){ if (PLProfiles.current.selectedProfile[@"defaultTouchCtrl"]) PLProfiles.current.selectedProfile[@"defaultTouchCtrl"] = name; else setPrefObject(@"control.default_ctrl", name); };
    vc.getDefaultCtrl = ^{ return [PLProfiles resolveKeyForCurrentProfile:@"defaultTouchCtrl"]; };
    [self presentViewController:vc animated:NO completion:nil];
}
- (void)actionOpenPreferences {
    [self.amethystNavigationMenu closeMenu];
    LauncherPreferencesViewController *vc = [[LauncherPreferencesViewController alloc] init];
    [self presentViewController:vc animated:YES completion:nil];
}
- (void)didSelectMenuItem:(int)item {
    switch (item) {
        case 0: [self actionForceClose]; break;
        case 1: [self.logOutputView actionToggleLogOutput]; break;
        case 2: [self actionOpenCustomControls]; break;
        case 3: [self actionOpenPreferences]; break;
    }
}
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures { return [self.amethystNavigationMenu preferredScreenEdgesDeferringSystemGestures]; }
- (BOOL)prefersHomeIndicatorAutoHidden { return [self.amethystNavigationMenu prefersHomeIndicatorAutoHidden]; }
- (BOOL)prefersStatusBarHidden { return [self.amethystNavigationMenu prefersStatusBarHidden]; }
- (void)viewWillTransitionToSize_Navigation:(CGRect)frame { [self.amethystNavigationMenu viewWillTransitionToSize:frame]; }

@end
