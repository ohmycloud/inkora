#import <UIKit/UIKit.h>
#import "IKMobile.h"
#include <math.h>

_Static_assert(UIKeyboardTypeASCIICapable == 1 && UIKeyboardTypeNumbersAndPunctuation == 2 && UIKeyboardTypeURL == 3
    && UIKeyboardTypeNumberPad == 4 && UIKeyboardTypePhonePad == 5 && UIKeyboardTypeNamePhonePad == 6
    && UIKeyboardTypeEmailAddress == 7 && UIKeyboardTypeDecimalPad == 8 && UIKeyboardTypeASCIICapableNumberPad == 11,
    "Portable direct-input policy must match UIKit");

@interface IKKeyboardViewController : UIInputViewController
@property(nonatomic) BOOL active;
@property(nonatomic) NSUInteger deliveryDepth;
@end

/** Captures one proxy/document identity. No surrounding/selected text is read. */
@interface IKProxyEditor : NSObject <IKEditor>
- (instancetype)initWithOwner:(IKKeyboardViewController *)owner proxy:(id<UITextDocumentProxy>)proxy;
@end
@implementation IKProxyEditor {
    __weak IKKeyboardViewController *_owner;
    id<UITextDocumentProxy> _proxy;
    NSUUID *_document;
    NSInteger _kind;
    BOOL _secure;
}
- (instancetype)initWithOwner:(IKKeyboardViewController *)owner proxy:(id<UITextDocumentProxy>)proxy {
    if ((self = [super init])) {
        _owner = owner; _proxy = proxy; _document = [proxy.documentIdentifier copy];
        _kind = [proxy respondsToSelector:@selector(keyboardType)] ? proxy.keyboardType : UIKeyboardTypeASCIICapable;
        _secure = [proxy respondsToSelector:@selector(isSecureTextEntry)] && proxy.secureTextEntry;
    }
    return self;
}
- (BOOL)write:(BOOL)deletion text:(NSString *)text {
    IKKeyboardViewController *owner = _owner;
    if (!owner.active || ![owner.textDocumentProxy.documentIdentifier isEqual:_document]) return NO;
    id<UITextDocumentProxy> current = owner.textDocumentProxy;
    NSInteger kind = [current respondsToSelector:@selector(keyboardType)] ? current.keyboardType : UIKeyboardTypeASCIICapable;
    BOOL secure = [current respondsToSelector:@selector(isSecureTextEntry)] && current.secureTextEntry;
    if (kind != _kind || secure != _secure) return NO;
    owner.deliveryDepth++;
    @try {
        if (deletion) [_proxy deleteBackward];
        else [_proxy insertText:text];
    } @finally { owner.deliveryDepth--; }
    // UITextDocumentProxy has no success acknowledgement. Never retry a write.
    return YES;
}
- (BOOL)commit:(NSString *)text { return [self write:NO text:text]; }
- (BOOL)deleteBackward { return [self write:YES text:@""]; }
- (BOOL)enter { return [self write:NO text:@"\n"]; }
@end

