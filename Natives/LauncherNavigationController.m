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
@property(nonatomic) NSInteger instanceSelectedAt;
@property(nonatomic, strong) NSTimer *horizonLaunchPollTimer;
@property(nonatomic) NSInteger horizonLaunchPollAttempts;
@property(nonatomic, copy) NSDictionary *horizonLaunchExpectedAccount;
@property(nonatomic) BOOL horizonLaunchExpectedEly;
// Horizon's download and preparation, shown by the toolbar's progress pill before the engine starts.
@property(nonatomic, strong) NSTimer *horizonSetupTimer;
@property(nonatomic) BOOL horizonSetupActive;
@property(nonatomic) NSInteger horizonSetupAccountWaits;
@property(nonatomic, copy) NSString *horizonSetupStage;
@property(nonatomic, strong) MinecraftResourceDownloadTask *horizonSetupTask;
@property(nonatomic, strong) DownloadProgressViewController *horizonSetupDetails;
@property(nonatomic, strong) UINavigationController *horizonSetupDetailsNavigation;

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
    self.versionTextField.placeholder = @"Select instance...";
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
    self.progressText.userInteractionEnabled = NO;
    
    if(hasLiquidGlass) {
        [textFieldContainer addSubview:self.progressText];
    } else {
        [targetToolbar addSubview:self.progressText];
    }

    [self fetchRemoteVersionList];

}

- (void)setViewControllers:(NSArray<UIViewController *> *)viewControllers animated:(BOOL)animated {
    [super setViewControllers:viewControllers animated:animated];
    if (!viewControllers.firstObject.toolbarItems && self.globalToolbarItems) {
        viewControllers.firstObject.toolbarItems = self.globalToolbarItems;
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
    self.buttonInstall.enabled = YES;
    self.buttonInstallItem.enabled = YES;
}

// The toolbar picker selects a game instance, not a Minecraft version. Horizon is
// the one engine; each instance supplies its own mods, packs, saves and settings.
- (NSArray<NSString *> *)availableInstanceNames {
    NSString *instancesPath = [NSString stringWithFormat:@"%s/instances", getenv("AME_HOME")];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:instancesPath error:nil] ?: @[];
    NSMutableArray<NSString *> *names = [NSMutableArray arrayWithObject:@"default"];
    for (NSString *entry in entries) {
        if ([entry isEqualToString:@"default"] || entry.length == 0 ||
            [entry containsString:@"/"] || [entry containsString:@"\\"]) continue;
        BOOL isDirectory = NO;
        NSString *path = [instancesPath stringByAppendingPathComponent:entry];
        if ([fm fileExistsAtPath:path isDirectory:&isDirectory] && isDirectory) [names addObject:entry];
    }
    [names sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        if ([a isEqualToString:@"default"]) return NSOrderedAscending;
        if ([b isEqualToString:@"default"]) return NSOrderedDescending;
        return [a localizedStandardCompare:b];
    }];
    return names;
}

// Invoked by startup, instance changes and profile-management compatibility hooks.
- (void)reloadProfileList {
    [self fetchLocalVersionList];
    [PLProfiles updateCurrent];
    [self.versionPickerView reloadAllComponents];
    NSArray<NSString *> *instances = [self availableInstanceNames];
    NSString *selected = getPrefObject(@"general.game_directory") ?: @"default";
    self.instanceSelectedAt = [instances indexOfObject:selected];
    if (self.instanceSelectedAt == NSNotFound) self.instanceSelectedAt = 0;
    [self.versionPickerView selectRow:self.instanceSelectedAt inComponent:0 animated:NO];
    self.versionTextField.text = instances[self.instanceSelectedAt];
    ((UIImageView *)self.versionTextField.leftView).image = [UIImage systemImageNamed:@"folder"];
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
    if (self.horizonSetupActive) return;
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
        // Amethyst downloads and prepares the game behind its own progress pill; the engine only
        // starts once everything is in place (finishHorizonSetupAndLaunch).
        [self beginHorizonSetup];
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
    (void)sender;
    if (self.horizonSetupActive) {
        [self showHorizonSetupDetails];
        return;
    }
    [self launchMinecraft:nil];
}

#pragma mark - Horizon setup (download and preparation)

