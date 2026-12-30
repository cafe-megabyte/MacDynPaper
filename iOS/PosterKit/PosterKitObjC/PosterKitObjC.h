// Declarations reconstructed from the iOS 27.3 runtime (PosterKit is private). Only what the poster uses.
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@interface PRRenderer : NSObject
@property (readonly) UIView *backgroundView, *foregroundView, *floatingView;
/// The block gets a mutable copy of the preferences. Check every selector on it before use.
- (void)updatePreferences:(void (NS_NOESCAPE ^)(NSObject *preferences))block;
- (void)noteContentSignificantlyChanged;
@end
@interface PREditor : NSObject @end
@interface PREditingLook : NSObject
- (instancetype)initWithIdentifier:(NSString *)i displayName:(NSString *)n;
@end
@interface PRPosterDescriptor : NSObject @end
@interface PRMutablePosterDescriptor : PRPosterDescriptor
+ (instancetype)mutableDescriptorWithIdentifier:(NSString *)i;
@end
@interface PRUpdatingSessionInfo : NSObject @end
@protocol PRRenderingDelegate <NSObject>
- (void)renderer:(PRRenderer *)r didInitializeWithEnvironment:(id)e;
- (void)renderer:(PRRenderer *)r didUpdateEnvironment:(id)e withTransition:(nullable id)t;
- (void)rendererDidInvalidate:(PRRenderer *)r;
@end
@protocol PREditingDelegate <NSObject>
- (void)editor:(PREditor *)e didInitializeWithEnvironment:(id)env;
- (void)editor:(PREditor *)e didUpdateEnvironment:(id)env withTransition:(nullable id)t;
- (NSArray<PREditingLook *> *)looksForEditor:(PREditor *)e;
- (void)editor:(PREditor *)e populateViews:(id)views forLook:(PREditingLook *)look;
- (void)editor:(PREditor *)e finalizeWithCompletion:(void (^)(void))c;
- (void)editorDidInvalidate:(PREditor *)e;
@end
@protocol PRUpdatingDelegate <NSObject>
@optional
- (void)updateDescriptors:(NSArray<PRPosterDescriptor *> *)d withSessionInfo:(nullable PRUpdatingSessionInfo *)s completion:(void (^)(NSArray<PRPosterDescriptor *> *_Nullable, NSError *_Nullable))c;
- (void)updateConfiguration:(id)k withSessionInfo:(nullable PRUpdatingSessionInfo *)s completion:(void (^)(id _Nullable, NSError *_Nullable))c;
@end
NS_ASSUME_NONNULL_END
