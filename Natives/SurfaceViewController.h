#import <UIKit/UIKit.h>
#import "UIKit+hook.h"

#import "customcontrols/ControlLayout.h"
#import "PLLogOutputView.h"

@class AmethystNavigationMenu;

// The removed Java-era view has no header in this integration; the type is only used as a
// pointer in this interface.
@class GameSurfaceView;

extern BOOL canAppendToLog;
extern dispatch_group_t fatalExitGroup;

CGRect virtualMouseFrame;
CGPoint lastVirtualMousePoint;

@interface SurfaceViewController : UIViewController

@property(nonatomic) ControlLayout *ctrlView;
@property(nonatomic) GameSurfaceView* surfaceView;
@property(nonatomic) UIView *touchView;
@property UIImageView* mousePointerView;
@property(nonatomic) UIPanGestureRecognizer* scrollPanGesture;

@property(nonatomic) UIView* rootView;

- (instancetype)initWithMetadata:(NSDictionary *)metadata;
- (void)sendTouchPoint:(CGPoint)location withEvent:(int)event;
- (void)updateSavedResolution;
- (void)updateGrabState;

+ (GameSurfaceView *)surface;
+ (BOOL)isRunning;

// LogView category
@property(nonatomic) PLLogOutputView* logOutputView;

// Navigation category
@property(nonatomic) NSArray *menuArray;
@property(nonatomic) UITableView *menuView;
@property(nonatomic) UIScreenEdgePanGestureRecognizer* edgeGesture;
@property(nonatomic, strong) AmethystNavigationMenu *amethystNavigationMenu;

@end

@interface SurfaceViewController(ExternalDisplay)

- (void)switchToExternalDisplay;
- (void)switchToInternalDisplay;

@end

@interface SurfaceViewController(LogView)
@end

@interface AmethystNavigationMenu : NSObject
@property(nonatomic, readonly) UITableView *menuView;
@property(nonatomic, readonly) UIScreenEdgePanGestureRecognizer *edgeGesture;
- (instancetype)initWithOwner:(UIViewController *)owner rootView:(UIView *)rootView
                    touchView:(UIView *)touchView controlsView:(UIView *)controlsView
                 logOutputView:(PLLogOutputView *)logOutputView;
- (void)setup;
- (void)animateMenuScale:(CGFloat)scale duration:(CGFloat)duration;
- (void)handleRightEdge:(UIPanGestureRecognizer *)sender;
- (void)closeMenu;
- (void)invalidate;
- (void)actionForceClose;
- (void)viewWillTransitionToSize:(CGRect)frame;
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures;
- (BOOL)prefersHomeIndicatorAutoHidden;
- (BOOL)prefersStatusBarHidden;
@end

@interface SurfaceViewController(Navigation)<UIGestureRecognizerDelegate, UITableViewDataSource, UITableViewDelegate>

- (void)actionOpenNavigationMenu;
- (void)didSelectMenuItem:(int)item;
- (void)viewWillTransitionToSize_Navigation:(CGRect)frame;

@end