// Horizon's game files are fetched and prepared here, behind Amethyst's progress pill, before the
// engine is started: the engine then finds its resources in place and draws no setup of its own.
- (void)beginHorizonSetup {
    [self.horizonSetupTimer invalidate];
    self.horizonSetupTask = nil;
    self.horizonSetupStage = nil;
    self.horizonSetupAccountWaits = 0;
    self.horizonSetupActive = YES;
    [self setHorizonSetupUIActive:YES];
    self.horizonSetupTimer = [NSTimer scheduledTimerWithTimeInterval:0.2
        target:self selector:@selector(pollHorizonSetup) userInfo:nil repeats:YES];
    [self pollHorizonSetup];
}

- (NSDictionary *)horizonSetupSnapshot {
    char *raw = horizon_setup_state_json();
    if (raw == NULL) return @{};
    NSData *data = [NSData dataWithBytes:raw length:strlen(raw)];
    horizon_account_string_free(raw);
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:kNilOptions error:nil];
    return [parsed isKindOfClass:NSDictionary.class] ? parsed : @{};
}

- (void)pollHorizonSetup {
    if (!self.horizonSetupActive) return;
    NSDictionary *snapshot = [self horizonSetupSnapshot];
    NSString *state = snapshot[@"state"];
    if ([state isEqualToString:@"ready"]) {
        [self finishHorizonSetupAndLaunch];
        return;
    }
    if ([state isEqualToString:@"needs_assets"]) {
        [self stopHorizonSetup];
        __weak typeof(self) weakSelf = self;
        RLMLauncher_requestAssetImportWithCompletion(^(BOOL imported) {
            if (imported) [weakSelf beginHorizonSetup];
        });
        return;
    }
    if (state == nil || [state isEqualToString:@"failed"]) {
        [self failHorizonSetup:snapshot[@"detail"]];
        return;
    }
    // The account was activated before Play got here; if it never shows, do not wait forever.
    if ([state isEqualToString:@"account"]) {
        if (++self.horizonSetupAccountWaits > 100) {
            [self failHorizonSetup:@"The selected account could not be activated. Select it again and press Play."];
            return;
        }
    } else {
        self.horizonSetupAccountWaits = 0;
    }
    [self updateHorizonSetupUI:snapshot];
}

- (void)finishHorizonSetupAndLaunch {
    [self stopHorizonSetup];
    UIKit_launchMinecraftSurfaceVC(self.view.window, @{
        @"engine": @"horizon",
        @"version": @"26.3",
        @"versionId": @"horizon-26.3"
    });
}

- (void)stopHorizonSetup {
    [self.horizonSetupTimer invalidate];
    self.horizonSetupTimer = nil;
    self.horizonSetupActive = NO;
    self.horizonSetupTask = nil;
    self.horizonSetupStage = nil;
    if (self.horizonSetupDetailsNavigation) {
        [self.horizonSetupDetailsNavigation dismissViewControllerAnimated:NO completion:nil];
    }
    self.horizonSetupDetails = nil;
    self.horizonSetupDetailsNavigation = nil;
    [self setHorizonSetupUIActive:NO];
}

- (void)failHorizonSetup:(NSString *)reason {
    [self stopHorizonSetup];
    NSString *message = reason.length ? reason : @"Minecraft setup stopped unexpectedly.";
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Minecraft setup failed"
            message:message preferredStyle:UIAlertControllerStyleAlert];
        __weak typeof(self) weakSelf = self;
        [alert addAction:[UIAlertAction actionWithTitle:@"Try again" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) {
                horizon_setup_retry();
                [weakSelf beginHorizonSetup];
            }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        UIViewController *presenter = self;
        while (presenter.presentedViewController) presenter = presenter.presentedViewController;
        [presenter presentViewController:alert animated:YES completion:nil];
    });
}

// The pill: the toolbar's progress bar and label take the version field's place, and Play becomes
// Details (the per-step list), as Amethyst's own downloads do.
- (void)setHorizonSetupUIActive:(BOOL)active {
    self.versionTextField.enabled = !active;
    self.versionTextField.alpha = active ? 0.2 : 1.0;
    self.progressViewMain.hidden = !active;
    self.progressText.hidden = !active;
    if (!active) {
        self.progressViewMain.progress = 0;
        self.progressText.text = nil;
    }
    NSString *title = localize(active ? @"Details" : @"Play", nil);
    [self.buttonInstall setTitle:title forState:UIControlStateNormal];
    self.buttonInstallItem.title = title;
    self.buttonInstall.enabled = YES;
    self.buttonInstallItem.enabled = YES;
}

