#import "SettingsController.h"
#import "Icons.h"
#import "MessageLogViewController.h"
#import "ChatRulesViewController.h"
#import "ContentSettingsViewController.h"

static NSString *const kTGExtraTweakVersion = @TGEXTRA_VERSION;

@implementation TGExtra

- (void)viewDidLoad {
  self.isGhostModeExpanded = [[NSUserDefaults standardUserDefaults] boolForKey:kGhostDetailsToggle];

  [super viewDidLoad];
  [self setupTableView];
  [self setupIconAsHeader];
  [self setupFooterView];
  [self setupApplyButton];
  self.title = @"TGExtra";
  self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
  self.tableView.rowHeight = UITableViewAutomaticDimension;
  self.tableView.estimatedRowHeight = 72;

  [[NSNotificationCenter defaultCenter]
      addObserver:self
         selector:@selector(didChangeLanguage)
             name:@"LanguageChangedNotification"
           object:nil];

  [[NSNotificationCenter defaultCenter]
      addObserver:self
         selector:@selector(didChangeFakeLocation)
             name:@"TGExtraLocationChanged"
           object:nil];
}

- (void)setupFooterView {
  UIView *footerView = [[UIView alloc]
      initWithFrame:CGRectMake(0, 0, self.tableView.frame.size.width, 60)];
  UILabel *versionLabel = [[UILabel alloc] init];
  versionLabel.translatesAutoresizingMaskIntoConstraints = NO;
  versionLabel.font = [UIFont systemFontOfSize:12];
  versionLabel.textColor = [UIColor secondaryLabelColor];
  versionLabel.textAlignment = NSTextAlignmentCenter;
  versionLabel.numberOfLines = 0;

  NSBundle *clientBundle = NSBundle.mainBundle;
  NSString *clientName = [clientBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"];
  if (clientName.length == 0) {
    clientName = [clientBundle objectForInfoDictionaryKey:@"CFBundleName"];
  }
  if (clientName.length == 0) {
    clientName = clientBundle.bundleIdentifier;
  }
  versionLabel.text =
      [NSString stringWithFormat:@"TGExtra Version %@ (%@)\n%@",
                                 kTGExtraTweakVersion, @TGEXTRA_COMMIT, clientName];

  [footerView addSubview:versionLabel];

  [NSLayoutConstraint activateConstraints:@[
    [versionLabel.topAnchor constraintEqualToAnchor:footerView.topAnchor
                                           constant:20],
    [versionLabel.centerXAnchor
        constraintEqualToAnchor:footerView.centerXAnchor],
    [versionLabel.leadingAnchor constraintEqualToAnchor:footerView.leadingAnchor
                                               constant:20],
    [versionLabel.trailingAnchor
        constraintEqualToAnchor:footerView.trailingAnchor
                       constant:-20]
  ]];

  self.tableView.tableFooterView = footerView;
}

- (void)didChangeLanguage {
  [self.tableView reloadData];
}

- (void)didChangeFakeLocation {
  NSIndexSet *section = [NSIndexSet indexSetWithIndex:FAKE_LOCATION];
  [self.tableView reloadSections:section
                withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (void)setupTableView {
  self.tableView =
      [[UITableView alloc] initWithFrame:CGRectZero
                                   style:UITableViewStyleInsetGrouped];
  self.tableView.delegate = self;
  self.tableView.dataSource = self;
  self.tableView.translatesAutoresizingMaskIntoConstraints = NO;

  [self.view addSubview:self.tableView];

  [NSLayoutConstraint activateConstraints:@[
    [self.tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
    [self.tableView.leadingAnchor
        constraintEqualToAnchor:self.view.leadingAnchor],
    [self.tableView.trailingAnchor
        constraintEqualToAnchor:self.view.trailingAnchor],
    [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
  ]];
}

- (void)setupIconAsHeader {
  UIView *headerContainer = [[UIView alloc]
      initWithFrame:CGRectMake(0, 0, self.tableView.frame.size.width, 120)];

  NSData *imageData = [[NSData alloc]
      initWithBase64EncodedString:CHOCOPNG
                          options:NSDataBase64DecodingIgnoreUnknownCharacters];
  UIImageView *iconView =
      [[UIImageView alloc] initWithImage:[UIImage imageWithData:imageData]];
  iconView.translatesAutoresizingMaskIntoConstraints = NO;
  iconView.layer.cornerRadius = 100 / 4;
  iconView.userInteractionEnabled = YES;
  iconView.clipsToBounds = YES;
  iconView.contentMode = UIViewContentModeScaleAspectFill;
  iconView.tag = 100;

  [headerContainer addSubview:iconView];

  [NSLayoutConstraint activateConstraints:@[
    [iconView.topAnchor constraintEqualToAnchor:headerContainer.topAnchor
                                       constant:10],
    [iconView.centerXAnchor
        constraintEqualToAnchor:headerContainer.centerXAnchor],
    [iconView.widthAnchor constraintEqualToConstant:100],
    [iconView.heightAnchor constraintEqualToConstant:100],

  ]];

  self.tableView.tableHeaderView = headerContainer;
}

- (void)setupApplyButton {
  UIButton *applyChangesButton = [UIButton buttonWithType:UIButtonTypeSystem];
  UIImage *applyImage = [UIImage systemImageNamed:@"checkmark.square"];
  applyImage =
      [applyImage imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
  applyChangesButton.accessibilityLabel = TGLoc(@"APPLY");
  applyChangesButton.frame = CGRectMake(0, 0, 44, 44);
  applyChangesButton.tintColor = [UIColor systemPinkColor];
  [applyChangesButton setImage:applyImage forState:UIControlStateNormal];
  [applyChangesButton addTarget:self
                         action:@selector(applyChanges)
               forControlEvents:UIControlEventTouchUpInside];
  UIBarButtonItem *applyButtonItem =
      [[UIBarButtonItem alloc] initWithCustomView:applyChangesButton];
  self.navigationItem.rightBarButtonItems = @[ applyButtonItem ];
}

- (UIColor *)dynamicColorBW {
  static dispatch_once_t token;
  static UIColor *cached;
  dispatch_once(&token, ^{
    cached = [UIColor colorWithDynamicProvider:^UIColor *_Nonnull(
                          UITraitCollection *_Nonnull trait) {
      if (trait.userInterfaceStyle == UIUserInterfaceStyleDark) {
        return [UIColor whiteColor];
      } else {
        return [UIColor blackColor];
      }
    }];
  });
  return cached;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  return [self settingsCellForTableView:tableView indexPath:indexPath];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
  return SECTION_COUNT;
}

- (NSInteger)tableView:(UITableView *)tableView
    numberOfRowsInSection:(NSInteger)section {
  NSArray *rows = [TGExtraSettingRow featureRowsForSection:section];
  if (rows) return rows.count + (section == MESSAGE_HISTORY ? 2 : section == CONTENT_ACCESS ? 1 : 0);

  switch (section) {
  case GHOST_MODE:
    return 2 + (self.isGhostModeExpanded ? [TGExtraSettingRow ghostRows].count : 0);
  case GHOST_EXCEPTIONS:
    return MAX((NSInteger)[TGExtraGhostExceptions all].count, 1);
  case FAKE_LOCATION:
    return 2;
  case LANGUAGE:
    return 1;
  case SETTINGS_TRANSFER:
    return 2;
  case TOOLS:
    return 3 + (self.isCleanupExpanded ? 3 : 0);
  case CREDITS:
    return 2;
  default:
    return 0;
  }
  return 0;
}

- (NSString *)tableView:(UITableView *)tableView
    titleForHeaderInSection:(NSInteger)section {

  switch (section) {
  case GHOST_MODE:
    return TGLoc(@"GHOST_MODE_SECTION_HEADER");
  case GHOST_EXCEPTIONS:
    return TGLoc(@"GHOST_EXCEPTIONS_SECTION_HEADER");
  case MESSAGE_HISTORY:
    return TGLoc(@"MESSAGE_HISTORY_SECTION_HEADER");
  case CONTENT_ACCESS:
    return TGLoc(@"CONTENT_ACCESS_SECTION_HEADER");
  case MEDIA:
    return TGLoc(@"MEDIA_SECTION_HEADER");
  case INTERFACE:
    return TGLoc(@"INTERFACE_SECTION_HEADER");
  case FAKE_LOCATION:
    return TGLoc(@"FAKE_LOCATION_SECTION_HEADER");
  case LANGUAGE:
    return TGLoc(@"LANGUAGE_SECTION_HEADER");
  case TOOLS:
    return TGLoc(@"TOOLS_SECTION_HEADER");
  case SETTINGS_TRANSFER:
    return TGLoc(@"SETTINGS_TRANSFER_TITLE");
  case CREDITS:
    return TGLoc(@"CREDITS_SECTION_HEADER");
  default:
    return nil;
  }
  return nil;
}

- (NSString *)tableView:(UITableView *)tableView
    titleForFooterInSection:(NSInteger)section {
  if (section == GHOST_EXCEPTIONS) {
    return TGLoc(@"GHOST_EXCEPTIONS_SECTION_FOOTER");
  }
  return nil;
}

- (void)tableView:(UITableView *)tableView
    didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  [tableView deselectRowAtIndexPath:indexPath animated:YES];

  if (indexPath.section == MESSAGE_HISTORY && indexPath.row == [TGExtraSettingRow featureRowsForSection:MESSAGE_HISTORY].count) {
    [self.navigationController pushViewController:[TGExtraMessageLogViewController new] animated:YES];
    return;
  }
  if (indexPath.section == MESSAGE_HISTORY && indexPath.row == [TGExtraSettingRow featureRowsForSection:MESSAGE_HISTORY].count + 1) {
    [self.navigationController pushViewController:[TGExtraChatRulesViewController new] animated:YES];
    return;
  }
  if (indexPath.section == CONTENT_ACCESS && indexPath.row == [TGExtraSettingRow featureRowsForSection:CONTENT_ACCESS].count) {
    [self.navigationController pushViewController:[TGExtraContentSettingsViewController new] animated:YES];
    return;
  }
  if (indexPath.section == SETTINGS_TRANSFER) {
    if (indexPath.row == 0) [self exportSettings];
    else [self importSettings];
    return;
  }

  if (indexPath.section == GHOST_MODE && indexPath.row == 1) { // Ghost Expansion
    self.isGhostModeExpanded = !self.isGhostModeExpanded;
    [[NSUserDefaults standardUserDefaults] setBool:self.isGhostModeExpanded
                                            forKey:kGhostDetailsToggle];
    TGExtraSavePreferences();
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:GHOST_MODE]
                  withRowAnimation:UITableViewRowAnimationAutomatic];
    return;
  }

  if (indexPath.section == GHOST_EXCEPTIONS) {
    NSArray<NSDictionary *> *exceptions = [TGExtraGhostExceptions all];
    if (indexPath.row < (NSInteger)exceptions.count) {
      [self openProfileForException:exceptions[indexPath.row]];
    }
    return;
  }

  if (indexPath.section == FAKE_LOCATION) { // Fake Location
    if (indexPath.row == 1) {
      [self showLocationSelector];
    }
  }

  if (indexPath.section == LANGUAGE) { // Language
    if (indexPath.row == 0) {
      [self showLanguageSelector];
    }
  }

  if (indexPath.section == TOOLS) {
    NSInteger toolRow = indexPath.row - 1;
    if (toolRow < 0) return;
    if (toolRow == 0) {
      self.isCleanupExpanded = !self.isCleanupExpanded;
      [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:TOOLS]
                    withRowAnimation:UITableViewRowAnimationAutomatic];
    } else if (!self.isCleanupExpanded || toolRow == 4) {
      [self showDebugLog];
    } else if (toolRow == 1) {
      [self confirmClearMessageData];
    } else if (toolRow == 2) {
      [self confirmClearTemporaryFiles];
    } else if (toolRow == 3) {
      [self clearFilePickerFixCache];
    }
    return;
  }

  if (indexPath.section == CREDITS) {
    if (indexPath.row == 0) {
      NSURL *url = [NSURL URLWithString:@"https://github.com/miuirussia/TGExtra"];
      if ([[UIApplication sharedApplication] canOpenURL:url]) {
        [[UIApplication sharedApplication] openURL:url
                                           options:@{}
                                 completionHandler:nil];
      }
    } else if (indexPath.row == 1) {
      [self showDisclaimer];
    }
  }
}

- (void)showDisclaimer {
  UIAlertController *alert =
      [UIAlertController alertControllerWithTitle:TGLoc(@"DISCLAIMER")
                                          message:TGLoc(@"AUTHOR_MESSAGE")
                                   preferredStyle:UIAlertControllerStyleAlert];

  UIAlertAction *okAction =
      [UIAlertAction actionWithTitle:TGLoc(@"OK")
                               style:UIAlertActionStyleDefault
                             handler:nil];

  [alert addAction:okAction];

  [self presentViewController:alert animated:YES completion:nil];
}

- (void)showLanguageSelector {
  LanguageSelector *ui = [LanguageSelector new];
  UINavigationController *navVC =
      [[UINavigationController alloc] initWithRootViewController:ui];
  [self presentViewController:navVC animated:YES completion:nil];
}

- (void)showLocationSelector {
  LocationSelector *ui = [LocationSelector new];
  UINavigationController *navVC =
      [[UINavigationController alloc] initWithRootViewController:ui];
  [self presentViewController:navVC animated:YES completion:nil];
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

@end
