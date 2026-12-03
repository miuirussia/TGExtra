#import "SettingsV2Bridge.h"

static Class TGExtraSettingsV2Class(NSString *name) {
    return NSClassFromString([@"ProfileScreen." stringByAppendingString:name]) ?:
        NSClassFromString([@"TelegramUI." stringByAppendingString:name]);
}

%group TGExtraSettingsV2
%hook TGExtraSettingsSectionStackView
- (void)setHidden:(BOOL)hidden {
    %orig;
    [TGExtraSettingsV2Bridge prepareStack:self];
}
%end

%hook TGExtraSettingsPageContentView
- (void)setBounds:(CGRect)bounds {
    %orig;
    [TGExtraSettingsV2Bridge updateContentView:self];
}
%end
%end

%ctor {
    Class stack = TGExtraSettingsV2Class(@"ProfileSectionStackView");
    Class content = TGExtraSettingsV2Class(@"ProfilePageContentView");
    if (stack && content) {
        %init(TGExtraSettingsV2, TGExtraSettingsSectionStackView = stack, TGExtraSettingsPageContentView = content);
    }
}
