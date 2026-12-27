#import <Foundation/Foundation.h>
#include "AudioRing.h"
@interface VoskCaptionSession : NSObject
- (instancetype)initWithLibraryURL:(NSURL *)libraryURL;
// Prepare without opening audio. Completion is delivered on the main queue.
- (void)prepareModel:(NSURL *)modelURL completion:(void (^)(NSError *error))completion;
// Caller retains ownership of ring until stop returns. Result handlers use main queue. A final result (including empty text) marks an utterance boundary.
- (BOOL)startWithRing:(AudioRing *)ring sampleRate:(double)sampleRate caption:(void (^)(NSString *text, BOOL isFinal))caption failure:(void (^)(NSString *message))failure;
- (void)stop;
@end