- (void)ensureHorizonSetupTask {
    if (self.horizonSetupTask) return;
    MinecraftResourceDownloadTask *task = [MinecraftResourceDownloadTask new];
    task.textProgress = [NSProgress progressWithTotalUnitCount:1000];
    task.progress = [NSProgress progressWithTotalUnitCount:1000];
    // Not a file-kind progress: NSProgress words its own units as bytes, and these 0 to 1000
    // units are only a fraction, so it showed "bytes of KB". The counters are set as text instead
    // (updateHorizonSetupUI).
    NSProgress *row = [NSProgress progressWithTotalUnitCount:1000];
    [task.textProgress addChild:row withPendingUnitCount:1000];
    task.fileList = [NSMutableArray arrayWithObject:@"Minecraft game files"];
    task.progressList = [NSMutableArray arrayWithObject:row];
    self.horizonSetupTask = task;
}

- (void)updateHorizonSetupUI:(NSDictionary *)snapshot {
    NSString *state = snapshot[@"state"] ?: @"";
    NSString *title = snapshot[@"title"] ?: @"Minecraft setup";
    NSString *detail = snapshot[@"detail"] ?: @"";
    double progress = [snapshot[@"progress"] doubleValue];
    BOOL determinate = progress >= 0.0;
    double fraction = determinate ? MIN(1.0, MAX(0.0, progress)) : 0.0;

    [self.progressViewMain setProgress:(float)fraction animated:determinate];
    self.progressText.text = determinate
        ? [NSString stringWithFormat:@"%@ %.0f%%", title, fraction * 100.0]
        : [title stringByAppendingString:@"…"];

    // The same numbers for the Details list.
    [self ensureHorizonSetupTask];
    MinecraftResourceDownloadTask *task = self.horizonSetupTask;
    NSProgress *row = task.progressList.firstObject;
    if (![self.horizonSetupStage isEqualToString:state]) {
        BOOL preparing = [state isEqualToString:@"preparing"];
        self.horizonSetupStage = state;
        task.fileList[0] = preparing ? @"Preparing game resources" : @"Minecraft game files";
        [self.horizonSetupDetails.tableView reloadData];
    }
    row.completedUnitCount = (int64_t)llround(fraction * 1000.0);
    // Counters as the player reads them: "200 MB of 500 MB" while downloading, and Horizon's own
    // count ("29383 of 69320", never bytes) while preparing.
    NSString *counters = detail;
    unsigned long long done = [snapshot[@"downloaded"] unsignedLongLongValue];
    unsigned long long total = [snapshot[@"total"] unsignedLongLongValue];
    if ([state isEqualToString:@"downloading"] && total > 0) {
        counters = [NSString stringWithFormat:@"%@ of %@",
            [NSByteCountFormatter stringFromByteCount:(long long)done countStyle:NSByteCountFormatterCountStyleFile],
            [NSByteCountFormatter stringFromByteCount:(long long)total countStyle:NSByteCountFormatterCountStyleFile]];
    }
    task.textProgress.localizedDescription = title;
    task.textProgress.localizedAdditionalDescription = counters;
    row.localizedDescription = title;
    row.localizedAdditionalDescription = counters;
}

- (void)showHorizonSetupDetails {
    if (self.presentedViewController) return;
    [self ensureHorizonSetupTask];
    DownloadProgressViewController *details = [[DownloadProgressViewController alloc] initWithTask:self.horizonSetupTask];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:details];
    self.horizonSetupDetails = details;
    self.horizonSetupDetailsNavigation = navigation;
    [self presentViewController:navigation animated:YES completion:nil];
}

#pragma mark - UIPopoverPresentationControllerDelegate
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller traitCollection:(UITraitCollection *)traitCollection {
    return UIModalPresentationNone;
}

#pragma mark - UIPickerView stuff
- (void)pickerView:(PLPickerView *)pickerView didSelectRow:(NSInteger)row inComponent:(NSInteger)component {
    (void)component;
    NSArray<NSString *> *instances = [self availableInstanceNames];
    if (row < 0 || row >= instances.count) return;
    NSString *instanceName = instances[row];
    if (![instanceName isEqualToString:getPrefObject(@"general.game_directory")] &&
        !configureGameDirectory(instanceName)) {
        showDialog(localize(@"Error", nil), [NSString stringWithFormat:@"Could not activate instance %@", instanceName]);
        [self reloadProfileList];
        return;
    }
    self.instanceSelectedAt = row;
    self.versionTextField.text = instanceName;
    ((UIImageView *)self.versionTextField.leftView).image = [UIImage systemImageNamed:@"folder"];
    [PLProfiles updateCurrent];
    UIViewController *visible = self.viewControllers.lastObject;
    if ([visible isKindOfClass:UITableViewController.class])
        [[(UITableViewController *)visible tableView] reloadData];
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
