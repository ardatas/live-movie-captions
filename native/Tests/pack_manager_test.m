#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import "LanguagePacks.h"
#import "PackArchive.h"
#import "VoskCaptionSession.h"

static void Check(BOOL condition,NSString *message) { if (!condition) { fprintf(stderr,"FAIL: %s\n",message.UTF8String); exit(1); } }
static void Spin(NSTimeInterval seconds) { [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
static void Fixtures(NSURL *root) {
    NSFileManager *fm=NSFileManager.defaultManager;
    for (NSString *name in @[@"valid",@"traversal",@"symlink",@"duplicate",@"crc"]) {
        NSURL *stage=[root URLByAppendingPathComponent:[@"extract-" stringByAppendingString:name]];
        Check([fm createDirectoryAtURL:stage withIntermediateDirectories:NO attributes:nil error:NULL],@"stage");
        NSError *error=nil;
        BOOL ok=CaptionletExtractPack([root URLByAppendingPathComponent:[name stringByAppendingString:@".zip"]],stage,@"fixture",&error);
        Check(ok==[name isEqual:@"valid"],[NSString stringWithFormat:@"archive %@: %@",name,error]);
        if (ok) Check([@"model" isEqual:[NSString stringWithContentsOfURL:[stage URLByAppendingPathComponent:@"fixture/am/final.mdl"] encoding:NSUTF8StringEncoding error:NULL]],@"valid file bytes");
    }
    LanguagePacks *packs=[[LanguagePacks alloc] initWithRoot:[root URLByAppendingPathComponent:@"packs"]];
    CaptionletPack *pack=[CaptionletPack catalog].firstObject;
    Check([CaptionletPack catalog].count==6,@"six catalog entries");
    Check(![packs isInstalled:pack],@"no implicit install");
    NSURL *model=[packs modelURL:pack];
    Check([fm createDirectoryAtURL:[model URLByAppendingPathComponent:@"am"] withIntermediateDirectories:YES attributes:nil error:NULL],@"fixture am");
    Check([fm createDirectoryAtURL:[model URLByAppendingPathComponent:@"conf"] withIntermediateDirectories:YES attributes:nil error:NULL],@"fixture conf");
    for (NSString *name in @[@"am/final.mdl",@"conf/model.conf",@".captionlet-install.json"])
        Check([@"fixture" writeToURL:[model URLByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:NULL],@"fixture file");
    Check([packs isInstalled:pack],@"detect owned installed files");
    Check([packs remove:pack error:NULL],@"delete owned pack");
    Check(![packs isInstalled:pack] && ![fm fileExistsAtPath:model.path],@"actual directory deletion");
    puts("PASS: archive paths/duplicates/symlinks/CRC and installation detection/deletion");
}
static void DownloadAndDecode(NSURL *root,NSURL *library,NSURL *audioURL) {
    LanguagePacks *packs=[[LanguagePacks alloc] initWithRoot:[root URLByAppendingPathComponent:@"real-pack"]];
    CaptionletPack *pack=[CaptionletPack catalog][1]; // English, deliberately selected in isolated test.
    [packs download:pack];
    NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+600;
    while (packs.active && NSProcessInfo.processInfo.systemUptime<deadline) Spin(0.1);
    Check([packs isInstalled:pack],packs.message);
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *model=[packs modelURL:pack];
    NSData *receipt=[NSData dataWithContentsOfURL:[model URLByAppendingPathComponent:@".captionlet-install.json"]];
    Check(receipt.length>0,@"local digest receipt");
    puts("PASS: actual official English pack download, archive validation and install");

    VoskCaptionSession *session=[[VoskCaptionSession alloc] initWithLibraryURL:library];
    __block BOOL prepared=NO;
    __block NSError *loadError=nil;
    [session prepareModel:model completion:^(NSError *err){ loadError=err; prepared=YES; }];
    deadline=NSProcessInfo.processInfo.systemUptime+60;
    while (!prepared && NSProcessInfo.processInfo.systemUptime<deadline) Spin(0.05);
    Check(prepared && !loadError,loadError.localizedDescription?:@"prepare timed out");

    NSError *error=nil;
    AVAudioFile *audio=[[AVAudioFile alloc] initForReading:audioURL error:&error];
    Check(audio!=nil,error.localizedDescription?:@"synthetic speech file");
    AVAudioPCMBuffer *buffer=[[AVAudioPCMBuffer alloc] initWithPCMFormat:audio.processingFormat frameCapacity:4096];
    Check(audio.processingFormat.channelCount==1 && buffer.floatChannelData,@"mono Float32 synthetic speech");
    AudioRing ring; Check(AudioRingInit(&ring,262144),@"synthetic ring");
    __block NSString *recognized=@"";
    __block NSString *failure=nil;
    BOOL started=[session startWithRing:&ring sampleRate:audio.processingFormat.sampleRate caption:^(NSString *text, BOOL isFinal){ (void)isFinal; if (text.length) recognized=text; } failure:^(NSString *message){ failure=message; }];
    Check(started,@"start local engine from synthetic ring");
    while (audio.framePosition<audio.length) {
        Check([audio readIntoBuffer:buffer error:&error],error.localizedDescription?:@"read speech");
        NSUInteger pos=0;
        while (pos<buffer.frameLength) {
            pos+=AudioRingPush(&ring,buffer.floatChannelData[0]+pos,buffer.frameLength-pos);
            Spin(0.025); Check(!failure,failure);
        }
    }
    float zeros[4096]={0};
    for (int i=0;i<20;i++) { AudioRingPush(&ring,zeros,4096); Spin(0.04); }
    deadline=NSProcessInfo.processInfo.systemUptime+10;
    while (AudioRingAvailable(&ring)>0 && NSProcessInfo.processInfo.systemUptime<deadline) Spin(0.05);
    Spin(0.5);
    atomic_store(&ring.accepting,false);
    [session stop];
    AudioRingDispose(&ring);
    Check(!failure,failure);
    Check(recognized.length>0,@"actual offline recognizer returned words");
    printf("PASS: synthetic file decoded locally (%s)\n",recognized.UTF8String);
    Check([packs remove:pack error:&error],error.localizedDescription?:@"actual pack removal");
    Check(![packs isInstalled:pack] && ![fm fileExistsAtPath:model.path],@"actual model bytes removed");
    puts("PASS: actual model directory removed");
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        if (argc!=2 && argc!=4) return 2;
        NSURL *root=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        if (argc==2) Fixtures(root);
        else DownloadAndDecode(root,[NSURL fileURLWithPath:@(argv[2])],[NSURL fileURLWithPath:@(argv[3])]);
    }
    return 0;
}
