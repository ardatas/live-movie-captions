#import <Foundation/Foundation.h>
#include "AudioRing.h"

@interface SystemAudioTap : NSObject
@property(nonatomic, readonly) double sampleRate;
@property(nonatomic, readonly) AudioRing *ring;
- (BOOL)start:(NSError **)error;
- (void)stop;
@end
