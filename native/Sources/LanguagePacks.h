#import <Foundation/Foundation.h>
@interface CaptionletPack : NSObject
@property(nonatomic, readonly) NSString *identifier;
@property(nonatomic, readonly) NSString *title;
@property(nonatomic, readonly) NSString *modelName;
@property(nonatomic, readonly) NSInteger approxMB;
@property(nonatomic, readonly) NSURL *downloadURL;
+ (NSArray<CaptionletPack *> *)catalog;
@end

@interface LanguagePacks : NSObject <NSURLSessionDownloadDelegate>
@property(nonatomic, copy) void (^changed)(void);
@property(nonatomic, readonly) CaptionletPack *active;
@property(nonatomic, readonly) NSString *message;
@property(nonatomic, readonly) double progress;
- (NSURL *)modelURL:(CaptionletPack *)pack;
- (BOOL)hasPackFiles:(CaptionletPack *)pack;
- (BOOL)isInstalled:(CaptionletPack *)pack;
- (void)download:(CaptionletPack *)pack;
- (void)cancel;
- (BOOL)remove:(CaptionletPack *)pack error:(NSError **)error;
// Tests use a temporary root, real app uses its Application Support directory.
- (instancetype)initWithRoot:(NSURL *)root;
@end
