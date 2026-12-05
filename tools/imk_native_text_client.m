// Test-only selector adaptation from IMKTextInput to a real NSTextView.
// Native forwarding stays in Objective-C inside the production exception boundary.
#import <Cocoa/Cocoa.h>

@interface InkoraNativeTextClient : NSTextView
@end

@implementation InkoraNativeTextClient
- (void)setMarkedText:(id)string selectionRange:(NSRange)selection replacementRange:(NSRange)replacement {
    [super setMarkedText:string selectedRange:selection replacementRange:replacement];
}
- (NSDictionary *)attributesForCharacterIndex:(NSUInteger)index lineHeightRectangle:(NSRect *)rectangle {
    // Fixed fixture geometry; this test establishes text semantics, not caret placement.
    *rectangle = NSMakeRect(120, 180, 2, 20);
    return @{};
}
- (int32_t)windowLevel { return 0; }
@end

// Returns a retained, offscreen text view. The Zig probe releases it.
void *inkora_test_native_text_client_create(void) {
    @try {
        return [[InkoraNativeTextClient alloc] initWithFrame:NSMakeRect(0, 0, 600, 200)];
    } @catch (NSException *exception) { return NULL; }
}
