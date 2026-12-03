#import "ControllerInput.h"
#import "../LauncherPreferences.h"
#import "../PLProfiles.h"
#import "../SurfaceViewController.h"
#import "../utils.h"
#import "../ios_uikit_bridge.h"

#include "../glfw_keycodes.h"

// Left thumbstick directions
#define DIRECTION_EAST 0
#define DIRECTION_NORTH_EAST 1
//#define DIRECTION_NORTH 2
#define DIRECTION_NORTH_WEST 3
//#define DIRECTION_WEST 4
#define DIRECTION_SOUTH_WEST 5
//#define DIRECTION_SOUTH 6
#define DIRECTION_SOUTH_EAST 7
#define MOUSE_MAX_ACCELERATION 2

CFAbsoluteTime lastFrameTime;
CGFloat lastXValue; // lastHorizontalValue
CGFloat lastYValue; // lastVerticalValue

@implementation ControllerInput

NSMutableDictionary *gameMap, *menuMap;
BOOL leftShiftHeld;
static NSMutableSet<NSNumber *> *horizonHeldKeycodes;
static NSMutableSet<NSNumber *> *horizonHeldButtons;

+ (void)initKeycodeTable {
    if (gameMap && menuMap) {
        return;
    }
    
    NSString *controlFile = [PLProfiles resolveKeyForCurrentProfile:@"defaultGamepadCtrl"];
    NSString *gamepadPath = [NSString stringWithFormat:@"%s/controlmap/gamepads/%@", getenv("AME_HOME"), controlFile];
    NSMutableDictionary *gamepadJSON = parseJSONFromFile(gamepadPath);
    
    gameMap = gamepadJSON[@"mGameMappingList"];
    menuMap = gamepadJSON[@"mMenuMappingList"];
}

+ (void)sendKeyEvent:(int)controllerKeycode pressed:(BOOL)pressed {
    int keycode = GLFW_KEY_UNKNOWN;
    __block NSMutableDictionary *mapping;
    if (isGrabbing || RLMLauncher_horizonControlsActive()) {
        // Horizon owns the active game window; use Amethyst's gameplay controller map
        // instead of the legacy Java pointer-grab flag, which Horizon never sets.
        mapping = gameMap;
    } else {
        mapping = menuMap;
    }
    
    for (NSMutableDictionary *buttonDict in mapping) {
        if(controllerKeycode == [buttonDict[@"gamepad_button"] intValue]) {
            keycode = [buttonDict[@"keycode"] intValue];
        }
    }

    BOOL horizonActive = RLMLauncher_horizonControlsActive();
    if (horizonActive && pressed && !RLMLauncher_isGameplayWindowFocused()) return;
    if (keycode == GLFW_KEY_UNKNOWN) {
        return;
    }
    if (keycode == -GLFW_KEY_LEFT_SHIFT) {
        // Preserve Amethyst's legacy toggle-sprint gamepad binding.
        if (!pressed) {
            leftShiftHeld = !leftShiftHeld;
            if (!horizonHeldButtons) horizonHeldButtons = [NSMutableSet set];
            if (leftShiftHeld) [horizonHeldButtons addObject:@1];
            else [horizonHeldButtons removeObject:@1];
            horizon_control_button(1, leftShiftHeld);
        }
        return;
    }
    if (keycode == SPECIALBTN_MOUSEPRI) {
        if (!horizonHeldButtons) horizonHeldButtons = [NSMutableSet set];
        if (pressed) [horizonHeldButtons addObject:@2]; else [horizonHeldButtons removeObject:@2];
        horizon_control_button(2, pressed);
    } else if (keycode == SPECIALBTN_MOUSESEC) {
        if (!horizonHeldButtons) horizonHeldButtons = [NSMutableSet set];
        if (pressed) [horizonHeldButtons addObject:@3]; else [horizonHeldButtons removeObject:@3];
        horizon_control_button(3, pressed);
    } else if (keycode == SPECIALBTN_MOUSEMID) {
        if (pressed) horizon_control_tap(6);
    } else if (keycode == SPECIALBTN_SCROLLUP) {
        if (RLMLauncher_horizonControlsActive()) {
            if (pressed) horizon_control_scroll(0.0f, 1.0f);
        } else {
            CallbackBridge_nativeSendScroll(0, pressed ? 1 : 0);
        }
    } else if (keycode == SPECIALBTN_SCROLLDOWN) {
        if (RLMLauncher_horizonControlsActive()) {
            if (pressed) horizon_control_scroll(0.0f, -1.0f);
        } else {
            CallbackBridge_nativeSendScroll(0, pressed ? -1 : 0);
        }
    } else if (keycode > 0) {
        if (horizonActive) {
            if (!horizonHeldKeycodes) horizonHeldKeycodes = [NSMutableSet set];
            if (pressed) [horizonHeldKeycodes addObject:@(keycode)];
            else [horizonHeldKeycodes removeObject:@(keycode)];
        }
        horizon_control_key(keycode, pressed);
    }
}

