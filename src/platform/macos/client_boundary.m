// Native exception boundaries and public endpoint queries. Policy stays in Zig.
#import <Cocoa/Cocoa.h>
#import <InputMethodKit/InputMethodKit.h>
#include <stdbool.h>

bool inkora_client_mark(void *object, const unsigned char *bytes, size_t length, NSRange selection) {
    @autoreleasepool {
        @try {
            id<IMKTextInput> client = (__bridge id)object;
            if (![(id)client respondsToSelector:@selector(setMarkedText:selectionRange:replacementRange:)]) return false;
            NSString *text = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
            if (!text) return false;
            @try {
                [client setMarkedText:text selectionRange:selection replacementRange:NSMakeRange(NSNotFound, NSNotFound)];
            } @finally { [text release]; }
            return true;
        } @catch (NSException *exception) { return false; }
    }
}

bool inkora_client_insert(void *object, const unsigned char *bytes, size_t length) {
    @autoreleasepool {
        @try {
            id<IMKTextInput> client = (__bridge id)object;
            if (![(id)client respondsToSelector:@selector(insertText:replacementRange:)]) return false;
            NSString *text = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
            if (!text) return false;
            @try { [client insertText:text replacementRange:NSMakeRange(NSNotFound, NSNotFound)]; }
            @finally { [text release]; }
            return true;
        } @catch (NSException *exception) { return false; }
    }
}

bool inkora_client_caret(void *object, NSUInteger cursor, NSRect *rectangle, int32_t *level) {
    @autoreleasepool {
        @try {
            id<IMKTextInput> client = (__bridge id)object;
            if (![(id)client respondsToSelector:@selector(attributesForCharacterIndex:lineHeightRectangle:)]) return false;
            *rectangle = NSZeroRect;
            [client attributesForCharacterIndex:cursor lineHeightRectangle:rectangle];
            *level = [(id)client respondsToSelector:@selector(windowLevel)] ? [client windowLevel] : 0;
            return true;
        } @catch (NSException *exception) { return false; }
    }
}

// Returned server is retained. Use the bundle initializer on macOS 27.2.
void *inkora_server_create(const char *connection, const char *bundle) {
    @autoreleasepool {
        @try {
            NSString *name = [NSString stringWithUTF8String:connection];
            return [[IMKServer alloc] initWithName:name bundleIdentifier:[NSString stringWithUTF8String:bundle]];
        } @catch (NSException *exception) { return NULL; }
    }
}

// Local Mach namespace only. 0 = absent, 1 = another owner, 2 = this process,
// -1 = query failure. No client requests or private IMK interfaces are used.
int32_t inkora_server_endpoint_status(const char *name) {
    @autoreleasepool {
        @try {
            NSPort *registered = [[NSMachBootstrapServer sharedInstance]
                portForName:[NSString stringWithUTF8String:name]];
            if (!registered) return 0;
            for (NSConnection *connection in [NSConnection allConnections]) {
                if ([connection isValid] && [connection rootObject] &&
                    [[connection receivePort] isEqual:registered]) return 2;
            }
            return 1;
        } @catch (NSException *exception) { return -1; }
    }
}
