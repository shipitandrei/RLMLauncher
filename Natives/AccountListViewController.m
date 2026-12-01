#import <AuthenticationServices/AuthenticationServices.h>

#import "authenticator/BaseAuthenticator.h"
#import "AccountListViewController.h"
#import "AFNetworking.h"
#import "LauncherPreferences.h"
#import "UIImageView+AFNetworking.h"
#import "ios_uikit_bridge.h"
#import "utils.h"
#import <string.h>

@interface AccountListViewController()<ASWebAuthenticationPresentationContextProviding>
- (void)actionLoginEly:(UIView *)sender;

@property(nonatomic, strong) NSMutableArray *accountList;
@property(nonatomic) ASWebAuthenticationSession *authVC;
@property(nonatomic, strong) NSTimer *elyPollTimer;
@property(nonatomic, weak) UITableViewCell *elySigningCell;
@property(nonatomic, copy) NSString *horizonExpectedOfflineName;

@end

@implementation AccountListViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    if (self.accountList == nil) {
        self.accountList = [NSMutableArray array];
    } else {
        [self.accountList removeAllObjects];
    }

    // List accounts
    NSString *listPath = [NSString stringWithFormat:@"%s/accounts", getenv("AME_HOME")];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *files = [fm contentsOfDirectoryAtPath:listPath error:nil];
    for(NSString *file in files) {
        NSString *path = [listPath stringByAppendingPathComponent:file];
        BOOL isDir = NO;
        [fm fileExistsAtPath:path isDirectory:(&isDir)];
        if(!isDir && [file hasSuffix:@".json"]) {
            NSDictionary *metadata = parseJSONFromFile(path);
            // Hosted Horizon currently supports offline and Ely.by profiles only.
            // Keep legacy Microsoft account files untouched, but hide them from this picker.
            BOOL isEly = [metadata[@"horizonProvider"] isEqualToString:@"ely"];
            BOOL isOffline = [metadata[@"expiresAt"] longValue] == 0 && metadata[@"xboxGamertag"] == nil;
            if (isEly || isOffline) [self.accountList addObject:metadata];
        }
    }

    // Import every offline name Amethyst already knows into Horizon's native profile store.
    // This keeps the two account pickers in sync without changing the active player.
    NSMutableArray *offlineNames = [NSMutableArray array];
    for (NSDictionary *entry in self.accountList) {
        if ([entry[@"expiresAt"] longValue] == 0 && entry[@"xboxGamertag"] == nil && entry[@"username"])
            [offlineNames addObject:entry[@"username"]];
    }
    NSData *offlineData = [NSJSONSerialization dataWithJSONObject:offlineNames options:0 error:nil];
    NSString *offlineJSON = [[NSString alloc] initWithData:offlineData encoding:NSUTF8StringEncoding] ?: @"[]";
    horizon_account_import_offline_profiles(offlineJSON.UTF8String);

    NSDictionary *snapshot = [self horizonAccountSnapshot];
    NSMutableSet *existingKeys = [NSMutableSet set];
    NSMutableSet *existingOfflineNames = [NSMutableSet set];
    for (NSDictionary *entry in self.accountList) {
        if (entry[@"horizonAccountKey"]) [existingKeys addObject:entry[@"horizonAccountKey"]];
        if ([entry[@"expiresAt"] longValue] == 0 && entry[@"xboxGamertag"] == nil && entry[@"username"])
            [existingOfflineNames addObject:entry[@"username"]];
    }
    for (NSDictionary *account in snapshot[@"accounts"]) {
        NSString *provider = account[@"provider"];
        if ([provider isEqualToString:@"ely"] && ![existingKeys containsObject:account[@"key"]]) {
            NSMutableDictionary *metadata = [self metadataForHorizonAccount:account];
            [self.accountList addObject:metadata];
            [self persistHorizonMetadata:metadata];
        } else if ([provider isEqualToString:@"offline"] && ![existingOfflineNames containsObject:account[@"name"]]) {
            NSMutableDictionary *metadata = [@{
                @"username": account[@"name"] ?: @"",
                @"profileId": @"00000000-0000-0000-0000-000000000000",
                @"expiresAt": @0
            } mutableCopy];
            [self.accountList addObject:metadata];
            [self persistHorizonMetadata:metadata];
        }
    }
    [self.tableView setSeparatorStyle:UITableViewCellSeparatorStyleSingleLine];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return self.accountList.count + 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"];

    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"cell"];
    }

    if (indexPath.row == self.accountList.count) {
        cell.imageView.image = [UIImage imageNamed:@"IconAdd"];
        cell.textLabel.text = localize(@"login.option.add", nil);
        return cell;
    }

    NSDictionary *selected = self.accountList[indexPath.row];
    // By default, display the saved username
    cell.textLabel.text = selected[@"username"];
    if ([selected[@"horizonProvider"] isEqualToString:@"ely"]) {
        cell.detailTextLabel.text = @"Ely.by";
    } else if ([selected[@"username"] hasPrefix:@"Demo."]) {
        // Remove the prefix "Demo."
        cell.textLabel.text = [selected[@"username"] substringFromIndex:5];
        cell.detailTextLabel.text = localize(@"login.option.demo", nil);
    } else if (selected[@"xboxGamertag"] == nil) {
        cell.detailTextLabel.text = localize(@"login.option.local", nil);
    } else {
        // Display the Xbox gamertag for online accounts
        cell.detailTextLabel.text = selected[@"xboxGamertag"];
    }

    cell.imageView.contentMode = UIViewContentModeCenter;
    [cell.imageView setImageWithURL:[NSURL URLWithString:[selected[@"profilePicURL"] stringByReplacingOccurrencesOfString:@"\\/" withString:@"/"]] placeholderImage:[UIImage imageNamed:@"DefaultAccount"]];

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];

    if (indexPath.row == self.accountList.count) {
        [self actionAddAccount:cell];
        return;
    }

    NSDictionary *selectedAccount = self.accountList[indexPath.row];
    if ([selectedAccount[@"horizonProvider"] isEqualToString:@"ely"]) {
        self.elySigningCell = cell;
        self.modalInPresentation = YES;
        self.tableView.userInteractionEnabled = NO;
        [self addActivityIndicatorTo:cell];
        if (!horizon_account_select([selectedAccount[@"horizonAccountKey"] UTF8String])) {
            [self finishHorizonAccountWaitWithError:@"Could not select the Ely.by account."];
            return;
        }
        [self beginHorizonAccountPolling];
        return;
    }
    if ([selectedAccount[@"expiresAt"] longValue] == 0 && selectedAccount[@"xboxGamertag"] == nil) {
        NSString *offlineName = selectedAccount[@"username"] ?: @"";
        self.elySigningCell = cell;
        self.horizonExpectedOfflineName = offlineName;
        self.modalInPresentation = YES;
        self.tableView.userInteractionEnabled = NO;
        [self addActivityIndicatorTo:cell];
        if (!horizon_account_add_offline(offlineName.UTF8String)) {
            [self finishHorizonAccountWaitWithError:@"Could not select the offline profile."];
            return;
        }
        [self beginHorizonAccountPolling];
        return;
    }
    self.modalInPresentation = YES;
    self.tableView.userInteractionEnabled = NO;
    [self addActivityIndicatorTo:cell];

    id callback = ^(id status, BOOL success) {
        dispatch_async(dispatch_get_main_queue(), ^(){
            [self callbackMicrosoftAuth:status success:success forCell:cell];
        });
    };
    [[BaseAuthenticator loadSavedName:self.accountList[indexPath.row][@"username"]] refreshTokenWithCallback:callback];
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete) {
        // TODO: invalidate token

        NSDictionary *entry = self.accountList[indexPath.row];
        NSString *str = entry[@"horizonAccountKey"] ?: entry[@"username"];
        NSString *horizonKey = [entry[@"horizonProvider"] isEqualToString:@"ely"] ? str :
            ([entry[@"expiresAt"] longValue] == 0 && entry[@"xboxGamertag"] == nil ? [@"offline:" stringByAppendingString:str] : str);
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *path = [NSString stringWithFormat:@"%s/accounts/%@.json", getenv("AME_HOME"), str];
        if ([entry[@"horizonProvider"] isEqualToString:@"ely"] || ([entry[@"expiresAt"] longValue] == 0 && entry[@"xboxGamertag"] == nil))
            horizon_account_remove(horizonKey.UTF8String);
        if (self.whenDelete != nil) self.whenDelete(str);
        NSString *xuid = entry[@"xuid"];
        if (xuid) {
            [MicrosoftAuthenticator clearTokenDataOfProfile:xuid];
        }
        [fm removeItemAtPath:path error:nil];
        [self.accountList removeObjectAtIndex:indexPath.row];
        [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationFade];
    }
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.row == self.accountList.count) {
        return UITableViewCellEditingStyleNone;
    } else {
        return UITableViewCellEditingStyleDelete;
    }
}

