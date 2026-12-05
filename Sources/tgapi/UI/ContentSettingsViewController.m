#import "ContentSettingsViewController.h"
#import <objc/message.h>
#import "TGExtraLocalization.h"
#import "../ContentSettings.h"

#define TGLoc(key) [TGExtraLocalization localizedStringForKey:(key)]

static NSString *accountLabel(NSString *account) {
    Class store = NSClassFromString(@"TGExtraPeerInfoStore");
    SEL selector = NSSelectorFromString(@"accountTitle:");
    NSString *title = account && [store respondsToSelector:selector] ?
        ((id (*)(id, SEL, id))objc_msgSend)(store, selector, account) : nil;
    if (!title.length) {
        title = [account hasPrefix:@"account-"] ? [account substringFromIndex:8] : @"—";
        if (title.length > 6) title = [@"…" stringByAppendingString:[title substringFromIndex:title.length - 6]];
    }
    return [NSString stringWithFormat:TGLoc(@"SENSITIVE_CONTENT_ACCOUNT"), title];
}

@interface TGExtraContentSettingsViewController ()
@property(nonatomic, copy) NSArray<NSString *> *accounts;
@property(nonatomic, copy) NSString *account;
@property(nonatomic, copy) NSDictionary *settings;
@property(nonatomic) BOOL busy;
@end

@implementation TGExtraContentSettingsViewController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TGLoc(@"SENSITIVE_CONTENT_TITLE");
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
        target:self action:@selector(refresh)];
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self refresh]; }
- (void)refresh {
    if (self.busy) return;
    self.accounts = [TGExtraContentSettings availableAccounts];
    if (![self.accounts containsObject:self.account]) self.account = self.accounts.firstObject;
    if (!self.account) { self.settings = nil; [self.tableView reloadData]; return; }
    self.busy = YES;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    [self.tableView reloadData];
    __weak typeof(self) weakSelf = self;
    [TGExtraContentSettings refreshForAccount:self.account completion:^(NSDictionary *settings, NSError *error) {
        [weakSelf finish:settings error:error];
    }];
}
- (void)finish:(NSDictionary *)settings error:(NSError *)error {
    self.busy = NO;
    self.settings = settings;
    self.navigationItem.rightBarButtonItem.enabled = YES;
    [self.tableView reloadData];
    if (error && self.view.window) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:TGLoc(@"SENSITIVE_CONTENT_FAILED")
            message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:TGLoc(@"OK") style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 1; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return self.account ? nil : TGLoc(@"SENSITIVE_CONTENT_UNAVAILABLE");
    if (self.settings && ![self.settings[@"canChange"] boolValue]) return TGLoc(@"SENSITIVE_CONTENT_LOCKED");
    return TGLoc(@"SENSITIVE_CONTENT_FOOTER");
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.textLabel.adjustsFontForContentSizeCategory = YES;
    cell.textLabel.numberOfLines = 0;
    if (indexPath.section == 0) {
        cell.textLabel.text = accountLabel(self.account);
        cell.accessoryType = self.accounts.count > 1 ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
        cell.selectionStyle = self.busy ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
    } else {
        cell.textLabel.text = TGLoc(@"SENSITIVE_CONTENT_ENABLED");
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (self.busy) {
            UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
            spinner.accessibilityLabel = TGLoc(@"SENSITIVE_CONTENT_LOADING");
            [spinner startAnimating]; cell.accessoryView = spinner;
        } else {
            UISwitch *toggle = [UISwitch new];
            toggle.on = [self.settings[@"enabled"] boolValue];
            toggle.enabled = self.account && [self.settings[@"canChange"] boolValue];
            toggle.accessibilityLabel = cell.textLabel.text;
            [toggle addTarget:self action:@selector(changed:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
        }
    }
    return cell;
}
- (void)changed:(UISwitch *)sender {
    if (self.busy || !self.account || ![self.settings[@"canChange"] boolValue]) return;
    self.busy = YES;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    [self.tableView reloadData];
    __weak typeof(self) weakSelf = self;
    [TGExtraContentSettings setEnabled:sender.on account:self.account completion:^(NSDictionary *settings, NSError *error) {
        [weakSelf finish:settings error:error];
    }];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 0 || self.busy || self.accounts.count < 2) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:TGLoc(@"SENSITIVE_CONTENT_TITLE") message:nil
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    for (NSString *account in self.accounts) {
        NSString *title = accountLabel(account);
        [alert addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            weakSelf.account = account; weakSelf.settings = nil; [weakSelf refresh];
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:TGLoc(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.sourceView = [tableView cellForRowAtIndexPath:indexPath];
    alert.popoverPresentationController.sourceRect = alert.popoverPresentationController.sourceView.bounds;
    [self presentViewController:alert animated:YES completion:nil];
}
@end
