#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "AFNetworking.h"
#import "authenticator/BaseAuthenticator.h"
#import "CustomControlsViewController.h"
#import "DownloadProgressViewController.h"
#import "MinecraftResourceDownloadTask.h"
#import "LauncherMenuViewController.h"
#import "LauncherNavigationController.h"
#import "LauncherPreferences.h"
#import "PickTextField.h"
#import "PLPickerView.h"
#import "PLProfiles.h"
#import "UIKit+AFNetworking.h"
#import "UIKit+hook.h"
#import "ios_uikit_bridge.h"
#import "utils.h"

#import <objc/runtime.h>
#include <string.h>

#define AUTORESIZE_MASKS UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin

@interface LauncherNavigationController () <UIPickerViewDataSource, PLPickerViewDelegate, UIPopoverPresentationControllerDelegate> {
}

@property(nonatomic) NSArray* globalToolbarItems;
@property(nonatomic) PLPickerView* versionPickerView;
@property(nonatomic) PickTextField* versionTextField;
@property(nonatomic) UIButton* buttonInstall;
@property(nonatomic) UIBarButtonItem* buttonInstallItem;
@property(nonatomic) int profileSelectedAt;
@property(nonatomic, strong) NSTimer *horizonLaunchPollTimer;
@property(nonatomic) NSInteger horizonLaunchPollAttempts;
@property(nonatomic, copy) NSDictionary *horizonLaunchExpectedAccount;
@property(nonatomic) BOOL horizonLaunchExpectedEly;
@property(nonatomic, strong) MinecraftResourceDownloadTask *hostedDownloadTask;
@property(nonatomic, strong) UINavigationController *hostedProgressVC;
@property(nonatomic) uint64_t hostedLastBytes;
@property(nonatomic, strong) NSDate *hostedLastSampleDate;

@end

@implementation LauncherNavigationController

