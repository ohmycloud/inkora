#import <Foundation/Foundation.h>
#include "inkora_mobile.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSArray<NSString *> *IKSyllables(void);

enum { IKFullPinyin = 0, IKNineKey = 1, IKBackspace = 0xff08, IKEnter = 0xff0d, IKEscape = 0xff1b };

@interface IKCandidate : NSObject
@property(nonatomic, readonly, copy) NSString *text;
@property(nonatomic, readonly, copy) NSString *comment;
@end

@interface IKFrame : NSObject
@property(nonatomic, readonly) BOOL handled, ascii, lastPage;
@property(nonatomic, readonly) NSUInteger page, highlighted;
@property(nonatomic, readonly, copy) NSString *preedit, *commit;
@property(nonatomic, readonly, copy) NSArray<IKCandidate *> *candidates;
+ (instancetype)emptyAscii:(BOOL)ascii;
+ (nullable instancetype)decode:(NSData *)data error:(NSError **)error;
@end

@protocol IKEngine <NSObject>
- (uint64_t)openClient:(NSError **)error;
- (BOOL)closeClient:(uint64_t)client error:(NSError **)error;
- (nullable IKFrame *)apply:(uint64_t)client action:(uint32_t)action value:(int32_t)value error:(NSError **)error;
@end

/** Owns one native runtime. All methods and final release use its opening thread. */
@interface IKRuntime : NSObject <IKEngine>
- (nullable instancetype)initWithShared:(NSURL *)shared user:(NSURL *)user error:(NSError **)error;
- (BOOL)close:(NSError **)error;
@end

@protocol IKEditor <NSObject>
- (BOOL)commit:(NSString *)text;
- (BOOL)deleteBackward;
- (BOOL)enter;
@end

/** Pure editor lifecycle. No UIKit types, surrounding text or persisted input. */
@interface IKController : NSObject
@property(nonatomic, readonly) IKFrame *frame;
@property(nonatomic, readonly) NSInteger layout;
@property(nonatomic, readonly) BOOL canCompose;
- (instancetype)initWithEngine:(nullable id<IKEngine>)engine;
- (BOOL)start:(id<IKEditor>)editor direct:(BOOL)direct error:(NSError **)error;
- (BOOL)key:(int32_t)key error:(NSError **)error;
- (BOOL)literal:(int32_t)key error:(NSError **)error;
- (BOOL)syllable:(int32_t)index error:(NSError **)error;
- (BOOL)select:(int32_t)index error:(NSError **)error;
- (BOOL)page:(int32_t)direction error:(NSError **)error;
- (BOOL)cancel:(NSError **)error;
- (BOOL)toggleAscii:(NSError **)error;
- (BOOL)setLayout:(NSInteger)layout error:(NSError **)error;
- (void)finish;
@end

/** Numeric UIKit keyboard-type values are verified against the installed SDK. */
BOOL IKDirectInput(NSInteger keyboardType, BOOL secure);

/** Validates bundled build-time assets; owns no runtime and never deploys Rime. */
@interface IKProfile : NSObject
@property(nonatomic, readonly) NSURL *shared, *user;
- (nullable instancetype)initWithBundleProfile:(NSURL *)profile privateRoot:(NSURL *)root error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