- (NSDictionary *)parseQueryItems:(NSString *)url {
    NSMutableDictionary *result = [NSMutableDictionary new];
    NSArray<NSURLQueryItem *> *queryItems = [NSURLComponents componentsWithString:url].queryItems;
    for (NSURLQueryItem *item in queryItems) {
        result[item.name] = item.value;
    }
    return result;
}

- (void)actionAddAccount:(UITableViewCell *)sender {
    UIAlertController *picker = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    UIAlertAction *actionEly = [UIAlertAction actionWithTitle:@"Ely.by" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) { [self actionLoginEly:sender]; }];
    [picker addAction:actionEly];
    UIAlertAction *actionLocal = [UIAlertAction actionWithTitle:localize(@"login.option.local", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self actionLoginLocal:sender];
    }];
    [picker addAction:actionLocal];
    UIAlertAction *cancel = [UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil];
    [picker addAction:cancel];

    picker.popoverPresentationController.sourceView = sender;
    picker.popoverPresentationController.sourceRect = sender.bounds;

    [self presentViewController:picker animated:YES completion:nil];
}

- (NSDictionary *)horizonAccountSnapshot {
    char *raw = horizon_account_state_json();
    if (raw == NULL) return @{};
    NSData *data = [NSData dataWithBytes:raw length:strlen(raw)];
    horizon_account_string_free(raw);
    id value = [NSJSONSerialization JSONObjectWithData:data options:kNilOptions error:nil];
    return [value isKindOfClass:NSDictionary.class] ? value : @{};
}