- (void)viewDidLoad
{
    [super viewDidLoad];

    if ([self respondsToSelector:@selector(setNeedsUpdateOfScreenEdgesDeferringSystemGestures)]) {
        [self setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
    }
    UIToolbar *targetToolbar = self.toolbar;
    BOOL hasLiquidGlass = RLMLiquidGlassEnabled();
    
    if(hasLiquidGlass) {
        self.versionTextField = [[PickTextField alloc] initWithFrame:CGRectMake(0, 0, MIN(self.view.frame.size.width,self.view.frame.size.height)*0.8 - 40, 36)];
        self.progressViewMain = [[UIProgressView alloc] initWithFrame:CGRectMake(20, -5, self.versionTextField.frame.size.width-40, 0)];
    } else {
        self.versionTextField = [[PickTextField alloc] initWithFrame:CGRectMake(4, 4, self.toolbar.frame.size.width * 0.8 - 8, self.toolbar.frame.size.height - 8)];
        self.progressViewMain = [[UIProgressView alloc] initWithFrame:CGRectMake(0, 0, targetToolbar.frame.size.width, 0)];
    }
    [self.versionTextField addTarget:self.versionTextField action:@selector(resignFirstResponder) forControlEvents:UIControlEventEditingDidEndOnExit];
    self.versionTextField.autoresizingMask = AUTORESIZE_MASKS;
    self.versionTextField.placeholder = @"Specify version...";
    self.versionTextField.leftView = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 40, 40)];
    self.versionTextField.rightView = [[UIImageView alloc] initWithImage:[[UIImage imageNamed:@"SpinnerArrow"] _imageWithSize:CGSizeMake(30, 30)]];
    self.versionTextField.rightView.frame = CGRectMake(0, 0, self.versionTextField.frame.size.height * 0.9, self.versionTextField.frame.size.height * 0.9);
    self.versionTextField.leftViewMode = UITextFieldViewModeAlways;
    self.versionTextField.rightViewMode = UITextFieldViewModeAlways;
    self.versionTextField.textAlignment = NSTextAlignmentCenter;

    self.versionPickerView = [[PLPickerView alloc] init];
    self.versionPickerView.delegate = self;
    self.versionPickerView.dataSource = self;

    [self reloadProfileList];

    self.versionTextField.inputView = self.versionPickerView;
    [self.versionTextField setupDoneButtonWithTarget:self action:@selector(versionClosePicker)];

    UIView *textFieldContainer = nil;
    if(hasLiquidGlass) {
        textFieldContainer = [[UIView alloc] initWithFrame:self.versionTextField.frame];
        [textFieldContainer addSubview:self.progressViewMain];
        self.buttonInstallItem = [[UIBarButtonItem alloc] initWithTitle:localize(@"Play", nil)
                                                                  style:UIBarButtonItemStylePlain
                                                                 target:self
                                                                 action:@selector(performInstallOrShowDetails:)];
        self.buttonInstallItem.enabled = NO;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.buttonInstallItem.buttonGlassView.backgroundColor = [UIColor colorWithRed:121/255.0 green:56/255.0 blue:162/255.0 alpha:0.5];
        });
        [textFieldContainer addSubview:self.versionTextField];
        UIBarButtonItem *textFieldItem = [[UIBarButtonItem alloc] initWithCustomView:textFieldContainer];
        self.globalToolbarItems = @[
            textFieldItem,
            self.buttonInstallItem,
        ];
    } else {
        self.buttonInstall = [UIButton buttonWithType:UIButtonTypeSystem];
        setButtonPointerInteraction(self.buttonInstall);
        [self.buttonInstall setTitle:localize(@"Play", nil) forState:UIControlStateNormal];
        self.buttonInstall.autoresizingMask = AUTORESIZE_MASKS;
        self.buttonInstall.backgroundColor = [UIColor colorWithRed:121/255.0 green:56/255.0 blue:162/255.0 alpha:1.0];
        self.buttonInstall.layer.cornerRadius = 5;
        self.buttonInstall.frame = CGRectMake(self.toolbar.frame.size.width * 0.8, 4, self.toolbar.frame.size.width * 0.2, self.toolbar.frame.size.height - 8);
        self.buttonInstall.tintColor = UIColor.whiteColor;
        self.buttonInstall.enabled = NO;
        [self.buttonInstall addTarget:self action:@selector(performInstallOrShowDetails:) forControlEvents:UIControlEventPrimaryActionTriggered];
        [targetToolbar addSubview:self.progressViewMain];
        [targetToolbar addSubview:self.versionTextField];
        [targetToolbar addSubview:self.buttonInstall];
    }
    
    self.progressViewMain.autoresizingMask = AUTORESIZE_MASKS;
    self.progressViewMain.hidden = YES;
    self.progressText = [[UILabel alloc] initWithFrame:self.versionTextField.frame];
    self.progressText.adjustsFontSizeToFitWidth = YES;
    self.progressText.autoresizingMask = AUTORESIZE_MASKS;
    self.progressText.font = [self.progressText.font fontWithSize:16];
    self.progressText.textAlignment = NSTextAlignmentCenter;
    self.progressText.userInteractionEnabled = YES;
    [self.progressText addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(showHostedDownloadDetails:)]];
    
    if(hasLiquidGlass) {
        [textFieldContainer addSubview:self.progressText];
    } else {
        [targetToolbar addSubview:self.progressText];
    }

    [self fetchRemoteVersionList];

}

- (void)setViewControllers:(NSArray<UIViewController *> *)viewControllers animated:(BOOL)animated {
    [super setViewControllers:viewControllers animated:animated];
    UIViewController *topController = viewControllers.lastObject;
    if (!topController.toolbarItems && self.globalToolbarItems) {
        topController.toolbarItems = self.globalToolbarItems;
    }
}

- (void)fetchLocalVersionList {
    // Kept as a compatibility hook for RLMLauncher's profile-management code.
    // Horizon versions are supplied by the engine catalogue, not GAME_DIR/versions.
    localVersionList = [NSMutableArray new];
}

- (void)fetchRemoteVersionList {
    // The retained RLMLauncher version picker currently contains Horizon 26.3 only.
    // This is deliberately local: do not query Mojang's Java version manifest.
    remoteVersionList = [@[@{
        @"id": @"horizon-26.3",
        @"type": @"horizon",
        @"name": @"RLMLauncher 26.3"
    }] mutableCopy];
    [self refreshPlayEnabled];
}

