#import "IKMobile.h"
#import <CommonCrypto/CommonDigest.h>

static BOOL IKFail(NSError **error, NSInteger code) {
    if (error) *error = [NSError errorWithDomain:@"dev.inkora.ios" code:code
        userInfo:@{NSLocalizedDescriptionKey: @"Inkora operation unavailable"}];
    return NO;
}

NSArray<NSString *> *IKSyllables(void) {
    NSMutableArray<NSString *> *result = [NSMutableArray new];
    for (uint32_t i = 0; i < inkora_mobile_syllable_count(); i++) {
        const uint8_t *bytes = NULL; size_t length = 0;
        if (inkora_mobile_syllable(i, &bytes, &length)) return @[];
        NSString *word = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
        if (!word) return @[];
        [result addObject:word];
    }
    return result;
}

@implementation IKCandidate
- (instancetype)initWithText:(NSString *)text comment:(NSString *)comment {
    if ((self = [super init])) { _text = [text copy]; _comment = [comment copy]; }
    return self;
}
@end

static BOOL IKRead32(NSData *data, NSUInteger *offset, uint32_t *value) {
    if (*offset > data.length || data.length - *offset < 4) return NO;
    const uint8_t *bytes = (const uint8_t *)data.bytes + *offset;
    *value = (uint32_t)bytes[0] | (uint32_t)bytes[1] << 8 | (uint32_t)bytes[2] << 16 | (uint32_t)bytes[3] << 24;
    *offset += 4;
    return YES;
}

static NSString *IKReadString(NSData *data, NSUInteger *offset) {
    uint32_t size;
    if (!IKRead32(data, offset, &size) || size > data.length - *offset) return nil;
    NSString *text = [[NSString alloc] initWithBytes:(const uint8_t *)data.bytes + *offset
                                            length:size encoding:NSUTF8StringEncoding];
    *offset += size;
    return text;
}

@implementation IKFrame
+ (instancetype)emptyAscii:(BOOL)ascii {
    IKFrame *frame = [self new];
    frame->_ascii = ascii;
    frame->_lastPage = YES;
    frame->_preedit = @"";
    frame->_commit = @"";
    frame->_candidates = @[];
    return frame;
}
+ (instancetype)decode:(NSData *)data error:(NSError **)error {
    if (data.length < 40 || data.length > 1024 * 1024) { IKFail(error, 100); return nil; }
    uint32_t h[8];
    NSUInteger offset = 0;
    for (NSUInteger i = 0; i < 8; i++) if (!IKRead32(data, &offset, &h[i])) { IKFail(error, 100); return nil; }
    if (h[0] != 0x314b4e49 || h[1] != 1 || h[2] > 1 || h[3] > 1 || h[5] > 1 || h[7] > 100
            || (h[7] == 0 ? h[6] != 0 : h[6] >= h[7])) { IKFail(error, 100); return nil; }
    NSString *preedit = IKReadString(data, &offset), *commit = IKReadString(data, &offset);
    if (!preedit || !commit) { IKFail(error, 100); return nil; }
    NSMutableArray *candidates = [NSMutableArray new];
    for (uint32_t i = 0; i < h[7]; i++) {
        NSString *text = IKReadString(data, &offset), *comment = IKReadString(data, &offset);
        if (!text || !comment) { IKFail(error, 100); return nil; }
        [candidates addObject:[[IKCandidate alloc] initWithText:text comment:comment]];
    }
    if (offset != data.length) { IKFail(error, 100); return nil; }
    IKFrame *frame = [self emptyAscii:h[3] != 0];
    frame->_handled = h[2] != 0;
    frame->_lastPage = h[5] != 0;
    frame->_page = h[4];
    frame->_highlighted = h[6];
    frame->_preedit = preedit;
    frame->_commit = commit;
    frame->_candidates = [candidates copy];
    return frame;
}
@end

