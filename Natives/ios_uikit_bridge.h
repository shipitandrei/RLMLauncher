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
void RLMLauncher_showHorizonLaunchError(const char *message);
void RLMLauncher_requestAssetImport(void);
void RLMLauncher_refreshPlayEnabled(void);
// Feed Horizon's genuine game-download progress into Amethyst native NSProgress.
// done/total = bytes; files/files_total = file counts; downloaded_bytes = verified bytes fetched.
void RLMLauncher_updateAmethystDownloadProgress(uint64_t done, uint64_t total, uint64_t files, uint64_t files_total, uint64_t downloaded_bytes);
void RLMLauncher_finishAmethystDownloadProgress(void);

// Horizon backend ownership bridge (no Horizon UI). Amethyst renders; Horizon does the work.
extern void horizon_cancel_download(void);   // cancel in-progress download; what was fetched stays for resume
extern void horizon_request_download(void);  // start/resume existing backend downloader
extern char *horizon_download_state_json(void);  // real state + progress; free with horizon_engine_string_free
extern char *horizon_install_state_json(void);   // real readiness (files/prepared/ready/version); free with horizon_engine_string_free
extern void horizon_engine_string_free(char *value);
UIViewController *RLMLauncher_activeGameplayHost(void);
bool RLMLauncher_horizonControlsActive(void);
void RLMLauncher_refreshHostedPreferences(void);
void RLMLauncher_releaseHostedControls(void);
bool RLMLauncher_isGameplayWindowFocused(void);
void RLMLauncher_embedWinitController(void *controller);
void RLMLauncher_showHostedGameplay(void);

// Native Horizon input API: typed controls plus GLFW-key-compatible input events.
// Button IDs: 0 jump, 1 sprint, 2 attack, 3 use, 4 players, 5 sneak.
void horizon_control_stick(float x, float y);
void horizon_control_look(float x, float y);
void horizon_control_scroll(float x, float y);
void horizon_control_mouse_move(double x, double y);
void horizon_control_mouse_motion(double x, double y);
void horizon_control_mouse_button(int32_t button, bool down);
void horizon_control_button(uint32_t button, bool down);
void horizon_control_tap(uint32_t button);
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