// Consume Horizon's genuine readiness JSON. No fabricated readiness. The backend reports
// missing/downloading/preparing/ready/failed; we reflect it. Account presence alone is not enough.
- (NSDictionary *)horizonEngineJson:(char *(*)(void))fn {
    if (!fn) return @{};
    char *raw = fn();
    if (raw == NULL) { return @{}; }
    NSData *data = [NSData dataWithBytes:raw length:strlen(raw)];
    if (horizon_engine_string_free) horizon_engine_string_free(raw);
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:kNilOptions error:nil];
    return [parsed isKindOfClass:NSDictionary.class] ? parsed : @{};
}

- (NSDictionary *)horizonInstallState { return [self horizonEngineJson:horizon_install_state_json]; }
- (NSDictionary *)horizonDownloadState { return [self horizonEngineJson:horizon_download_state_json]; }

- (BOOL)horizonEngineReady {
    NSDictionary *s = [self horizonInstallState];
    return [s[@"ready"] boolValue] && [s[@"files_ready"] boolValue] && [s[@"prepared"] boolValue]
        && ![s[@"preparing"] boolValue] && ![s[@"prepare_failed"] boolValue];
}

- (BOOL)horizonAccountReady {
    BaseAuthenticator *auth = BaseAuthenticator.current;
    if (auth == nil) return NO;
    BOOL isEly = [auth.authData[@"horizonProvider"] isEqualToString:@"ely"];
    BOOL isOffline = [auth isKindOfClass:LocalAuthenticator.class];
    if (!isEly && !isOffline) return NO; // Microsoft unsupported in Amethyst Play path
    NSString *k = auth.authData[@"horizonAccountKey"];
    NSString *u = auth.authData[@"username"];
    return isEly ? (k.length > 0) : (u.length > 0);
}

// Play enabled when account is ready AND Horizon reports genuine engine readiness. We also expose
// download state; a missing/failed/downloading/preparing backend does not fake readiness.
- (void)refreshPlayEnabled {
    // Single authoritative button-state controller. No other callback may assign title/enabled.
    BOOL accountReady = [self horizonAccountReady];
    BOOL ready = accountReady && [self horizonEngineReady];
    (void)[self horizonDownloadState];
    NSString *title;
    BOOL enabled;
    if (self.hostedDownloadTask) {           // Downloading / Preparing -> show details
        title = @"Details"; enabled = YES;
    } else if (ready) {                       // Ready + valid account -> Play
        title = localize(@"Play", nil); enabled = YES;
    } else if (!accountReady) {              // invalid account -> account action (native)
        title = localize(@"Account", nil); enabled = YES;
    } else {                                 // missing / failed / cancelled / not ready -> Install
        title = localize(@"Install", nil); enabled = YES;
    }
    if (self.buttonInstall) { [self.buttonInstall setTitle:title forState:UIControlStateNormal]; self.buttonInstall.enabled = enabled; }
    if (self.buttonInstallItem) { self.buttonInstallItem.title = title; self.buttonInstallItem.enabled = enabled; }
}

// Invoked by: startup, instance change event
- (void)reloadProfileList {
    // Reload local version list
    [self fetchLocalVersionList];
    // Reload launcher_profiles.json
    [PLProfiles updateCurrent];
    [self.versionPickerView reloadAllComponents];
    // Reload selected profile info
    self.profileSelectedAt = [PLProfiles.current.profiles.allKeys indexOfObject:PLProfiles.current.selectedProfileName];
    if (self.profileSelectedAt == -1) {
        // This instance has no profiles?
        return;
    }
    [self.versionPickerView selectRow:self.profileSelectedAt inComponent:0 animated:NO];
    [self pickerView:self.versionPickerView didSelectRow:self.profileSelectedAt inComponent:0];
}

#pragma mark - Options
- (void)enterCustomControls {
    CustomControlsViewController *vc = [[CustomControlsViewController alloc] init];
    vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
    vc.setDefaultCtrl = ^(NSString *name){
        setPrefObject(@"control.default_ctrl", name);
    };
    vc.getDefaultCtrl = ^{
        return getPrefObject(@"control.default_ctrl");
    };
    [self presentViewController:vc animated:YES completion:nil];
}

- (NSDictionary *)horizonAccountSnapshot {
    char *raw = horizon_account_state_json();
    if (raw == NULL) return @{};
    NSData *data = [NSData dataWithBytes:raw length:strlen(raw)];
    horizon_account_string_free(raw);
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:kNilOptions error:nil];
    return [parsed isKindOfClass:NSDictionary.class] ? parsed : @{};
}

