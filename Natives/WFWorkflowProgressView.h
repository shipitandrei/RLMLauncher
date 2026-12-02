#pragma once

#import <UIKit/UIKit.h>

// Private class from WorkflowUIServices, loaded at runtime by DownloadProgressViewController.
// The interface only declares the members that controller uses.
@interface WFWorkflowProgressView : UIView
@property(nonatomic) CGFloat fractionCompleted;
@property(nonatomic) CGFloat stopSize;
@property(nonatomic, strong) UIColor *resolvedTintColor;
- (void)transitionCompletedLayerToVisible:(BOOL)visible animated:(BOOL)animated haptic:(BOOL)haptic;
- (void)transitionRunningLayerToVisible:(BOOL)visible animated:(BOOL)animated;
- (void)reset;
@end