- (NSMutableDictionary *)metadataForHorizonAccount:(NSDictionary *)account {
    NSString *uuid = account[@"uuid"] ?: @"";
    NSString *formattedUUID = uuid;
    if (uuid.length == 32) formattedUUID = [NSString stringWithFormat:@"%@-%@-%@-%@-%@",
        [uuid substringWithRange:NSMakeRange(0, 8)], [uuid substringWithRange:NSMakeRange(8, 4)],
        [uuid substringWithRange:NSMakeRange(12, 4)], [uuid substringWithRange:NSMakeRange(16, 4)],
        [uuid substringWithRange:NSMakeRange(20, 12)]];
    NSString *key = account[@"key"] ?: [@"ely" stringByAppendingString:uuid];
    return [@{@"horizonProvider": @"ely", @"horizonAccountKey": key,
        @"username": account[@"name"] ?: @"", @"profileId": formattedUUID,
        @"profilePicURL": [NSString stringWithFormat:@"https://mc-heads.net/head/%@/120", formattedUUID],
        @"expiresAt": @1} mutableCopy];
}

- (void)persistHorizonMetadata:(NSMutableDictionary *)metadata {
    NSString *key = metadata[@"horizonAccountKey"];
    NSString *directory = [NSString stringWithFormat:@"%s/accounts", getenv("AME_HOME")];
    [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path = [directory stringByAppendingPathComponent:[key stringByAppendingString:@".json"]];
    NSError *error = saveJSONToFile(metadata, path);
    if (error != nil) NSLog(@"[Ely.by] Could not save account metadata: %@", error.localizedDescription);
}

- (void)beginHorizonAccountPolling {
    [self.elyPollTimer invalidate];
    self.elyPollTimer = [NSTimer scheduledTimerWithTimeInterval:0.35 target:self selector:@selector(pollHorizonAccountState) userInfo:nil repeats:YES];
    [self pollHorizonAccountState];
}

- (void)pollHorizonAccountState {
    NSDictionary *snapshot = [self horizonAccountSnapshot];
    NSString *state = snapshot[@"state"];
    if ([state isEqualToString:@"signed_in"]) {
        NSDictionary *account = snapshot[@"active"];
        if (![account isKindOfClass:NSDictionary.class] || ![account[@"provider"] isEqualToString:@"ely"]) return;
        [self.elyPollTimer invalidate]; self.elyPollTimer = nil;
        NSMutableDictionary *metadata = [self metadataForHorizonAccount:account];
        [self persistHorizonMetadata:metadata];
        BaseAuthenticator.current = [[HorizonElyAuthenticator alloc] initWithData:metadata];
        if (self.whenItemSelected != nil) [self callbackMicrosoftAuth:nil success:YES forCell:self.elySigningCell];
        else {
            self.modalInPresentation = NO; self.tableView.userInteractionEnabled = YES;
            [self removeActivityIndicatorFrom:self.elySigningCell]; [self.tableView reloadData];
        }
        self.elySigningCell = nil;
        return;
    }
    if ([state isEqualToString:@"offline_profile"] && self.horizonExpectedOfflineName != nil && [snapshot[@"message"] isEqualToString:self.horizonExpectedOfflineName]) {
        [self.elyPollTimer invalidate]; self.elyPollTimer = nil;
        BaseAuthenticator.current = [BaseAuthenticator loadSavedName:self.horizonExpectedOfflineName];
        self.horizonExpectedOfflineName = nil;
        if (self.whenItemSelected != nil) [self callbackMicrosoftAuth:nil success:YES forCell:self.elySigningCell];
        else {
            self.modalInPresentation = NO; self.tableView.userInteractionEnabled = YES;
            [self removeActivityIndicatorFrom:self.elySigningCell]; [self.tableView reloadData];
        }
        self.elySigningCell = nil;
        return;
    }
    if ([state isEqualToString:@"failed"]) [self finishHorizonAccountWaitWithError:snapshot[@"message"] ?: @"Account selection failed."];
}

- (void)finishHorizonAccountWaitWithError:(NSString *)message {
    [self.elyPollTimer invalidate]; self.elyPollTimer = nil;
    self.modalInPresentation = NO; self.tableView.userInteractionEnabled = YES;
    [self removeActivityIndicatorFrom:self.elySigningCell]; self.elySigningCell = nil;
    self.horizonExpectedOfflineName = nil;
    showDialog(localize(@"Error", nil), message);
}

- (void)actionLoginLocal:(UIView *)sender {
    if (getPrefBool(@"warnings.local_warn")) {
        setPrefBool(@"warnings.local_warn", NO);
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:localize(@"login.warn.title.localmode", nil) message:localize(@"login.warn.message.localmode", nil) preferredStyle:UIAlertControllerStyleActionSheet];
        alert.popoverPresentationController.sourceView = sender;
        alert.popoverPresentationController.sourceRect = sender.bounds;
        UIAlertAction *ok = [UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {[self actionLoginLocal:sender];}];
        [alert addAction:ok];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    UIAlertController *controller = [UIAlertController alertControllerWithTitle:localize(@"Sign in", nil) message:localize(@"login.option.local", nil) preferredStyle:UIAlertControllerStyleAlert];
    [controller addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = localize(@"login.alert.field.username", nil);
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
        textField.borderStyle = UITextBorderStyleRoundedRect;
    }];
    [controller addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSArray *textFields = controller.textFields;
        UITextField *usernameField = textFields[0];
        NSString *username = [usernameField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        BOOL validName = username.length >= 1 && username.length <= 16;
        NSCharacterSet *invalidCharacters = [[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"] invertedSet];
        validName = validName && [username rangeOfCharacterFromSet:invalidCharacters].location == NSNotFound;
        if (!validName) {
            controller.message = @"Minecraft usernames must be 1–16 characters and contain only letters, numbers, or underscores.";
            [self presentViewController:controller animated:YES completion:nil];
        } else {
            id callback = ^(id status, BOOL success) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!success) {
                        controller.message = @"Could not save this offline account. Check RLMLauncher's storage and try again.";
                        [self presentViewController:controller animated:YES completion:nil];
                        return;
                    }
                    if (self.whenItemSelected) self.whenItemSelected();
                    [self dismissViewControllerAnimated:YES completion:nil];
                });
            };
            [[[LocalAuthenticator alloc] initWithInput:username] loginWithCallback:callback];
        }
    }]];
    [controller addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:controller animated:YES completion:nil];
}