+ (void)releaseAllInputs {
    if (horizonHeldKeycodes) {
        for (NSNumber *keycode in horizonHeldKeycodes.allObjects) {
            horizon_control_key(keycode.intValue, false);
        }
        [horizonHeldKeycodes removeAllObjects];
    }
    if (horizonHeldButtons) {
        for (NSNumber *button in horizonHeldButtons.allObjects) {
            horizon_control_button(button.unsignedIntValue, false);
        }
        [horizonHeldButtons removeAllObjects];
    }
    if (leftShiftHeld) {
        leftShiftHeld = NO;
        horizon_control_button(1, false);
    }
    horizon_control_stick(0.0f, 0.0f);
    horizon_control_look(0.0f, 0.0f);
}

+ (void)registerControllerCallbacks:(GCController *)controller {
    GCExtendedGamepad *gamepad = controller.extendedGamepad;

    gamepad.leftShoulder.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_LEFT_BUMPER pressed:pressed];
    };
    gamepad.rightShoulder.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_RIGHT_BUMPER pressed:pressed];
    };

    gamepad.leftTrigger.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_LEFT_TRIGGER pressed:pressed];
    };
    gamepad.rightTrigger.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_RIGHT_TRIGGER pressed:pressed];
    };
    gamepad.buttonOptions.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_BACK pressed:pressed];
    };
    gamepad.buttonMenu.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_START pressed:pressed];
    };
    gamepad.buttonHome.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_GUIDE pressed:pressed];
    };

    gamepad.buttonA.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_A pressed:pressed];
    };
    gamepad.buttonB.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_B pressed:pressed];
    };
    gamepad.buttonX.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_X pressed:pressed];
    };
    gamepad.buttonY.pressedChangedHandler = ^(GCControllerButtonInput *button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_Y pressed:pressed];
    };

    gamepad.dpad.up.pressedChangedHandler = ^(GCControllerButtonInput * _Nonnull button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_DPAD_UP pressed:pressed];
    };
    gamepad.dpad.down.pressedChangedHandler = ^(GCControllerButtonInput * _Nonnull button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_DPAD_DOWN pressed:pressed];
    };
    gamepad.dpad.left.pressedChangedHandler = ^(GCControllerButtonInput * _Nonnull button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_DPAD_LEFT pressed:pressed];
    };
    gamepad.dpad.right.pressedChangedHandler = ^(GCControllerButtonInput * _Nonnull button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_DPAD_RIGHT pressed:pressed];
    };

    gamepad.leftThumbstick.valueChangedHandler = ^(GCControllerDirectionPad * _Nonnull dpad, float xValue, float yValue) {
        if (RLMLauncher_horizonControlsActive()) {
            // The hosted Horizon game has no legacy pointer-grab state. Feed the
            // physical left stick into Horizon's native pad movement input directly.
            horizon_control_stick(xValue, yValue);
            return;
        }
        if (!isGrabbing) {
            // Update virtual mouse position
            lastXValue = xValue;
            lastYValue = yValue;
            return;
        }

        static char lastLThumbDirection = -2;
        char direction = -1;
        if (xValue != 0 && yValue != 0) {
            CGFloat degree = atan2f(yValue, xValue) * (180.0 / M_PI);
            if (degree < 0) {
                degree += 360;
            }
            direction = (int)((degree+22.5)/45.0) % 8;
        }
        if (lastLThumbDirection == direction) {
            return;
        }

        // Update WASD states
        horizon_control_key(GLFW_KEY_W, direction >= DIRECTION_NORTH_EAST &&
            direction <= DIRECTION_NORTH_WEST);
        horizon_control_key(GLFW_KEY_A, direction >= DIRECTION_NORTH_WEST &&
            direction <= DIRECTION_SOUTH_WEST);
        horizon_control_key(GLFW_KEY_S, direction >= DIRECTION_SOUTH_WEST &&
            direction <= DIRECTION_SOUTH_EAST);
        horizon_control_key(GLFW_KEY_D, direction == DIRECTION_SOUTH_EAST ||
            direction == DIRECTION_EAST ||
            direction == DIRECTION_NORTH_EAST);

        lastLThumbDirection = direction;
    };
    gamepad.rightThumbstick.valueChangedHandler = ^(GCControllerDirectionPad * _Nonnull dpad, float xValue, float yValue) {
        if (RLMLauncher_horizonControlsActive()) {
            // Horizon consumes right-stick state through its own pad look calculation.
            horizon_control_look(xValue, yValue);
        } else if (isGrabbing) {
            lastXValue = xValue;
            lastYValue = yValue;
        }
    };
    gamepad.leftThumbstickButton.pressedChangedHandler = ^(GCControllerButtonInput * _Nonnull button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_LEFT_THUMB pressed:pressed];
    };
    gamepad.rightThumbstickButton.pressedChangedHandler = ^(GCControllerButtonInput * _Nonnull button, float value, BOOL pressed) {
        [self sendKeyEvent:GLFW_GAMEPAD_BUTTON_RIGHT_THUMB pressed:pressed];
    };
}

