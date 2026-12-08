#import <UIKit/UIKit.h>

@interface IKSetupViewController : UIViewController @end
@implementation IKSetupViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Inkora";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    UIStackView *content = [UIStackView new];
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 18;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
        [content.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:24],
        [content.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-24],
        [content.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:24],
        [content.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24],
        [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-48]]];
    for (NSString *text in @[@"Offline Chinese keyboard",
        @"Full pinyin and nine-key pinyin are included. The private dictionary is prepared at build time. Full Access is not required.",
        @"Enable manually in Settings → General → Keyboard → Keyboards → Add New Keyboard → Inkora. Then choose Inkora with the globe key.",
        @"Use 九宫 / 26键 to switch layouts. Choose a candidate or press space to insert Chinese. Layout changes and interruptions discard preedit without inserting it.",
        @"iOS uses its own keyboard for secure and some phone fields. Inkora also bypasses Rime for direct-only fields. Host apps may disable third-party keyboards."]) {
        UILabel *label = [UILabel new];
        label.text = text;
        label.numberOfLines = 0;
        label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        label.adjustsFontForContentSizeCategory = YES;
        [content addArrangedSubview:label];
    }
    [self field:content placeholder:@"Try full or nine-key pinyin" secure:NO type:UIKeyboardTypeDefault];
    [self field:content placeholder:@"Password · System keyboard" secure:YES type:UIKeyboardTypeDefault];
    [self field:content placeholder:@"Numbers · Direct input" secure:NO type:UIKeyboardTypeNumberPad];
    UILabel *notice = [UILabel new];
    notice.numberOfLines = 0;
    notice.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    notice.text = @"Local prototype · no telemetry or network features · no automatic enabling. Bootstrap pinyin-simp dictionary: Apache-2.0. Source notices are bundled in Notices. Device compatibility, signing and release review remain Pending. Sample text is not saved.";
    [content addArrangedSubview:notice];
}
- (void)field:(UIStackView *)content placeholder:(NSString *)placeholder secure:(BOOL)secure type:(UIKeyboardType)type {
    UITextField *field = [UITextField new];
    field.placeholder = placeholder;
    field.secureTextEntry = secure;
    field.keyboardType = type;
    field.borderStyle = UITextBorderStyleRoundedRect;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    [field.heightAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;
    [content addArrangedSubview:field];
}
@end

@interface IKSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic) UIWindow *window;
@end
@implementation IKSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    (void)session; (void)options;
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[IKSetupViewController new]];
    [self.window makeKeyAndVisible];
}
@end

@interface IKAppDelegate : UIResponder <UIApplicationDelegate> @end
@implementation IKAppDelegate @end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(IKAppDelegate.class)); }
}
