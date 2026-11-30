#import "AccountListViewController.h"
#import "ios_uikit_bridge.h"
#import "utils.h"

@interface AccountListViewController (ElyAuthentication)
- (void)beginHorizonAccountPolling;
- (void)finishHorizonAccountWaitWithError:(NSString *)message;
- (void)addActivityIndicatorTo:(UITableViewCell *)cell;
@end

@implementation AccountListViewController (ElyAuthentication)

- (void)actionLoginEly:(UIView *)sender {
    UIAlertController *controller = [UIAlertController alertControllerWithTitle:@"Sign in to Ely.by"
        message:@"Credentials are sent directly to Ely.by and are not retained by RLMLauncher."
        preferredStyle:UIAlertControllerStyleAlert];
    [controller addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Username or email";
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [controller addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Account secret";
        field.secureTextEntry = YES;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    }];
    [controller addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Two-factor code (optional)";
        field.keyboardType = UIKeyboardTypeNumberPad;
    }];
    [controller addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil)
        style:UIAlertActionStyleCancel handler:nil]];
    [controller addAction:[UIAlertAction actionWithTitle:localize(@"Sign in", nil)
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *username = controller.textFields[0].text ?: @"";
        NSString *secret = controller.textFields[1].text ?: @"";
        NSString *otp = controller.textFields[2].text ?: @"";
        [self setValue:(UITableViewCell *)sender forKey:@"elySigningCell"];
        self.modalInPresentation = YES;
        self.tableView.userInteractionEnabled = NO;
        [self addActivityIndicatorTo:(UITableViewCell *)sender];
        if (!horizon_account_ely_sign_in(username.UTF8String, secret.UTF8String, otp.UTF8String)) {
            [self finishHorizonAccountWaitWithError:@"Could not start Ely.by sign-in."];
            return;
        }
        [self beginHorizonAccountPolling];
    }]];
    controller.popoverPresentationController.sourceView = sender;
    controller.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:controller animated:YES completion:nil];
}

@end