/**
 * Send the new mouse position, computing the delta
 */
+ (void)tick {
    // There isn't a convenient way to get ns, use ms at this point
    CGFloat frameTime = CACurrentMediaTime();
    // GameController automatically performs deadzone calculations
    // so we just take the raw input
    if (lastFrameTime != 0 && (lastXValue != 0 || lastYValue != 0)) {
        CGFloat acceleration = pow(MathUtils_dist(0, 0, lastXValue, lastYValue), MOUSE_MAX_ACCELERATION); // magnitude
        if (acceleration > 1) acceleration = 1;

        // Compute delta since last tick time
        CGFloat deltaX = lastXValue * acceleration * 18;
        CGFloat deltaY = -lastYValue * acceleration * 18;
        CGFloat deltaTimeScale = (frameTime - lastFrameTime) / (1.0/60.0); // Scale of 1 = 60Hz
        deltaX *= deltaTimeScale;
        deltaY *= deltaTimeScale;

        SurfaceViewController *vc = (id)UIWindow.mainWindow.rootViewController;
        [vc sendTouchPoint:CGPointMake(deltaX, deltaY) withEvent:ACTION_MOVE_MOTION];
    }
    lastFrameTime = frameTime;
}

+ (void)unregisterControllerCallbacks:(GCController *)controller {
    GCExtendedGamepad *gamepad = controller.extendedGamepad;
    gamepad.leftShoulder.pressedChangedHandler = nil;
    gamepad.rightShoulder.pressedChangedHandler = nil;
    gamepad.leftTrigger.pressedChangedHandler = nil;
    gamepad.rightTrigger.pressedChangedHandler = nil;
    gamepad.buttonOptions.pressedChangedHandler = nil;
    gamepad.buttonMenu.pressedChangedHandler = nil;
    gamepad.buttonHome.pressedChangedHandler = nil;
    gamepad.buttonA.pressedChangedHandler = nil;
    gamepad.buttonB.pressedChangedHandler = nil;
    gamepad.buttonX.pressedChangedHandler = nil;
    gamepad.buttonY.pressedChangedHandler = nil;
    gamepad.dpad.up.pressedChangedHandler = nil;
    gamepad.dpad.down.pressedChangedHandler = nil;
    gamepad.dpad.left.pressedChangedHandler = nil;
    gamepad.dpad.right.pressedChangedHandler = nil;
    gamepad.leftThumbstick.valueChangedHandler = nil;
    gamepad.rightThumbstick.valueChangedHandler = nil;
    gamepad.leftThumbstickButton.pressedChangedHandler = nil;
    gamepad.rightThumbstickButton.pressedChangedHandler = nil;
}

@end
