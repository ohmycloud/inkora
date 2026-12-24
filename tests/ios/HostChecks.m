#import "IKMobile.h"
#include <stdio.h>

static NSUInteger checkpoints;
#define CHECK(value) do { checkpoints++; if (!(value)) { fprintf(stderr, "FAIL: iOS checkpoint %lu at line %d\n", (unsigned long)checkpoints, __LINE__); return 1; } } while (0)

@interface IKTestEditor : NSObject <IKEditor>
@property(nonatomic) NSMutableString *text;
@property(nonatomic) NSUInteger writes;
@property(nonatomic) BOOL accept;
@property(nonatomic, copy) BOOL (^reenter)(void);
@end
@implementation IKTestEditor
- (instancetype)init { if ((self = [super init])) { _text = [NSMutableString new]; _accept = YES; } return self; }
- (BOOL)commit:(NSString *)text {
    _writes++;
    if (_reenter) return _reenter();
    if (_accept) [_text appendString:text];
    return _accept;
}
- (BOOL)deleteBackward {
    if (_text.length) [_text deleteCharactersInRange:[_text rangeOfComposedCharacterSequenceAtIndex:_text.length - 1]];
    return _accept;
}
- (BOOL)enter { return [self commit:@"\n"]; }
@end

@interface IKForbidden : NSObject <IKEngine> @end
@implementation IKForbidden
- (uint64_t)openClient:(NSError **)error { (void)error; abort(); }
- (BOOL)closeClient:(uint64_t)client error:(NSError **)error { (void)client; (void)error; abort(); }
- (IKFrame *)apply:(uint64_t)client action:(uint32_t)action value:(int32_t)value error:(NSError **)error {
    (void)client; (void)action; (void)value; (void)error; abort();
}
@end