- (void)launchMinecraft:(UIButton *)sender {
    (void)sender;
    BaseAuthenticator *auth = BaseAuthenticator.current;
    if (auth == nil) {
        showDialog(localize(@"Account", nil), @"Choose an offline or Ely.by account in RLMLauncher first.");
        return;
    }

    NSDictionary *account = auth.authData ?: @{};
    BOOL isEly = [account[@"horizonProvider"] isEqualToString:@"ely"];
    BOOL isOffline = [auth isKindOfClass:LocalAuthenticator.class];
    if (!isEly && !isOffline) {
        showDialog(localize(@"Account", nil), @"RLMLauncher currently supports offline and Ely.by accounts. Remove or switch away from Microsoft accounts in RLMLauncher.");
        return;
    }

    // Always activate the selected Amethyst profile in Horizon before opening the engine.
    // These APIs complete asynchronously; the poll below waits for the matching session.
    NSString *accountKey = account[@"horizonAccountKey"];
    NSString *username = account[@"username"];
    if ((isEly && accountKey.length == 0) || (isOffline && username.length == 0)) {
        showDialog(localize(@"Account", nil), @"The selected account is missing required account information.");
        return;
    }
    self.horizonLaunchExpectedAccount = [account copy];
    self.horizonLaunchExpectedEly = isEly;
    BOOL started = isEly
        ? horizon_account_select(accountKey.UTF8String)
        : horizon_account_add_offline(username.UTF8String);
    if (!started) {
        self.horizonLaunchExpectedAccount = nil;
        showDialog(localize(@"Account", nil), @"RLMLauncher could not activate this account. Please select it again.");
        return;
    }
    [self.horizonLaunchPollTimer invalidate];
    self.horizonLaunchPollAttempts = 0;
    self.horizonLaunchPollTimer = [NSTimer scheduledTimerWithTimeInterval:0.25
        target:self selector:@selector(pollHorizonLaunchAccount) userInfo:nil repeats:YES];
    [self pollHorizonLaunchAccount];
}

- (void)pollHorizonLaunchAccount {
    self.horizonLaunchPollAttempts++;
    BaseAuthenticator *auth = BaseAuthenticator.current;
    NSDictionary *account = self.horizonLaunchExpectedAccount ?: @{};
    if (auth == nil || ![auth.authData isEqualToDictionary:account]) {
        [self.horizonLaunchPollTimer invalidate];
        self.horizonLaunchPollTimer = nil;
        self.horizonLaunchExpectedAccount = nil;
        showDialog(localize(@"Account", nil), @"The selected account changed during activation. Press Play again.");
        return;
    }
    NSDictionary *snapshot = [self horizonAccountSnapshot];
    NSDictionary *active = snapshot[@"active"];
    BOOL isEly = self.horizonLaunchExpectedEly;
    BOOL isOffline = !isEly;
    BOOL ready = isEly
        ? ([snapshot[@"state"] isEqualToString:@"signed_in"] &&
           [active[@"provider"] isEqualToString:@"ely"] &&
           [active[@"key"] isEqualToString:(account[@"horizonAccountKey"] ?: @"")])
        : ([snapshot[@"state"] isEqualToString:@"offline_profile"] &&
           [snapshot[@"message"] isEqualToString:(account[@"username"] ?: @"")]);
    if (ready) {
        [self.horizonLaunchPollTimer invalidate];
        self.horizonLaunchPollTimer = nil;
        self.horizonLaunchExpectedAccount = nil;
        UIKit_launchMinecraftSurfaceVC(self.view.window, @{
            @"engine": @"horizon",
            @"version": @"26.3",
            @"versionId": @"horizon-26.3"
        });
        return;
    }
    if ([snapshot[@"state"] isEqualToString:@"failed"] || self.horizonLaunchPollAttempts >= 80) {
        [self.horizonLaunchPollTimer invalidate];
        self.horizonLaunchPollTimer = nil;
        self.horizonLaunchExpectedAccount = nil;
        NSString *reason = snapshot[@"message"];
        if (reason.length == 0 || self.horizonLaunchPollAttempts >= 80)
            reason = isEly ? @"Ely.by activation timed out. Check your connection and select the account again." : @"Offline profile activation timed out. Try selecting the profile again.";
        showDialog(localize(@"Account", nil), reason);
    }
}

