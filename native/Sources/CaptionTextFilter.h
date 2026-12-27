#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// Main-queue state: suppress redundant updates within an utterance, not across
// recognizer boundaries. Empty finals still end the utterance.
@interface CaptionTextFilter : NSObject
- (nullable NSString *)acceptText:(NSString *)text isFinal:(BOOL)isFinal;
- (void)reset;
@end
NS_ASSUME_NONNULL_END