static BOOL type(IKController *controller, NSString *text) {
    for (NSUInteger i = 0; i < text.length; i++) if (![controller key:[text characterAtIndex:i] error:NULL]) return NO;
    return YES;
}
static BOOL choose(IKController *controller, NSString *text, NSString *spelling) {
    for (NSUInteger page = 0; page < 30; page++) {
        IKFrame *frame = controller.frame;
        for (NSUInteger i = 0; i < frame.candidates.count; i++) {
            IKCandidate *candidate = frame.candidates[i];
            if ([candidate.text isEqual:text] && (!spelling || [candidate.comment containsString:spelling]))
                return [controller select:(int32_t)i error:NULL];
        }
        if (frame.lastPage || ![controller page:1 error:NULL]) break;
    }
    return NO;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        CHECK(argc == 3);
        uint32_t header[10] = {0x314b4e49, 1, 0, 0, 0, 1, 0, 0, 0, 0};
        NSData *empty = [NSData dataWithBytes:header length:sizeof(header)];
        CHECK([IKFrame decode:empty error:NULL].candidates.count == 0);
        NSMutableData *extra = [empty mutableCopy]; [extra appendBytes:"x" length:1];
        CHECK([IKFrame decode:extra error:NULL] == nil);
        CHECK([IKFrame decode:[empty subdataWithRange:NSMakeRange(0, 39)] error:NULL] == nil);
        header[8] = 1;
        NSMutableData *utf8 = [NSMutableData dataWithBytes:header length:36];
        [utf8 appendBytes:"\xff" length:1];
        uint32_t zero = 0; [utf8 appendBytes:&zero length:4];
        CHECK([IKFrame decode:utf8 error:NULL] == nil);
        header[8] = 0; header[7] = 101;
        CHECK([IKFrame decode:[NSData dataWithBytes:header length:40] error:NULL] == nil);
        CHECK(!IKDirectInput(0, NO) && IKDirectInput(0, YES));
        for (NSNumber *kind in @[@1, @2, @3, @4, @5, @6, @7, @8, @11]) CHECK(IKDirectInput(kind.integerValue, NO));
        NSURL *shared = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]] isDirectory:YES];
        NSURL *root = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]] isDirectory:YES];
        IKProfile *profile = [[IKProfile alloc] initWithBundleProfile:shared privateRoot:root error:NULL];
        CHECK(profile && [profile.shared isEqual:shared]);
        NSURL *keep = [profile.user URLByAppendingPathComponent:@"custom-fixture.txt"];
        NSData *previous = [NSData dataWithBytes:"preserved" length:9];
        CHECK([previous writeToURL:keep options:NSDataWritingWithoutOverwriting error:NULL]);
        IKProfile *repeated = [[IKProfile alloc] initWithBundleProfile:shared privateRoot:root error:NULL];
        CHECK([repeated.user isEqual:profile.user] && [[NSData dataWithContentsOfURL:keep] isEqual:previous]);
        NSURL *damaged = [root.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"damaged-profile"];
        CHECK([NSFileManager.defaultManager copyItemAtURL:shared toURL:damaged error:NULL]);
        NSURL *manifestURL = [damaged URLByAppendingPathComponent:@"profile.json"];
        NSData *originalManifest = [NSData dataWithContentsOfURL:manifestURL];
        NSMutableDictionary *changed = [[NSJSONSerialization JSONObjectWithData:originalManifest options:NSJSONReadingMutableContainers error:NULL] mutableCopy];
        changed[@"rime"] = @"1.0";
        CHECK([[NSJSONSerialization dataWithJSONObject:changed options:0 error:NULL] writeToURL:manifestURL atomically:YES]);
        NSURL *brokenRoot = [root.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"broken-private"];
        CHECK([[IKProfile alloc] initWithBundleProfile:damaged privateRoot:brokenRoot error:NULL] == nil);
        changed[@"rime"] = @"1.18.0";
        NSMutableDictionary *paths = [changed[@"files"] mutableCopy];
        paths[@"../default.yaml"] = paths[@"default.yaml"];
        [paths removeObjectForKey:@"default.yaml"];
        changed[@"files"] = paths;
        CHECK([[NSJSONSerialization dataWithJSONObject:changed options:0 error:NULL] writeToURL:manifestURL atomically:YES]);
        CHECK([[IKProfile alloc] initWithBundleProfile:damaged privateRoot:brokenRoot error:NULL] == nil);
        CHECK([originalManifest writeToURL:manifestURL atomically:YES]);
        CHECK([[NSData dataWithBytes:"changed" length:7] writeToURL:[damaged URLByAppendingPathComponent:@"build/pinyin_simp.table.bin"] atomically:YES]);
        CHECK([[IKProfile alloc] initWithBundleProfile:damaged privateRoot:brokenRoot error:NULL] == nil
            && ![NSFileManager.defaultManager fileExistsAtPath:brokenRoot.path]);
        CHECK([[NSData dataWithContentsOfURL:keep] isEqual:previous]);
        IKRuntime *engine = [[IKRuntime alloc] initWithShared:profile.shared user:profile.user error:NULL];
        CHECK(engine != nil); // Fresh user data; no device/extension deployment.
        IKController *controller = [[IKController alloc] initWithEngine:engine];
        IKTestEditor *first = [IKTestEditor new];
        CHECK([controller start:first direct:NO error:NULL]);
        CHECK(type(controller, @"nihao") && first.writes == 0 && controller.frame.candidates.count > 0);
        CHECK(choose(controller, @"你好", nil) && [first.text isEqual:@"你好"]);
        CHECK(type(controller, @"nihao"));
        CHECK([controller setLayout:IKNineKey error:NULL] && !controller.frame.preedit.length && first.writes == 1);
        CHECK([controller key:'\'' error:NULL] && first.writes == 1);
        NSArray<NSString *> *syllables = IKSyllables();
        CHECK(syllables.count == 415);
        NSUInteger ni = [syllables indexOfObject:@"ni"], hao = [syllables indexOfObject:@"hao"];
        CHECK(ni != NSNotFound && hao != NSNotFound && type(controller, @"64426"));
        NSUInteger beforeSelection = first.writes;
        CHECK([controller syllable:(int32_t)ni error:NULL] && [controller syllable:(int32_t)hao error:NULL] && first.writes == beforeSelection);
        CHECK(choose(controller, @"你好", @"ni hao"));
        CHECK(type(controller, @"94664486") && choose(controller, @"中国", nil));
        CHECK(type(controller, @"64") && choose(controller, @"你", @"ni"));
        CHECK(type(controller, @"64") && choose(controller, @"米", @"mi"));
        CHECK([first.text isEqual:@"你好你好中国你米"]);
        CHECK(type(controller, @"64'426") && choose(controller, @"你好", @"ni hao"));
        CHECK(type(controller, @"744") && [controller page:1 error:NULL] && controller.frame.page == 1);
        CHECK([controller page:-1 error:NULL] && controller.frame.page == 0);
        NSUInteger writes = first.writes;
        CHECK([controller key:IKBackspace error:NULL] && controller.frame.preedit.length && first.writes == writes);
        CHECK([controller cancel:NULL] && !controller.frame.preedit.length && first.writes == writes);
        CHECK(type(controller, @"64426") && [controller key:IKEscape error:NULL] && !controller.frame.preedit.length);
        CHECK(type(controller, @"64426"));
        IKFrame *retained = controller.frame;
        CHECK(![controller setLayout:9 error:NULL] && controller.frame == retained && controller.layout == IKNineKey);
        CHECK([controller literal:'2' error:NULL] && [controller literal:'@' error:NULL]
              && [first.text hasSuffix:@"2@"] && !controller.frame.preedit.length);
        CHECK(type(controller, @"64426") && [controller key:' ' error:NULL] && [first.text hasSuffix:@"你好"]);
        CHECK(type(controller, @"64426") && [controller key:',' error:NULL] && [first.text hasSuffix:@"你好，"]);
        CHECK([controller toggleAscii:NULL] && controller.frame.ascii && controller.layout == IKNineKey);
        CHECK(type(controller, @"Az9") && [first.text hasSuffix:@"Az9"]);
        CHECK([controller toggleAscii:NULL] && type(controller, @"64426"));
        CHECK([controller setLayout:IKFullPinyin error:NULL] && !controller.frame.preedit.length);
        CHECK(type(controller, @"nihao") && choose(controller, @"你好", nil));
        IKTestEditor *second = [IKTestEditor new];
        CHECK(type(controller, @"nihao") && [controller start:second direct:NO error:NULL]
              && !controller.frame.preedit.length && !second.writes);
        CHECK(type(controller, @"nihao"));
        second.accept = NO;
        CHECK(![controller select:0 error:NULL] && !controller.canCompose && !controller.frame.preedit.length);
        NSUInteger rejected = second.writes;
        CHECK([controller key:'a' error:NULL] && second.writes == rejected);
        IKTestEditor *next = [IKTestEditor new], *reenter = [IKTestEditor new];
        __weak IKController *weakController = controller;
        reenter.reenter = ^BOOL { return [weakController start:next direct:NO error:NULL]; };
        CHECK([controller start:reenter direct:NO error:NULL] && type(controller, @"nihao") && [controller select:0 error:NULL]);
        CHECK(!next.writes && !controller.frame.preedit.length && type(controller, @"shi"));
        uint64_t a = [engine openClient:NULL], b = [engine openClient:NULL];
        CHECK(a && b && a != b);
        CHECK([engine apply:a action:INKORA_MOBILE_KEY value:'n' error:NULL] != nil);
        CHECK([engine apply:b action:INKORA_MOBILE_SCHEMA value:IKNineKey error:NULL] != nil);
        CHECK([engine apply:b action:INKORA_MOBILE_KEY value:'6' error:NULL].candidates.count > 0);
        retained = [engine apply:a action:INKORA_MOBILE_SNAPSHOT value:0 error:NULL];
        CHECK([retained.preedit isEqual:@"n"]);
        CHECK([engine apply:a action:INKORA_MOBILE_SCHEMA value:9 error:NULL] == nil);
        CHECK([[engine apply:a action:INKORA_MOBILE_SNAPSHOT value:0 error:NULL].preedit isEqual:retained.preedit]);
        CHECK([engine closeClient:a error:NULL] && [engine closeClient:b error:NULL]);
        CHECK([engine apply:a action:INKORA_MOBILE_SNAPSHOT value:0 error:NULL] == nil);
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block BOOL refused = NO;
        [NSThread detachNewThreadWithBlock:^{ refused = [engine openClient:NULL] == 0; dispatch_semaphore_signal(done); }];
        CHECK(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) == 0 && refused);
        IKTestEditor *protected = [IKTestEditor new];
        CHECK([controller start:first direct:NO error:NULL] && [controller setLayout:IKNineKey error:NULL] && type(controller, @"64426"));
        CHECK([controller start:protected direct:YES error:NULL] && !controller.frame.preedit.length && !controller.canCompose);
        CHECK(type(controller, @"42") && [protected.text isEqual:@"42"]);
        [controller finish];
        CHECK([engine close:NULL] && retained.preedit.length > 0);
        IKRuntime *reopened = [[IKRuntime alloc] initWithShared:profile.shared user:profile.user error:NULL];
        CHECK(reopened != nil && [reopened close:NULL]);
        IKController *plain = [[IKController alloc] initWithEngine:[IKForbidden new]];
        IKTestEditor *privateEditor = [IKTestEditor new];
        CHECK([plain start:privateEditor direct:YES error:NULL] && !plain.canCompose);
        CHECK([plain setLayout:IKNineKey error:NULL] && type(plain, @"64426") && [plain literal:'@' error:NULL]);
        CHECK([privateEditor.text isEqual:@"64426@"] && !plain.frame.preedit.length);
        [privateEditor.text setString:@"A😀"];
        CHECK([plain key:IKBackspace error:NULL] && [privateEditor.text isEqual:@"A"]);
        [plain finish];
        printf("PASS: %lu iOS Foundation/core checkpoints; installed keyboard transport remains Pending\n", (unsigned long)checkpoints);
        return 0;
    }
}
