#import "CaptionTextFilter.h"

static NSString *CaptionTail(NSString *text) {
    // Composed-character safe: retain just the recent part of an evolving hypothesis.
    NSArray<NSString *> *parts = [text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    for (NSString *word in parts) if (word.length) [words addObject:word];
    NSUInteger start = words.count > 16 ? words.count - 16 : 0;
    NSString *tail = [[words subarrayWithRange:NSMakeRange(start, words.count - start)] componentsJoinedByString:@" "];
    if (tail.length > 200) {
        NSRange range = [tail rangeOfComposedCharacterSequencesForRange:NSMakeRange(tail.length - 200, 200)];
        tail = [tail substringWithRange:range];
    }
    return tail;
}

@implementation CaptionTextFilter {
    NSString *_lastHypothesis;
}

- (nullable NSString *)acceptText:(NSString *)text isFinal:(BOOL)isFinal {
    NSString *hypothesis = CaptionTail(text);
    NSString *update = nil;
    if (hypothesis.length && ![hypothesis isEqualToString:_lastHypothesis]) {
        _lastHypothesis = hypothesis;
        update = hypothesis;
    }
    // A final result is the boundary between utterances. If it is identical to
    // the last partial, it need not be shown again, but the next identical
    // utterance must be accepted. Never reset on idle hiding or empty partials.
    if (isFinal) [self reset];
    return update;
}

- (void)reset { _lastHypothesis = nil; }
@end
