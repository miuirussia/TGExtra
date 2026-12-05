#import "ChatRulesViewController.h"
#import "TGExtraLocalization.h"
#import "../Constants.h"
#import "../PeerInfoStore.h"

#define TGLoc(key) [TGExtraLocalization localizedStringForKey:(key)]

@implementation TGExtraChatRulesViewController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TGLoc(@"CHAT_RULES_TITLE");
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
        target:self action:@selector(addExclusion)];
    self.navigationItem.rightBarButtonItem.accessibilityLabel = TGLoc(@"CHAT_EXCLUSION_ADD");
}
- (NSArray<NSNumber *> *)exclusions {
    return [NSUserDefaults.standardUserDefaults arrayForKey:kAntiRevokeExcludedPeers] ?: @[];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section < 2 ? 3 : MAX(1, self.exclusions.count);
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    NSString *key = @[@"ANTI_REVOKE_TITLE", @"DELETION_BANNER_TITLE", @"CHAT_EXCLUSIONS_TITLE"][section];
    return TGLoc(key);
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 2 ? TGLoc(@"CHAT_EXCLUSIONS_FOOTER") : nil;
}
- (NSString *)scopeKey:(NSIndexPath *)indexPath {
    return [@[@[kAntiRevokePrivate, kAntiRevokeGroups, kAntiRevokeChannels],
              @[kDeletionBannerPrivate, kDeletionBannerGroups, kDeletionBannerChannels]][indexPath.section] objectAtIndex:indexPath.row];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.numberOfLines = 0;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (indexPath.section < 2) {
        NSString *title = @[@"CHAT_KIND_PRIVATE", @"CHAT_KIND_GROUP", @"CHAT_KIND_CHANNEL"][indexPath.row];
        cell.textLabel.text = TGLoc(title);
        UISwitch *toggle = [UISwitch new];
        id value = [NSUserDefaults.standardUserDefaults objectForKey:[self scopeKey:indexPath]];
        toggle.on = value ? [value boolValue] : YES;
        toggle.tag = indexPath.section * 3 + indexPath.row;
        toggle.accessibilityLabel = cell.textLabel.text;
        [toggle addTarget:self action:@selector(scopeChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
    } else if (self.exclusions.count) {
        NSNumber *peer = self.exclusions[indexPath.row];
        NSDictionary *info = [TGExtraPeerInfoStore cachedPeerInfoForId:peer];
        cell.textLabel.text = info[@"name"] ?: [NSString stringWithFormat:@"ID %@", peer];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"ID %@", peer];
    } else {
        cell.textLabel.text = TGLoc(@"CHAT_EXCLUSIONS_EMPTY");
        cell.textLabel.textColor = UIColor.secondaryLabelColor;
    }
    return cell;
}
- (void)scopeChanged:(UISwitch *)sender {
    NSString *key = [self scopeKey:[NSIndexPath indexPathForRow:sender.tag % 3 inSection:sender.tag / 3]];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id previous = [defaults objectForKey:key];
    [defaults setBool:sender.on forKey:key];
    if (!TGExtraSavePreferences()) {
        if (previous) [defaults setObject:previous forKey:key]; else [defaults removeObjectForKey:key];
        sender.on = previous ? [previous boolValue] : YES;
    }
}
- (void)addExclusion {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:TGLoc(@"CHAT_EXCLUSION_ADD")
        message:TGLoc(@"CHAT_EXCLUSION_HINT") preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"123456 / -123456 / -1001234567890";
        field.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
        field.accessibilityLabel = @"Telegram ID";
    }];
    [alert addAction:[UIAlertAction actionWithTitle:TGLoc(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:TGLoc(@"OK") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *text = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSScanner *scanner = [NSScanner scannerWithString:text];
        long long peer = 0;
        if (![scanner scanLongLong:&peer] || !scanner.isAtEnd || peer == 0 || peer == LLONG_MIN) {
            [weakSelf showError]; return;
        }
        NSMutableArray *values = [weakSelf.exclusions mutableCopy];
        if (values.count >= 1000) { [weakSelf showError]; return; }
        if (![values containsObject:@(peer)]) [values addObject:@(peer)];
        [weakSelf saveExclusions:values];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)showError {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:TGLoc(@"CHAT_EXCLUSION_ADD")
        message:TGLoc(@"CHAT_EXCLUSION_INVALID") preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:TGLoc(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)saveExclusions:(NSArray *)values {
    NSArray *previous = self.exclusions;
    [NSUserDefaults.standardUserDefaults setObject:values forKey:kAntiRevokeExcludedPeers];
    if (!TGExtraSavePreferences()) [NSUserDefaults.standardUserDefaults setObject:previous forKey:kAntiRevokeExcludedPeers];
    [self.tableView reloadData];
}
- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 2 && self.exclusions.count > 0;
}
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (style != UITableViewCellEditingStyleDelete) return;
    NSMutableArray *values = [self.exclusions mutableCopy];
    [values removeObjectAtIndex:indexPath.row];
    [self saveExclusions:values];
}
@end
