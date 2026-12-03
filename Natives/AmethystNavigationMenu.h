#import <UIKit/UIKit.h>
#import "PLLogOutputView.h"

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
