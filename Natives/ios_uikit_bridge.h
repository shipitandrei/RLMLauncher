#pragma once
#import <UIKit/UIKit.h>
#import <stdbool.h>
#import <stdint.h>

void showDialog(NSString *title, NSString *message);
void UIKit_launchMinecraftSurfaceVC(UIWindow *window, NSDictionary *metadata);
void UIKit_returnToSplitView(void);
void launchInitialViewController(UIWindow *window);

void RLMLauncher_returnToLauncher(void);
void RLMLauncher_showRestartNotice(void);
void RLMLauncher_attachControls(void);
bool RLMLauncher_horizonControlsActive(void);

// Native Horizon input API: typed controls, never synthesized keyboard events.
// Button IDs: 0 jump, 1 sprint, 2 attack, 3 use, 4 players, 5 sneak.
void horizon_control_stick(float x, float y);
void horizon_control_button(uint32_t button, bool down);
void horizon_control_tap(uint32_t button);