- (void)performInstallOrShowDetails:(id)sender {
    if (self.hostedDownloadTask) {
        [self showHostedDownloadDetails:sender];
        return;
    }
    // Amethyst-owned Install when the engine is missing. Play only when genuinely ready.
    if ([self horizonEngineReady]) {
        [self launchMinecraft:nil];
        return;
    }
    if (![self horizonAccountReady]) {
        showDialog(localize(@"Account", nil), @"Choose an offline or Ely.by account in RLMLauncher first.");
        return;
    }
    // Do not claim readiness. Reuse Amethyst native import for required engine archives and
    // Horizon's existing backend downloader for official files. No new downloader.
    // Required engine archives are handled by `RLMLauncher_requestAssetImport` / RLMLauncherAssetPicker
    // when the backend preflight reports them missing. Here request official-file download.
    if (horizon_request_download) horizon_request_download();
    // Expanded Amethyst progress is available via existing pill once progress callbacks arrive.
}

- (void)showHostedDownloadDetails:(id)sender {
    (void)sender;
    if (!self.hostedDownloadTask || (self.presentedViewController && self.presentedViewController != self.hostedProgressVC) || self.presentedViewController == self.hostedProgressVC || self.hostedProgressVC.isBeingPresented) return;
    if (!self.hostedProgressVC) {
        DownloadProgressViewController *details = [[DownloadProgressViewController alloc] initWithTask:self.hostedDownloadTask];
        self.hostedProgressVC = [[UINavigationController alloc] initWithRootViewController:details];
        // The full download screen is intentionally opened only after the user taps
        // Amethyst's existing progress pill. Closing it never cancels the download.
        self.hostedProgressVC.modalPresentationStyle = UIModalPresentationFullScreen;
    }
    [self presentViewController:self.hostedProgressVC animated:YES completion:nil];
}

- (void)updateHostedDownloadProgress:(uint64_t)done total:(uint64_t)total files:(uint64_t)files filesTotal:(uint64_t)filesTotal downloadedBytes:(uint64_t)downloadedBytes {
    // The Rust game loop publishes asynchronously to the main queue. A callback may sit in that
    // queue while cancellation/retry advances the backend. Apply only a snapshot that still
    // matches the live downloader; the next poll will publish newer values otherwise.
    NSDictionary *backend = [self horizonDownloadState];
    if (![backend[@"state"] isEqualToString:@"downloading"]
        || [backend[@"bytes"] unsignedLongLongValue] != done
        || [backend[@"bytes_total"] unsignedLongLongValue] != total
        || [backend[@"files"] unsignedLongLongValue] != files
        || [backend[@"files_total"] unsignedLongLongValue] != filesTotal
        || [backend[@"downloaded_bytes"] unsignedLongLongValue] != downloadedBytes) {
        return;
    }
    if (!self.hostedDownloadTask) {
        MinecraftResourceDownloadTask *task = [MinecraftResourceDownloadTask new];
        task.progress = [NSProgress new];
        task.textProgress = [NSProgress new];
        task.progress.kind = NSProgressKindFile;
        task.progress.fileOperationKind = NSProgressFileOperationKindDownloading;
        task.textProgress.kind = NSProgressKindFile;
        task.textProgress.fileOperationKind = NSProgressFileOperationKindDownloading;
        task.fileList = [NSMutableArray arrayWithObject:@"Minecraft game files"];
        NSProgress *fileProgress = [NSProgress new];
        fileProgress.kind = NSProgressKindFile;
        fileProgress.fileOperationKind = NSProgressFileOperationKindDownloading;
        task.progressList = [NSMutableArray arrayWithObject:fileProgress];
        self.hostedDownloadTask = task;
        self.hostedLastBytes = 0;
        self.hostedLastSampleDate = [NSDate date];
        [task.textProgress setUserInfoObject:@"Downloading files…" forKey:@"NSProgressLocalizedDescriptionKey"];
        self.progressViewMain.hidden = NO;
        self.progressText.hidden = NO;
        self.progressViewMain.observedProgress = task.progress;
        UIApplication.sharedApplication.idleTimerDisabled = YES;
    }

    NSProgress *overall = self.hostedDownloadTask.progress;
    NSProgress *file = (NSProgress *)self.hostedDownloadTask.progressList.firstObject;
    int64_t safeTotal = total > 0 ? (int64_t)MIN(total, (uint64_t)INT64_MAX) : -1;
    int64_t safeDone = (int64_t)MIN(done, (uint64_t)INT64_MAX);
    overall.totalUnitCount = safeTotal;
    int64_t boundedDone = safeTotal > 0 ? MIN(safeDone, safeTotal) : safeDone;
    overall.completedUnitCount = boundedDone;
    file.totalUnitCount = safeTotal;
    file.completedUnitCount = boundedDone;
    self.hostedDownloadTask.textProgress.totalUnitCount = safeTotal;
    self.hostedDownloadTask.textProgress.completedUnitCount = boundedDone;

    // Genuine backend numbers only. Do not fabricate speed/ETA or per-file rows; the backend
    // reports total bytes and file counts, not individual file names. `files`/`filesTotal` are real.
    // No synthetic `throughput`/`estimatedTimeRemaining`; `done`/`total`/`files` are backend values.
    NSString *realDetail = [NSString stringWithFormat:@"%llu of %llu files; %lld/%lld bytes",
        (unsigned long long)files, (unsigned long long)filesTotal, (long long)boundedDone, (long long)(safeTotal > 0 ? safeTotal : 0)];
    [overall setUserInfoObject:realDetail forKey:@"NSProgressLocalizedAdditionalDescriptionKey"];
    [file setUserInfoObject:realDetail forKey:@"NSProgressLocalizedAdditionalDescriptionKey"];
    [self.hostedDownloadTask.textProgress setUserInfoObject:realDetail forKey:@"NSProgressLocalizedAdditionalDescriptionKey"];
    (void)downloadedBytes;
    self.progressText.text = self.hostedDownloadTask.textProgress.localizedAdditionalDescription ?: realDetail;
    [self refreshPlayEnabled];
}