@implementation IKKeyboardViewController {
    UIStackView *_content, *_expandedPanel, *_syllableChoices;
    UIScrollView *_expandedScroll, *_syllableScroll;
    NSLayoutConstraint *_keyboardHeight, *_leading, *_trailing, *_top;
    NSInteger _sizeChoice, _gapChoice, _positionChoice;
    CGFloat _floatX, _floatY;
    BOOL _expanded;
    NSArray<NSString *> *_syllables;
    IKRuntime *_runtime;
    IKController *_controller;
    NSUUID *_document;
    BOOL _direct, _shift, _symbols, _numeric, _renderedNine;
    NSInteger _preferredLayout;
    NSInteger _boundKind;
    NSString *_status;
    UILabel *_preedit;
    UIStackView *_candidates, *_keys;
    UIButton *_previous, *_next, *_mode, *_layout, *_symbol, *_globe, *_expandButton;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    NSUserDefaults *preferences = NSUserDefaults.standardUserDefaults;
    _sizeChoice = MAX(0, MIN(2, [preferences integerForKey:@"inkora.height"]));
    _gapChoice = MAX(0, MIN(2, [preferences integerForKey:@"inkora.spacing"]));
    _positionChoice = MAX(0, MIN(3, [preferences integerForKey:@"inkora.position"]));
    _floatX = [preferences objectForKey:@"inkora.floatX"] ? [preferences doubleForKey:@"inkora.floatX"] : 0.5;
    _floatY = [preferences doubleForKey:@"inkora.floatY"];
    if (!isfinite(_floatX)) _floatX = 0.5;
    if (!isfinite(_floatY)) _floatY = 0;
    _floatX = MAX(0, MIN(1, _floatX)); _floatY = MAX(0, MIN(50, _floatY));
    self.primaryLanguage = @"zh-Hans";
    self.hasDictationKey = NO;
    _controller = [[IKController alloc] initWithEngine:nil];
    _status = @"Inkora";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    UIStackView *content = [self stack:UILayoutConstraintAxisVertical];
    _content = content;
    content.backgroundColor = UIColor.systemGroupedBackgroundColor;
    content.spacing = [self gap];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:content];
    NSLayoutConstraint *height = [self.view.heightAnchor constraintEqualToConstant:344];
    _keyboardHeight = height;
    _leading = [content.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:4];
    _trailing = [content.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-4];
    _top = [content.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:4];
    height.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[height,
        _leading, _trailing, _top,
        [content.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-4]]];
    _preedit = [UILabel new];
    _preedit.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    _preedit.adjustsFontForContentSizeCategory = YES;
    _preedit.adjustsFontSizeToFitWidth = YES;
    _preedit.minimumScaleFactor = 0.7;
    [content addArrangedSubview:_preedit];
    [_preedit.heightAnchor constraintGreaterThanOrEqualToConstant:26].active = YES;
    UIStackView *bar = [self stack:UILayoutConstraintAxisHorizontal];
    _previous = [self button:@"‹" selector:@selector(previous:)];
    _next = [self button:@"›" selector:@selector(next:)];
    [bar addArrangedSubview:_previous];
    UIScrollView *scroll = [UIScrollView new];
    scroll.showsHorizontalScrollIndicator = NO;
    _candidates = [self stack:UILayoutConstraintAxisHorizontal];
    _candidates.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:_candidates];
    [NSLayoutConstraint activateConstraints:@[
        [_candidates.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [_candidates.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [_candidates.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [_candidates.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [_candidates.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor],
        [_previous.widthAnchor constraintEqualToConstant:36], [_next.widthAnchor constraintEqualToConstant:36],
        [bar.heightAnchor constraintEqualToConstant:48]]];
    [bar addArrangedSubview:scroll];
    [bar addArrangedSubview:_next];
    [content addArrangedSubview:bar];
    _syllableScroll = [UIScrollView new];
    _syllableChoices = [self stack:UILayoutConstraintAxisHorizontal];
    [self attachScrollable:_syllableChoices to:_syllableScroll horizontal:YES];
    [_syllableScroll.heightAnchor constraintEqualToConstant:34].active = YES;
    [content addArrangedSubview:_syllableScroll];
    _expandedScroll = [UIScrollView new];
    _expandedPanel = [self stack:UILayoutConstraintAxisVertical];
    [self attachScrollable:_expandedPanel to:_expandedScroll horizontal:NO];
    [_expandedScroll.heightAnchor constraintEqualToConstant:138].active = YES;
    _expandedScroll.hidden = YES;
    [content addArrangedSubview:_expandedScroll];
    _keys = [self stack:UILayoutConstraintAxisVertical];
    _keys.distribution = UIStackViewDistributionFillEqually;
    [content addArrangedSubview:_keys];
    UIStackView *bottom = [self stack:UILayoutConstraintAxisHorizontal];
    bottom.distribution = UIStackViewDistributionFillEqually;
    _symbol = [self button:@"123" selector:@selector(symbols:)];
    _mode = [self button:@"中文" selector:@selector(mode:)];
    _globe = [self button:@"🌐" selector:NULL];
    [_globe addTarget:self action:@selector(handleInputModeListFromView:withEvent:) forControlEvents:UIControlEventAllTouchEvents];
    [_globe addTarget:self action:@selector(cancel:) forControlEvents:UIControlEventTouchDown];
    UIButton *space = [self key:@"空格" code:' '];
    UIButton *enter = [self key:@"↵" code:IKEnter];
    for (UIView *button in @[_symbol, _mode, _globe, space, enter]) [bottom addArrangedSubview:button];
    [bottom.heightAnchor constraintEqualToConstant:44].active = YES;
    [content addArrangedSubview:bottom];
    UIStackView *tools = [self stack:UILayoutConstraintAxisHorizontal];
    tools.distribution = UIStackViewDistributionFillEqually;
    _layout = [self button:@"九宫" selector:@selector(layout:)];
    _expandButton = [self button:@"展开" selector:@selector(expand:)];
    UIButton *options = [self button:@"布局" selector:NULL];
    options.showsMenuAsPrimaryAction = YES;
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIMenuElement *> *menus = [NSMutableArray new];
    NSArray *names = @[@[@"紧凑高度", @"标准高度", @"加高键盘"], @[@"紧凑间距", @"标准间距", @"宽松间距"], @[@"全宽布局", @"左手布局", @"右手布局", @"悬浮布局"]];
    for (NSInteger section = 0; section < 3; section++) for (NSInteger choice = 0; choice < [names[section] count]; choice++) {
        NSInteger group = section, value = choice;
        [menus addObject:[UIAction actionWithTitle:names[section][choice] image:nil identifier:nil handler:^(__kindof UIAction *action) {
            (void)action;
            IKKeyboardViewController *owner = weakSelf;
            if (!owner) return;
            if (group == 0) owner->_sizeChoice = value;
            if (group == 1) owner->_gapChoice = value;
            if (group == 2) owner->_positionChoice = value;
            [owner saveGeometry]; [owner rebuild]; [owner render];
        }]];
    }
    options.menu = [UIMenu menuWithTitle:@"键盘布局" children:menus];
    UIButton *handle = [self button:@"↔" selector:NULL];
    handle.accessibilityLabel = @"拖动悬浮键盘";
    [handle addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];
    for (UIView *button in @[[self button:@"取消" selector:@selector(cancel:)], _layout,
                             _expandButton, options, handle, [self button:@"收起" selector:@selector(hide:)]]) [tools addArrangedSubview:button];
    [tools.heightAnchor constraintEqualToConstant:36].active = YES;
    [content addArrangedSubview:tools];
    [self rebuild];
    [self render];
}
- (UIStackView *)stack:(UILayoutConstraintAxis)axis {
    UIStackView *stack = [UIStackView new];
    stack.axis = axis;
    stack.spacing = [self gap];
    return stack;
}
- (UIButton *)button:(NSString *)title selector:(SEL)selector {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.titleLabel.numberOfLines = 2;
    button.titleLabel.textAlignment = NSTextAlignmentCenter;
    button.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    button.accessibilityLabel = title;
    if (selector) [button addTarget:self action:selector forControlEvents:UIControlEventTouchUpInside];
    return button;
}
- (UIButton *)key:(NSString *)label code:(int32_t)code {
    UIButton *button = [self button:label selector:@selector(key:)];
    button.tag = code;
    return button;
}
- (void)clear:(UIStackView *)stack {
    for (UIView *view in stack.arrangedSubviews) { [stack removeArrangedSubview:view]; [view removeFromSuperview]; }
}
- (void)rebuild {
    [self clear:_keys];
    [_symbol setTitle:_symbols ? @"返回" : @"123" forState:UIControlStateNormal];
    if (_renderedNine && !_symbols) {
        NSArray *labels = @[@"分词\n'", @"2\nABC", @"3\nDEF", @"4\nGHI", @"5\nJKL", @"6\nMNO", @"7\nPQRS", @"8\nTUV", @"9\nWXYZ"];
        for (NSInteger r = 0; r < 3; r++) {
            UIStackView *row = [self stack:UILayoutConstraintAxisHorizontal];
            row.distribution = UIStackViewDistributionFillEqually;
            for (NSInteger c = 0; c < 3; c++) {
                NSInteger index = r * 3 + c;
                [row addArrangedSubview:[self key:labels[index] code:index == 0 ? '\'' : (int32_t)('1' + index)]];
            }
            [row addArrangedSubview:[self key:@[@"⌫", @"，", @"。"][r] code:(int32_t[]){IKBackspace, ',', '.'}[r]]];
            [_keys addArrangedSubview:row];
        }
    } else {
        NSArray<NSString *> *rows = _symbols ? @[@"1234567890", @"-/:;()$&@\"", @".,?!'#+=*%"] : @[@"qwertyuiop", @"asdfghjkl", @"zxcvbnm"];
        for (NSInteger r = 0; r < 3; r++) {
            UIStackView *row = [self stack:UILayoutConstraintAxisHorizontal];
            row.distribution = UIStackViewDistributionFillEqually;
            if (r == 2) [row addArrangedSubview:[self button:_shift ? @"⇧●" : @"⇧" selector:@selector(shift:)]];
            NSString *letters = _shift ? rows[r].uppercaseString : rows[r];
            for (NSUInteger i = 0; i < letters.length; i++)
                [row addArrangedSubview:[self key:[letters substringWithRange:NSMakeRange(i, 1)] code:[letters characterAtIndex:i]]];
            if (r == 2) [row addArrangedSubview:[self key:@"⌫" code:IKBackspace]];
            [_keys addArrangedSubview:row];
        }
    }
}
- (void)render {
    BOOL nine = _controller.canCompose && !_controller.frame.ascii && _controller.layout == IKNineKey;
    if (nine != _renderedNine) { _renderedNine = nine; _shift = NO; _symbols = _numeric; [self rebuild]; }
    IKFrame *frame = _controller.frame;
    if (!_controller.canCompose || !frame.candidates.count) _expanded = NO;
    [_expandButton setTitle:_expanded ? @"收起" : @"展开" forState:UIControlStateNormal];
    _expandButton.enabled = _controller.canCompose && frame.candidates.count > 0;
    _preedit.text = frame.preedit.length ? frame.preedit : (_controller.canCompose
        ? (frame.ascii ? @"Inkora · ABC" : nine ? @"Inkora · Nine-key pinyin" : @"Inkora · Full pinyin") : _status);
    [_mode setTitle:frame.ascii ? @"ABC" : @"中文" forState:UIControlStateNormal];
    [_layout setTitle:_controller.layout == IKNineKey ? @"26键" : @"九宫" forState:UIControlStateNormal];
    _mode.enabled = _layout.enabled = _controller.canCompose;
    _previous.enabled = _controller.canCompose && frame.page > 0;
    _next.enabled = _controller.canCompose && frame.candidates.count && !frame.lastPage;
    _globe.hidden = !self.needsInputModeSwitchKey;
    [self clear:_candidates]; [self clear:_expandedPanel]; [self clear:_syllableChoices];
    if (nine && frame.preedit.length) {
        if (!_syllables) _syllables = IKSyllables();
        NSString *input = [frame.preedit stringByReplacingOccurrencesOfString:@" " withString:@""];
        NSUInteger start = 0;
        while (start < input.length && (([input characterAtIndex:start] >= 'a' && [input characterAtIndex:start] <= 'z') || [input characterAtIndex:start] == '\'')) start++;
        input = [input substringFromIndex:start];
        NSUInteger visible = 0;
        for (NSUInteger i = 0; i < _syllables.count && visible < 48; i++) {
            NSString *word = _syllables[i]; NSMutableString *code = [NSMutableString new];
            for (NSUInteger k = 0; k < word.length; k++) [code appendFormat:@"%c", "22233344455566677778889999"[[word characterAtIndex:k] - 'a']];
            if (![input hasPrefix:code]) continue;
            UIButton *choice = [self choice:word index:(int32_t)i syllable:YES frame:frame];
            [choice.widthAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
            [_syllableChoices addArrangedSubview:choice]; visible++;
        }
    }
    _syllableScroll.hidden = _syllableChoices.arrangedSubviews.count == 0;
    _expandedScroll.hidden = !_expanded;
    for (NSUInteger i = 0; i < frame.candidates.count; i++) {
        IKCandidate *candidate = frame.candidates[i];
        NSString *title = candidate.comment.length ? [NSString stringWithFormat:@" %@ %@ ", candidate.text, candidate.comment]
                                                  : [NSString stringWithFormat:@" %@ ", candidate.text];
        UIButton *button = [self choice:title index:(int32_t)i syllable:NO frame:frame];
        button.tag = (NSInteger)i;
        [button.widthAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
        [_candidates addArrangedSubview:button];
        if (_expanded) {
            if (i % 2 == 0) {
                UIStackView *row = [self stack:UILayoutConstraintAxisHorizontal]; row.distribution = UIStackViewDistributionFillEqually;
                [_expandedPanel addArrangedSubview:row];
            }
            UIStackView *row = (UIStackView *)_expandedPanel.arrangedSubviews.lastObject;
            UIButton *copy = [self choice:title index:(int32_t)i syllable:NO frame:frame];
            [copy.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
            [row addArrangedSubview:copy];
        }
    }
    [self applyGeometry];
}
- (void)viewDidAppear:(BOOL)animated { [super viewDidAppear:animated]; self.active = YES; [self bind]; }
- (void)viewWillDisappear:(BOOL)animated { self.active = NO; [self releaseRuntime]; [super viewWillDisappear:animated]; }
- (void)viewWillLayoutSubviews { [super viewWillLayoutSubviews]; _globe.hidden = !self.needsInputModeSwitchKey; }
- (void)releaseRuntime {
    [_controller finish];
    [_runtime close:NULL];
    _runtime = nil;
    _document = nil;
    _controller = [[IKController alloc] initWithEngine:nil];
}
- (NSInteger)kind:(id<UITextDocumentProxy>)proxy {
    return [proxy respondsToSelector:@selector(keyboardType)] ? proxy.keyboardType : UIKeyboardTypeASCIICapable;
}
- (BOOL)direct:(id<UITextDocumentProxy>)proxy {
    BOOL secure = [proxy respondsToSelector:@selector(isSecureTextEntry)] && proxy.secureTextEntry;
    return IKDirectInput([self kind:proxy], secure);
}
- (void)bind {
    if (!self.active) return;
    _expanded = NO;
    [self releaseRuntime];
    id<UITextDocumentProxy> proxy = self.textDocumentProxy;
    _document = [proxy.documentIdentifier copy];
    if (!_document) { _status = @"Inkora · No editor"; [self render]; return; }
    _direct = [self direct:proxy];
    NSInteger kind = [self kind:proxy];
    _boundKind = kind;
    _numeric = kind == UIKeyboardTypeNumberPad || kind == UIKeyboardTypePhonePad || kind == UIKeyboardTypeDecimalPad
        || kind == UIKeyboardTypeASCIICapableNumberPad || kind == UIKeyboardTypeNumbersAndPunctuation;
    _symbols = _numeric;
    _shift = NO;
    _status = _direct ? @"Inkora · Direct input · Learning off" : @"Inkora · Chinese unavailable";
    if (!_direct) {
        NSURL *resources = [NSBundle bundleForClass:self.class].resourceURL;
        NSURL *root = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
        IKProfile *profile = root ? [[IKProfile alloc] initWithBundleProfile:[resources URLByAppendingPathComponent:@"Bootstrap"]
                                                               privateRoot:[root URLByAppendingPathComponent:@"Inkora"] error:NULL] : nil;
        if (profile) _runtime = [[IKRuntime alloc] initWithShared:profile.shared user:profile.user error:NULL];
        if (_runtime) _controller = [[IKController alloc] initWithEngine:_runtime];
    }
    IKProxyEditor *editor = [[IKProxyEditor alloc] initWithOwner:self proxy:proxy];
    if (![_controller start:editor direct:_direct error:NULL]
            || (_controller.canCompose && ![_controller setLayout:_preferredLayout error:NULL])) {
        [self fallback];
    }
    [self rebuild];
    [self render];
}
- (void)fallback {
    [self releaseRuntime];
    _status = @"Inkora · Chinese unavailable · Direct input";
    if (self.active) {
        id<UITextDocumentProxy> proxy = self.textDocumentProxy;
        _document = [proxy.documentIdentifier copy];
        if (_document) [_controller start:[[IKProxyEditor alloc] initWithOwner:self proxy:proxy] direct:YES error:NULL];
    }
}
- (void)perform:(BOOL (^)(IKController *))action {
    if (!self.active) return;
    id<UITextDocumentProxy> proxy = self.textDocumentProxy;
    if (![proxy.documentIdentifier isEqual:_document] || [self direct:proxy] != _direct || [self kind:proxy] != _boundKind) {
        [self bind];
        return; // Consume the old binding's event; never replay into the new field.
    }
    if (!action(_controller)) [self fallback];
    [self render];
}
- (void)interrupt {
    if (!self.active) return;
    id<UITextDocumentProxy> proxy = self.textDocumentProxy;
    if (![proxy.documentIdentifier isEqual:_document] || [self direct:proxy] != _direct || [self kind:proxy] != _boundKind) { [self bind]; return; }
    // Without reading host text, asynchronous callbacks are conservatively
    // treated as interruptions. Synchronous callbacks inside our writes are safe.
    if (!self.deliveryDepth && _controller.frame.preedit.length) [self perform:^BOOL(IKController *c) { return [c cancel:NULL]; }];
}
- (void)textWillChange:(id<UITextInput>)input { (void)input; [self interrupt]; }
- (void)textDidChange:(id<UITextInput>)input { (void)input; [self interrupt]; }
- (void)selectionWillChange:(id<UITextInput>)input { (void)input; [self interrupt]; }
- (void)selectionDidChange:(id<UITextInput>)input { (void)input; [self interrupt]; }
- (void)key:(UIButton *)sender {
    int32_t key = (int32_t)sender.tag;
    BOOL literal = _symbols && key >= 0x20 && key <= 0x7e;
    [self perform:^BOOL(IKController *c) { return literal ? [c literal:key error:NULL] : [c key:key error:NULL]; }];
    if (_shift) { _shift = NO; [self rebuild]; }
}
- (CGFloat)gap { return (CGFloat[]){1, 3, 6}[_gapChoice]; }
- (void)attachScrollable:(UIStackView *)stack to:(UIScrollView *)scroll horizontal:(BOOL)horizontal {
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[[stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        horizontal ? [stack.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor] : [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor]]];
}
- (UIButton *)choice:(NSString *)title index:(int32_t)index syllable:(BOOL)syllable frame:(IKFrame *)frame {
    UIButton *button = [self button:title selector:NULL];
    __weak typeof(self) weakSelf = self;
    [button addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
        (void)action;
        IKKeyboardViewController *owner = weakSelf;
        if (!owner || owner->_controller.frame != frame) return;
        [owner perform:^BOOL(IKController *client) { return syllable ? [client syllable:index error:NULL] : [client select:index error:NULL]; }];
    }] forControlEvents:UIControlEventTouchUpInside];
    return button;
}
- (void)expand:(id)sender { (void)sender; _expanded = !_expanded; [self render]; }
- (void)saveGeometry {
    NSUserDefaults *p = NSUserDefaults.standardUserDefaults;
    [p setInteger:_sizeChoice forKey:@"inkora.height"]; [p setInteger:_gapChoice forKey:@"inkora.spacing"];
    [p setInteger:_positionChoice forKey:@"inkora.position"]; [p setDouble:_floatX forKey:@"inkora.floatX"]; [p setDouble:_floatY forKey:@"inkora.floatY"];
}
- (void)applyGeometry {
    CGFloat available = MAX(0, self.view.bounds.size.width - 8), width = available;
    if (available >= 320 && _positionChoice) width = MIN(available, _positionChoice == 3 ? MIN(440, MAX(280, available * 0.72)) : MAX(280, available * 0.82));
    CGFloat x = _positionChoice == 2 ? available - width : _positionChoice == 3 ? (available - width) * _floatX : 0;
    _leading.constant = 4 + x; _trailing.constant = -4 - (available - width - x);
    _top.constant = 4 + (_positionChoice == 3 ? _floatY : 0);
    _content.spacing = [self gap];
    _keyboardHeight.constant = (CGFloat[]){344, 380, 424}[_sizeChoice] + 6 * [self gap] + (_expanded ? 138 : 0) + (_syllableScroll.hidden ? 0 : 34) + (_positionChoice == 3 ? _floatY : 0);
}
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; [self applyGeometry]; }
- (void)drag:(UIPanGestureRecognizer *)gesture {
    if (_positionChoice != 3) return;
    CGPoint movement = [gesture translationInView:self.view];
    CGFloat room = MAX(1, self.view.bounds.size.width - _content.bounds.size.width - 8);
    _floatX = MAX(0, MIN(1, _floatX + movement.x / room)); _floatY = MAX(0, MIN(50, _floatY + movement.y));
    [gesture setTranslation:CGPointZero inView:self.view]; [self applyGeometry];
    if (gesture.state == UIGestureRecognizerStateEnded) [self saveGeometry];
}
- (void)candidate:(UIButton *)sender { [self perform:^BOOL(IKController *c) { return [c select:(int32_t)sender.tag error:NULL]; }]; }
- (void)previous:(id)sender { (void)sender; [self perform:^BOOL(IKController *c) { return [c page:-1 error:NULL]; }]; }
- (void)next:(id)sender { (void)sender; [self perform:^BOOL(IKController *c) { return [c page:1 error:NULL]; }]; }
- (void)cancel:(id)sender { (void)sender; [self perform:^BOOL(IKController *c) { return [c cancel:NULL]; }]; }
- (void)mode:(id)sender { (void)sender; [self perform:^BOOL(IKController *c) { return [c toggleAscii:NULL]; }]; }
- (void)shift:(id)sender { (void)sender; _shift = !_shift; [self rebuild]; }
- (void)symbols:(id)sender { (void)sender; _symbols = !_symbols; if (_symbols) [self cancel:nil]; [self rebuild]; }
- (void)layout:(id)sender {
    (void)sender;
    [self perform:^BOOL(IKController *c) {
        if (!c.canCompose) return YES;
        NSInteger target = c.layout == IKNineKey ? IKFullPinyin : IKNineKey;
        if (![c setLayout:target error:NULL]) return NO;
        self->_preferredLayout = target;
        return YES;
    }];
}
- (void)hide:(id)sender { (void)sender; [self releaseRuntime]; [self dismissKeyboard]; }
- (void)dealloc { [_controller finish]; [_runtime close:NULL]; }
@end
