// Native test exception never unwinds through a Zig callback.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <stdbool.h>

static void fail_mark(id self, SEL command, id text, NSRange selection, NSRange replacement) {
    [NSException raise:@"InkoraFixtureDisconnected" format:@"In-process test client failure"];
}

bool inkora_test_make_faulty(id client) {
    Class parent = object_getClass(client);
    Class cls = objc_getClass("InkoraFaultyFixtureClient");
    if (!cls) {
        cls = objc_allocateClassPair(parent, "InkoraFaultyFixtureClient", 0);
        if (!cls) return false;
        if (!class_addMethod(cls, @selector(setMarkedText:selectionRange:replacementRange:), (IMP)fail_mark, "v@:@{_NSRange=QQ}{_NSRange=QQ}")) {
            objc_disposeClassPair(cls);
            return false;
        }
        objc_registerClassPair(cls);
    }
    if (class_getInstanceSize(cls) != class_getInstanceSize(parent)) return false;
    object_setClass(client, cls);
    return true;
}