- (void)updateHostedDownloadStatus:(NSString *)title detail:(NSString *)detail {
    if (!self.hostedDownloadTask) {
        self.hostedDownloadTask = [MinecraftResourceDownloadTask new];
        self.hostedDownloadTask.progress = [NSProgress new];
        self.hostedDownloadTask.textProgress = [NSProgress new];
        self.hostedDownloadTask.fileList = [NSMutableArray arrayWithObject:@"Minecraft game files"];
        NSProgress *fileProgress = [NSProgress new];
        fileProgress.kind = NSProgressKindFile;
        fileProgress.fileOperationKind = NSProgressFileOperationKindDownloading;
        self.hostedDownloadTask.progressList = [NSMutableArray arrayWithObject:fileProgress];
        self.hostedDownloadTask.progress.kind = NSProgressKindFile;
        self.hostedDownloadTask.progress.fileOperationKind = NSProgressFileOperationKindDownloading;
        self.hostedDownloadTask.textProgress.kind = NSProgressKindFile;
        self.hostedDownloadTask.textProgress.fileOperationKind = NSProgressFileOperationKindDownloading;
        self.hostedDownloadTask.progress.totalUnitCount = -1;
        self.hostedDownloadTask.textProgress.totalUnitCount = -1;
        self.progressViewMain.hidden = NO;
        self.progressText.hidden = NO;
        self.progressViewMain.observedProgress = self.hostedDownloadTask.progress;
    }
    self.hostedDownloadTask.progress.totalUnitCount = -1;
    self.hostedDownloadTask.progress.completedUnitCount = 0;
    self.hostedDownloadTask.textProgress.totalUnitCount = -1;
    self.hostedDownloadTask.textProgress.completedUnitCount = 0;
    for (NSProgress *fileProgress in self.hostedDownloadTask.progressList) {
        fileProgress.totalUnitCount = -1;
        fileProgress.completedUnitCount = 0;
        [fileProgress setUserInfoObject:(detail ?: @"Preparing game files…") forKey:@"NSProgressLocalizedAdditionalDescriptionKey"];
    }
    [self.hostedDownloadTask.textProgress setUserInfoObject:(title ?: @"Preparing Minecraft") forKey:@"NSProgressLocalizedDescriptionKey"];
    [self.hostedDownloadTask.textProgress setUserInfoObject:(detail ?: @"Preparing game files…") forKey:@"NSProgressLocalizedAdditionalDescriptionKey"];
    self.progressText.text = self.hostedDownloadTask.textProgress.localizedAdditionalDescription;
    [self refreshPlayEnabled];
}