@implementation IKRuntime {
    uint64_t _runtime;
    NSThread *_owner;
}
- (instancetype)initWithShared:(NSURL *)shared user:(NSURL *)user error:(NSError **)error {
    if (!(self = [super init])) return nil;
    _owner = NSThread.currentThread;
    NSData *sharedBytes = [shared.path dataUsingEncoding:NSUTF8StringEncoding];
    NSData *userBytes = [user.path dataUsingEncoding:NSUTF8StringEncoding];
    int status = inkora_mobile_open(sharedBytes.bytes, sharedBytes.length, userBytes.bytes, userBytes.length, 0, &_runtime);
    if (status) { IKFail(error, status); return nil; }
    return self;
}
- (BOOL)check:(NSError **)error {
    return (_runtime && _owner == NSThread.currentThread) || IKFail(error, INKORA_MOBILE_WRONG_THREAD);
}
- (uint64_t)openClient:(NSError **)error {
    if (![self check:error]) return 0;
    uint64_t client = 0;
    int status = inkora_mobile_client_open(_runtime, &client);
    if (status) IKFail(error, status);
    return client;
}
- (BOOL)closeClient:(uint64_t)client error:(NSError **)error {
    if (![self check:error]) return NO;
    int status = inkora_mobile_client_close(_runtime, client);
    return status == 0 || IKFail(error, status);
}
- (IKFrame *)apply:(uint64_t)client action:(uint32_t)action value:(int32_t)value error:(NSError **)error {
    if (![self check:error]) return nil;
    uint8_t *bytes = NULL;
    size_t size = 0;
    int status = inkora_mobile_apply(_runtime, client, action, value, &bytes, &size);
    if (status) { IKFail(error, status); return nil; }
    @try {
        // NSData and decoded strings own copies; no librime allocation crosses UI.
        return [IKFrame decode:[NSData dataWithBytes:bytes length:size] error:error];
    } @finally { inkora_mobile_buffer_free(bytes, size); }
}
- (BOOL)close:(NSError **)error {
    if (!_runtime) return YES;
    if (![self check:error]) return NO;
    int status = inkora_mobile_close(_runtime);
    if (status) return IKFail(error, status);
    _runtime = 0;
    return YES;
}
- (void)dealloc { [self close:NULL]; }
@end

@implementation IKController {
    id<IKEngine> _engine;
    id<IKEditor> _editor;
    uint64_t _client, _generation;
    BOOL _direct;
}
- (instancetype)initWithEngine:(id<IKEngine>)engine {
    if ((self = [super init])) { _engine = engine; _frame = [IKFrame emptyAscii:YES]; }
    return self;
}
- (BOOL)canCompose { return _editor && !_direct; }
- (BOOL)start:(id<IKEditor>)editor direct:(BOOL)direct error:(NSError **)error {
    [self finish];
    if (!editor) return IKFail(error, 101);
    _editor = editor;
    _direct = direct || !_engine;
    if (!_direct) {
        _client = [_engine openClient:error];
        if (!_client || !(_frame = [_engine apply:_client action:INKORA_MOBILE_SNAPSHOT value:0 error:error])) {
            [self finish]; return NO;
        }
    }
    return YES;
}
- (BOOL)deliver:(IKFrame *)frame error:(NSError **)error {
    if (!frame) { [self finish]; return NO; }
    uint64_t generation = _generation;
    id<IKEditor> editor = _editor;
    if (frame.commit.length) {
        BOOL accepted = [editor commit:frame.commit];
        if (generation != _generation) return YES;
        if (!accepted) { [self finish]; return IKFail(error, 102); }
    }
    _frame = frame;
    return YES;
}
- (BOOL)directKey:(int32_t)key error:(NSError **)error {
    uint64_t generation = _generation;
    id<IKEditor> editor = _editor;
    BOOL accepted = YES;
    if (key == IKBackspace) accepted = [editor deleteBackward];
    else if (key == IKEnter) accepted = [editor enter];
    else if (key != IKEscape) accepted = [editor commit:[NSString stringWithFormat:@"%c", (char)key]];
    if (generation == _generation && !accepted) { [self finish]; return IKFail(error, 102); }
    return YES;
}
- (BOOL)key:(int32_t)key error:(NSError **)error {
    if (!_editor) return YES;
    if (key != IKBackspace && key != IKEnter && key != IKEscape && (key < 0x20 || key > 0x7e)) return IKFail(error, 101);
    if (!_direct && _layout == IKNineKey && !_frame.ascii && key == '\'' && !_frame.preedit.length) return YES;
    if (_direct) return [self directKey:key error:error];
    uint64_t generation = _generation;
    IKFrame *frame = [_engine apply:_client action:INKORA_MOBILE_KEY value:key error:error];
    if (![self deliver:frame error:error]) return NO;
    if (generation == _generation && !frame.handled) return [self directKey:key error:error];
    return YES;
}
- (BOOL)literal:(int32_t)key error:(NSError **)error {
    if (key < 0x20 || key > 0x7e) return IKFail(error, 101);
    if (!_editor) return YES;
    return [self cancel:error] && [self directKey:key error:error];
}
- (BOOL)select:(int32_t)index error:(NSError **)error {
    return !_client || [self deliver:[_engine apply:_client action:INKORA_MOBILE_SELECT value:index error:error] error:error];
}
- (BOOL)page:(int32_t)direction error:(NSError **)error {
    return !_client || [self deliver:[_engine apply:_client action:INKORA_MOBILE_PAGE value:direction error:error] error:error];
}
- (BOOL)replaceFrame:(uint32_t)action value:(int32_t)value error:(NSError **)error {
    if (!_client) return YES;
    IKFrame *frame = [_engine apply:_client action:action value:value error:error];
    if (!frame) { [self finish]; return NO; }
    _frame = frame;
    return YES;
}
- (BOOL)syllable:(int32_t)index error:(NSError **)error {
    if (_layout != IKNineKey || _frame.ascii) return IKFail(error, 101);
    return [self replaceFrame:INKORA_MOBILE_SYLLABLE value:index error:error];
}
- (BOOL)cancel:(NSError **)error { return [self replaceFrame:INKORA_MOBILE_DISCARD value:0 error:error]; }
- (BOOL)toggleAscii:(NSError **)error { return [self replaceFrame:INKORA_MOBILE_ASCII value:!_frame.ascii error:error]; }
- (BOOL)setLayout:(NSInteger)layout error:(NSError **)error {
    if (layout != IKFullPinyin && layout != IKNineKey) return IKFail(error, 101);
    // A refused destination preserves the existing frame/layout/composition.
    if (!_client) return YES;
    IKFrame *frame = [_engine apply:_client action:INKORA_MOBILE_SCHEMA value:(int32_t)layout error:error];
    if (!frame) return NO;
    _frame = frame;
    _layout = layout;
    return YES;
}
- (void)finish {
    _generation++;
    _editor = nil;
    _frame = [IKFrame emptyAscii:YES];
    _layout = IKFullPinyin;
    uint64_t client = _client;
    _client = 0;
    if (client) [_engine closeClient:client error:NULL];
}
- (void)dealloc { [self finish]; }
@end

