#pragma once
#import <UIKit/UIKit.h>
#import <stdbool.h>
#import <stdint.h>

void showDialog(NSString *title, NSString *message);
void UIKit_launchMinecraftSurfaceVC(UIWindow *window, NSDictionary *metadata);
void UIKit_returnToSplitView(void);
void launchInitialViewController(UIWindow *window);

void RLMLauncher_returnToLauncher(void);
void RLMLauncher_setKeyboardVisible(bool visible);
void RLMLauncher_showRestartNotice(void);
void RLMLauncher_showHorizonLaunchError(const char *message);
void RLMLauncher_requestAssetImport(void);
// Same picker, but `completion(YES)` runs once every archive is in place and `completion(NO)` if the
// player cancels or the import is incomplete. With no completion the engine is started on success.
void RLMLauncher_requestAssetImportWithCompletion(void (^completion)(BOOL imported));
// Feed Horizon game-download progress into Amethyst native NSProgress.
void RLMLauncher_updateAmethystDownloadProgress(uint64_t done, uint64_t total);
void RLMLauncher_finishAmethystDownloadProgress(void);
bool RLMLauncher_horizonControlsActive(void);
void RLMLauncher_refreshHostedPreferences(void);
void RLMLauncher_releaseHostedControls(void);
bool RLMLauncher_isGameplayWindowFocused(void);
void RLMLauncher_embedWinitController(void *controller);

// Native Horizon input API: typed controls plus GLFW-key-compatible input events.
// Button IDs: 0 jump, 1 sprint, 2 attack, 3 use, 4 players, 5 sneak.
void horizon_control_stick(float x, float y);
void horizon_control_scroll(float x, float y);
void horizon_control_button(uint32_t button, bool down);
void horizon_control_tap(uint32_t button);
void horizon_control_virtual_mouse_toggle(void);
void horizon_control_key(int32_t keycode, bool down);
void horizon_control_text(const char *text);

// Horizon's native account-provider bridge. Only metadata crosses this boundary; provider
// credentials remain in Horizon's sealed SecretStore.
bool horizon_account_ely_sign_in(const char *username, const char *password, const char *otp);
bool horizon_account_select(const char *key);
bool horizon_account_add_offline(const char *name);
bool horizon_account_import_offline_profiles(const char *names_json);
bool horizon_account_remove(const char *key);
char *horizon_account_state_json(void);
void horizon_account_string_free(char *value);

// Horizon's game download and preparation, run before the engine starts so Amethyst's own UI can
// show them. Each call advances the setup one step and returns its state as JSON (free it with
// horizon_account_string_free): {state, title, detail, progress (-1 when unknown), downloaded,
// total, missing}, where state is checking, downloading, preparing, account, needs_assets, ready
// or failed. horizon_setup_retry restarts what failed.
char *horizon_setup_state_json(void);
bool horizon_setup_retry(void);
