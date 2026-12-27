#import <Foundation/Foundation.h>
#import "VoskCaptionSession.h"
#import "CaptionTextFilter.h"

static void Check(BOOL condition, const char *description) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", description); exit(1); }
}
static void Spin(void) { [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]]; }

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        Check(argc==2,"fixture dylib path");
        VoskCaptionSession *session=[[VoskCaptionSession alloc] initWithLibraryURL:[NSURL fileURLWithPath:@(argv[1])]];
        __block BOOL prepared=NO;
        __block NSError *loadError=nil;
        [session prepareModel:[NSURL fileURLWithPath:@"/unused-fixture-model"] completion:^(NSError *error) { loadError=error; prepared=YES; }];
        NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+5;
        while (!prepared && NSProcessInfo.processInfo.systemUptime<deadline) Spin();
        Check(prepared && !loadError,"prepare injected Vosk ABI");
        AudioRing ring;
        Check(AudioRingInit(&ring,65536),"fixture ring");
        float samples[8192]={0};
        for (int i=0;i<6;i++) Check(AudioRingPush(&ring,samples,8192)==8192,"write synthetic samples");
        NSMutableArray<NSString *> *events=[NSMutableArray array];
        NSMutableArray<NSString *> *visible=[NSMutableArray array];
        CaptionTextFilter *filter=[CaptionTextFilter new];
        __block NSString *failure=nil;
        Check([session startWithRing:&ring sampleRate:48000 caption:^(NSString *text, BOOL isFinal) {
            Check(NSThread.isMainThread,"result callback on main thread");
            [events addObject:[NSString stringWithFormat:@"%@:%@",isFinal?@"final":@"partial",text]];
            NSString *update=[filter acceptText:text isFinal:isFinal];
            if (update) [visible addObject:update];
        } failure:^(NSString *message) { failure=message; }],"start fixture recognizer");
        deadline=NSProcessInfo.processInfo.systemUptime+5;
        while (events.count<6 && !failure && NSProcessInfo.processInfo.systemUptime<deadline) Spin();
        atomic_store(&ring.accepting,false);
        [session stop];
        AudioRingDispose(&ring);
        Check(!failure,"no recognizer error");
        Check([events isEqualToArray:@[@"partial:hello",@"partial:hello",@"final:hello",@"partial:hello",@"final:",@"partial:hello"]],"preserve partial and final events including empty final");
        Check([visible isEqualToArray:@[@"hello",@"hello",@"hello"]],"repeat phrases only across boundaries");
        puts("PASS: Vosk callback boundary fixture, including identical and empty finals");
    }
    return 0;
}