BOOL IKDirectInput(NSInteger keyboardType, BOOL secure) {
    if (secure) return YES;
    switch (keyboardType) { case 1: case 2: case 3: case 4: case 5: case 6: case 7: case 8: case 11: return YES; default: return NO; }
}

static NSString *IKHash(NSData *data) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *text = [NSMutableString new];
    for (NSUInteger i = 0; i < sizeof(digest); i++) [text appendFormat:@"%02x", digest[i]];
    return text;
}

@implementation IKProfile
- (instancetype)initWithBundleProfile:(NSURL *)profile privateRoot:(NSURL *)root error:(NSError **)error {
    if (!(self = [super init])) return nil;
    NSData *bytes = [NSData dataWithContentsOfURL:[profile URLByAppendingPathComponent:@"profile.json"]
                                        options:NSDataReadingMappedIfSafe error:error];
    if (!bytes || bytes.length > 16384) { IKFail(error, 103); return nil; }
    id manifest = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:error];
    if (![manifest isKindOfClass:NSDictionary.class] || ![manifest[@"format"] isEqual:@1]
            || ![manifest[@"rime"] isEqual:@"1.18.0"]
            || ![manifest[@"files"] isKindOfClass:NSDictionary.class]) { IKFail(error, 103); return nil; }
    NSDictionary *files = manifest[@"files"];
    NSSet *required = [NSSet setWithArray:@[@"default.yaml", @"inkora_pinyin.schema.yaml", @"inkora_t9.schema.yaml",
        @"pinyin_simp.dict.yaml", @"build/default.yaml", @"build/inkora_pinyin.schema.yaml", @"build/inkora_t9.schema.yaml",
        @"build/pinyin_simp.prism.bin", @"build/inkora_t9.prism.bin", @"build/pinyin_simp.table.bin", @"build/pinyin_simp.reverse.bin"]];
    if (![[NSSet setWithArray:files.allKeys] isEqual:required]) { IKFail(error, 103); return nil; }
    for (NSString *name in required) {
        id expected = files[name];
        NSURL *url = [profile URLByAppendingPathComponent:name];
        NSNumber *link = nil;
        if (![url getResourceValue:&link forKey:NSURLIsSymbolicLinkKey error:error] || link.boolValue) { IKFail(error, 103); return nil; }
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:error];
        if (!attributes || [attributes[NSFileSize] unsignedLongLongValue] > 32 * 1024 * 1024) { IKFail(error, 103); return nil; }
        NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
        if (![expected isKindOfClass:NSString.class] || !data || ![IKHash(data) isEqual:expected]) { IKFail(error, 103); return nil; }
    }
    _shared = profile;
    NSURL *version = [root URLByAppendingPathComponent:[@"bootstrap-" stringByAppendingString:IKHash(bytes)] isDirectory:YES];
    _user = [version URLByAppendingPathComponent:@"user" isDirectory:YES];
    if (![NSFileManager.defaultManager createDirectoryAtURL:_user withIntermediateDirectories:YES attributes:nil error:error]) return nil;
    // The extension's own container needs neither an App Group nor full access.
    if (![version setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:error]) return nil;
    return self;
}
@end