- (void)finishHostedDownloadProgress {
    // A queued finish from an earlier poll must not dismiss a newer download or preparation.
    NSDictionary *download = [self horizonDownloadState];
    NSDictionary *install = [self horizonInstallState];
    NSString *downloadState = download[@"state"];
    BOOL preparingOrAboutToPrepare = [install[@"preparing"] boolValue]
        || ([install[@"files_ready"] boolValue] && ![install[@"prepared"] boolValue]
            && ![install[@"prepare_failed"] boolValue]);
    if ([downloadState isEqualToString:@"checking"] || [downloadState isEqualToString:@"downloading"]
        || preparingOrAboutToPrepare) {
        [self refreshPlayEnabled];
        return;
    }
    if (!self.hostedDownloadTask) { [self refreshPlayEnabled]; return; }
    if (self.hostedDownloadTask.progress.totalUnitCount > 0)
        self.hostedDownloadTask.progress.completedUnitCount = self.hostedDownloadTask.progress.totalUnitCount;
    if (self.hostedDownloadTask.textProgress.totalUnitCount > 0)
        self.hostedDownloadTask.textProgress.completedUnitCount = self.hostedDownloadTask.textProgress.totalUnitCount;
    [self.hostedProgressVC dismissViewControllerAnimated:NO completion:nil];
    self.hostedProgressVC = nil;
    self.hostedDownloadTask = nil;
    self.hostedLastSampleDate = nil;
    self.progressViewMain.observedProgress = nil;
    self.progressViewMain.hidden = YES;
    self.progressText.text = nil;
    UIApplication.sharedApplication.idleTimerDisabled = NO;
    [self refreshPlayEnabled];   // authoritative title/enabled
}

#pragma mark - UIPopoverPresentationControllerDelegate
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller traitCollection:(UITraitCollection *)traitCollection {
    return UIModalPresentationNone;
}

#pragma mark - UIPickerView stuff
- (void)pickerView:(PLPickerView *)pickerView didSelectRow:(NSInteger)row inComponent:(NSInteger)component {
    self.profileSelectedAt = row;
    //((UIImageView *)self.versionTextField.leftView).image = [pickerView imageAtRow:row column:component];
    ((UIImageView *)self.versionTextField.leftView).image = [pickerView imageAtRow:row column:component];
    self.versionTextField.text = [self pickerView:pickerView titleForRow:row forComponent:component];
    PLProfiles.current.selectedProfileName = self.versionTextField.text;
}

- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)pickerView {
    return 1;
}

- (NSInteger)pickerView:(UIPickerView *)pickerView numberOfRowsInComponent:(NSInteger)component {
    return PLProfiles.current.profiles.count;
}

- (NSString *)pickerView:(UIPickerView *)pickerView titleForRow:(NSInteger)row forComponent:(NSInteger)component {
    return PLProfiles.current.profiles.allValues[row][@"name"];
}

- (void)pickerView:(UIPickerView *)pickerView enumerateImageView:(UIImageView *)imageView forRow:(NSInteger)row forComponent:(NSInteger)component {
    UIImage *fallbackImage = [[UIImage imageNamed:@"DefaultProfile"] _imageWithSize:CGSizeMake(40, 40)];
    NSString *urlString = PLProfiles.current.profiles.allValues[row][@"icon"];
    [imageView setImageWithURL:[NSURL URLWithString:urlString] placeholderImage:fallbackImage];
}

- (void)versionClosePicker {
    [self.versionTextField endEditing:YES];
    [self pickerView:self.versionPickerView didSelectRow:[self.versionPickerView selectedRowInComponent:0] inComponent:0];
}

#pragma mark - View controller UI mode

- (BOOL)prefersHomeIndicatorAutoHidden {
    return YES;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [sidebarViewController updateAccountInfo];
    if (self.globalToolbarItems) {
        if (!self.viewControllers.firstObject.toolbarItems) {
            self.viewControllers.firstObject.toolbarItems = self.globalToolbarItems;
        }
        // resize textFieldContainer to fit, need dispatch queue or it freezes for some reason...
        dispatch_async(dispatch_get_main_queue(), ^{
            self.versionTextField.superview.frame = CGRectMake(0, 0, MIN(self.view.frame.size.width,self.view.frame.size.height)*0.8 - 40, 36);
        });
    }
}

@end