- (void)actionLoginMicrosoft:(UITableViewCell *)sender {
    NSURL *url = [NSURL URLWithString:@"https://login.live.com/oauth20_authorize.srf?client_id=00000000402b5328&response_type=code&scope=service%3A%3Auser.auth.xboxlive.com%3A%3AMBI_SSL&redirect_url=https%3A%2F%2Flogin.live.com%2Foauth20_desktop.srf"];

    self.authVC =
        [[ASWebAuthenticationSession alloc] initWithURL:url
        callbackURLScheme:@"ms-xal-00000000402b5328"
        completionHandler:^(NSURL * _Nullable callbackURL, NSError * _Nullable error)
    {
        if (callbackURL == nil) {
            if (error.code != ASWebAuthenticationSessionErrorCodeCanceledLogin) {
                showDialog(localize(@"Error", nil), error.localizedDescription);
            }
            return;
        }
        // NSLog(@"URL returned = %@", [callbackURL absoluteString]);

        NSDictionary *queryItems = [self parseQueryItems:callbackURL.absoluteString];
        if (queryItems[@"code"]) {
            dispatch_async(dispatch_get_main_queue(), ^(){
                self.modalInPresentation = YES;
                self.tableView.userInteractionEnabled = NO;
                [self addActivityIndicatorTo:sender];
            });
            id callback = ^(id status, BOOL success) {
                if ([status isKindOfClass:NSString.class] && [status isEqualToString:@"DEMO"] && success) {
                    showDialog(localize(@"login.warn.title.demomode", nil), localize(@"login.warn.message.demomode", nil));
                }
                dispatch_async(dispatch_get_main_queue(), ^(){
                    [self callbackMicrosoftAuth:status success:success forCell:sender];
                });
            };
            [[[MicrosoftAuthenticator alloc] initWithInput:queryItems[@"code"]] loginWithCallback:callback];
        } else {
            if ([queryItems[@"error"] hasPrefix:@"access_denied"]) {
                // Ignore access denial responses
                return;
            }
            showDialog(localize(@"Error", nil), queryItems[@"error_description"]);
        }
    }];

    self.authVC.prefersEphemeralWebBrowserSession = YES;
    self.authVC.presentationContextProvider = self;

    if ([self.authVC start] == NO) {
        showDialog(localize(@"Error", nil), @"Unable to open Safari");
    }
}

