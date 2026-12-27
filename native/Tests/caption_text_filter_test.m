#import <Foundation/Foundation.h>
#import "CaptionTextFilter.h"

static void Expect(NSString *actual, NSString *expected, const char *description) {
    if ((actual == nil && expected == nil) || [actual isEqualToString:expected]) return;
    fprintf(stderr, "FAIL: %s\n", description);
    exit(1);
}

int main(void) {
    @autoreleasepool {
        CaptionTextFilter *filter = [CaptionTextFilter new];
        Expect([filter acceptText:@" hello " isFinal:NO], @"hello", "first partial");
        Expect([filter acceptText:@"hello" isFinal:NO], nil, "redundant partial suppressed");
        Expect([filter acceptText:@"" isFinal:NO], nil, "empty partial ignored");
        Expect([filter acceptText:@"hello" isFinal:NO], nil, "empty partial does not re-show stale text");
        Expect([filter acceptText:@"hello" isFinal:YES], nil, "redundant final not re-shown");
        Expect([filter acceptText:@"hello" isFinal:NO], @"hello", "same phrase in next utterance shown");
        Expect([filter acceptText:@"" isFinal:YES], nil, "empty final marks utterance boundary");
        Expect([filter acceptText:@"hello" isFinal:YES], @"hello", "final-only repeated utterance shown");
        Expect([filter acceptText:@"hello" isFinal:YES], @"hello", "next final-only phrase shown");
        Expect([filter acceptText:@"hello world" isFinal:NO], @"hello world", "changed partial shown");
        Expect([filter acceptText:@"hello world!" isFinal:YES], @"hello world!", "corrected final shown");
        Expect([filter acceptText:@"hello world!" isFinal:NO], @"hello world!", "identical text accepted after final");
        [filter reset];
        Expect([filter acceptText:@"hello world!" isFinal:NO], @"hello world!", "session reset accepts prior text");
        Expect([filter acceptText:@"1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17" isFinal:NO], @"2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17", "caption tail preserves last 16 words");
        puts("PASS: caption partial/final deduplication, repeated utterances and session reset");
    }
    return 0;
}