- (void)addActivityIndicatorTo:(UITableViewCell *)cell {
    UIActivityIndicatorViewStyle indicatorStyle = UIActivityIndicatorViewStyleMedium;
    UIActivityIndicatorView *indicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:indicatorStyle];
    cell.accessoryView = indicator;
    [indicator sizeToFit];
    [indicator startAnimating];
}

- (void)removeActivityIndicatorFrom:(UITableViewCell *)cell {
    UIActivityIndicatorView *indicator = (id)cell.accessoryView;
    [indicator stopAnimating];
    cell.accessoryView = nil;
}

- (void)callbackMicrosoftAuth:(id)status success:(BOOL)success forCell:(UITableViewCell *)cell {
    if (status != nil) {
        if (success) {
            cell.detailTextLabel.text = status;
        } else {
            self.modalInPresentation = NO;
            self.tableView.userInteractionEnabled = YES;
            [self removeActivityIndicatorFrom:cell];
            cell.detailTextLabel.text = [status localizedDescription];
            NSData *errorData = ((NSError *)status).userInfo[AFNetworkingOperationFailingURLResponseDataErrorKey];
            NSString *errorStr = [[NSString alloc] initWithData:errorData encoding:NSUTF8StringEncoding];
            NSLog(@"[MSA] Error: %@", errorStr);
            showDialog(localize(@"Error", nil), errorStr);
        }
    } else if (success) {
        self.whenItemSelected();
        [self removeActivityIndicatorFrom:cell];
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

#pragma mark - UIPopoverPresentationControllerDelegate
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller traitCollection:(UITraitCollection *)traitCollection {
    return UIModalPresentationNone;
}

#pragma mark - ASWebAuthenticationPresentationContextProviding
- (ASPresentationAnchor)presentationAnchorForWebAuthenticationSession:(ASWebAuthenticationSession *)session {
    return UIApplication.sharedApplication.windows.firstObject;
}

@end
