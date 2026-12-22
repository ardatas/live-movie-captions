#import "LanguagePacks.h"
#import "PackArchive.h"
#import <CommonCrypto/CommonDigest.h>
#include <sys/stat.h>
#include <math.h>

@implementation CaptionletPack
+ (instancetype)pack:(NSString *)identifier title:(NSString *)title model:(NSString *)model mb:(NSInteger)mb {
    CaptionletPack *p=[CaptionletPack new];
    p->_identifier=[identifier copy]; p->_title=[title copy]; p->_modelName=[model copy]; p->_approxMB=mb;
    p->_downloadURL=[NSURL URLWithString:[NSString stringWithFormat:@"https://alphacephei.com/vosk/models/%@.zip",model]];
    return p;
}
+ (NSArray<CaptionletPack *> *)catalog {
    static NSArray *packs; static dispatch_once_t once;
    dispatch_once(&once, ^{
        packs=@[
            [self pack:@"de-DE" title:@"Deutsch" model:@"vosk-model-small-de-0.15" mb:45],
            [self pack:@"en-US" title:@"English (US)" model:@"vosk-model-small-en-us-0.15" mb:40],
            [self pack:@"tr-TR" title:@"Türkçe" model:@"vosk-model-small-tr-0.3" mb:35],
            [self pack:@"fr-FR" title:@"Français" model:@"vosk-model-small-fr-0.22" mb:41],
            [self pack:@"es-ES" title:@"Español" model:@"vosk-model-small-es-0.42" mb:39],
            [self pack:@"it-IT" title:@"Italiano" model:@"vosk-model-small-it-0.22" mb:48]
        ];
    });
    return packs;
}
@end

@implementation LanguagePacks {
    NSURL *_root;
    NSURLSession *_session;
    NSURLSessionDownloadTask *_task;
    CaptionletPack *_active;
    NSString *_message;
    double _progress;
    NSUInteger _generation;
}
- (instancetype)init {
    NSURL *base=[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [self initWithRoot:[[base URLByAppendingPathComponent:@"Captionlet" isDirectory:YES] URLByAppendingPathComponent:@"LanguagePacks" isDirectory:YES]];
}
- (instancetype)initWithRoot:(NSURL *)root {
    if ((self=[super init])) { _root=root; _message=@"Choose what to download. Nothing is installed automatically."; }
    return self;
}
- (CaptionletPack *)active { return _active; }
- (NSString *)message { return _message; }
- (double)progress { return _progress; }
- (NSURL *)modelURL:(CaptionletPack *)pack { return [_root URLByAppendingPathComponent:pack.modelName isDirectory:YES]; }
- (BOOL)regularFile:(NSURL *)path {
    struct stat s;
    return lstat(path.fileSystemRepresentation,&s)==0 && S_ISREG(s.st_mode) && s.st_size>0;
}
- (BOOL)hasPackFiles:(CaptionletPack *)pack {
    struct stat s;
    return lstat([self modelURL:pack].fileSystemRepresentation,&s)==0 && S_ISDIR(s.st_mode);
}
- (BOOL)isInstalled:(CaptionletPack *)pack {
    NSURL *model=[self modelURL:pack];
    if (![self hasPackFiles:pack]) return NO;
    return [self regularFile:[model URLByAppendingPathComponent:@"am/final.mdl"]] &&
           [self regularFile:[model URLByAppendingPathComponent:@"conf/model.conf"]] &&
           [self regularFile:[model URLByAppendingPathComponent:@".captionlet-install.json"]];
}
- (void)notify { if (_changed) _changed(); }
- (void)finish:(NSString *)message {
    [_session finishTasksAndInvalidate]; _session=nil; _task=nil; _active=nil; _progress=0;
    _message=message; [self notify];
}
- (void)download:(CaptionletPack *)pack {
    NSAssert(NSThread.isMainThread,@"Main thread only");
    if (_active || [self hasPackFiles:pack] || ![[CaptionletPack catalog] containsObject:pack]) return;
    if (!pack.downloadURL.isFileURL && ![pack.downloadURL.scheme isEqual:@"https"]) return;
    NSError *error=nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:_root withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&error]) {
        _message=error.localizedDescription; [self notify]; return;
    }
    struct stat s;
    if (lstat(_root.fileSystemRepresentation,&s)!=0 || !S_ISDIR(s.st_mode)) {
        _message=@"Language pack storage is not a regular directory."; [self notify]; return;
    }
    _generation++; _active=pack; _progress=0; _message=[NSString stringWithFormat:@"Downloading %@…",pack.title];
    NSURLSessionConfiguration *configuration=NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.HTTPCookieStorage=nil; configuration.URLCache=nil; configuration.timeoutIntervalForRequest=30; configuration.timeoutIntervalForResource=300;
    _session=[NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:NSOperationQueue.mainQueue];
    _task=[_session downloadTaskWithURL:pack.downloadURL]; [_task resume]; [self notify];
}
- (void)cancel {
    if (!_active) return;
    _generation++; [_task cancel]; [_session invalidateAndCancel];
    _session=nil;_task=nil;_active=nil;_progress=0;
    _message=@"Download canceled. No pack installed."; [self notify];
}
- (BOOL)remove:(CaptionletPack *)pack error:(NSError **)error {
    if (_active || ![[CaptionletPack catalog] containsObject:pack] || ![self hasPackFiles:pack]) return NO;
    BOOL ok=[NSFileManager.defaultManager removeItemAtURL:[self modelURL:pack] error:error];
    if (ok) { _message=[NSString stringWithFormat:@"%@ removed from disk.",pack.title]; [self notify]; }
    return ok;
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
    (void)response;
    BOOL valid=session==_session && task==_task && [request.URL.scheme isEqual:@"https"] &&
      [request.URL.host.lowercaseString isEqual:@"alphacephei.com"] && [request.URL.path isEqual:_active.downloadURL.path];
    completionHandler(valid?request:nil);
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)bytesWritten totalBytesWritten:(int64_t)written totalBytesExpectedToWrite:(int64_t)expected {
    (void)bytesWritten;
    if (session!=_session || task!=_task) return;
    if (written>100*1024*1024 || expected>100*1024*1024) { [task cancel]; [self finish:@"Unexpected download size. Pack rejected."]; return; }
    _progress=expected>0?fmin(1.0,(double)written/(double)expected):0;
    _message=[NSString stringWithFormat:@"Downloading %@: %.1f MB",_active.title,written/1000000.0]; [self notify];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (session==_session && task==_task && error) [self finish:[NSString stringWithFormat:@"Download failed: %@",error.localizedDescription]];
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)location {
    if (session!=_session || task!=_task) return;
    NSHTTPURLResponse *response=(NSHTTPURLResponse *)task.response;
    if (![response isKindOfClass:NSHTTPURLResponse.class] || response.statusCode!=200 ||
        ![response.URL.scheme isEqual:@"https"] || ![response.URL.host.lowercaseString isEqual:@"alphacephei.com"] ||
        ![response.URL.path isEqual:_active.downloadURL.path]) {
        [self finish:@"Unexpected model download response. Pack rejected."]; return;
    }
    NSError *error=nil;
    NSNumber *size=nil;
    [location getResourceValue:&size forKey:NSURLFileSizeKey error:&error];
    if (!size || size.unsignedLongLongValue>100*1024*1024 || size.unsignedLongLongValue<1024) { [self finish:@"Unexpected model download size."]; return; }
    NSURL *stage=[_root URLByAppendingPathComponent:[NSString stringWithFormat:@".staging-%@",NSUUID.UUID.UUIDString] isDirectory:YES];
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *archive=[stage URLByAppendingPathComponent:@"download.zip"];
    if (![fm createDirectoryAtURL:stage withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:&error] ||
        ![fm moveItemAtURL:location toURL:archive error:&error]) {
        [fm removeItemAtURL:stage error:nil]; [self finish:error.localizedDescription?:@"Cannot stage model."]; return;
    }
    CaptionletPack *pack=_active; NSUInteger generation=_generation;
    _message=@"Checking archive and installing…"; _progress=1; [self notify];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
        NSError *extractError=nil;
        BOOL ok=CaptionletExtractPack(archive,stage,pack.modelName,&extractError);
        NSURL *model=[stage URLByAppendingPathComponent:pack.modelName isDirectory:YES];
        if (ok && (![self regularFile:[model URLByAppendingPathComponent:@"am/final.mdl"]] ||
                   ![self regularFile:[model URLByAppendingPathComponent:@"conf/model.conf"]])) {
            ok=NO; extractError=[NSError errorWithDomain:@"CaptionletPack" code:2 userInfo:@{NSLocalizedDescriptionKey:@"Model files missing."}];
        }
        // HTTPS + ZIP CRC authenticate transport/format, not a publisher-signed model hash.
        // Store a locally computed SHA-256 receipt; upstream does not publish per-pack digests.
        NSData *bytes=ok?[NSData dataWithContentsOfURL:archive options:NSDataReadingMappedIfSafe error:&extractError]:nil;
        if (ok && !bytes) ok=NO;
        if (ok && bytes) {
            unsigned char hash[CC_SHA256_DIGEST_LENGTH]; CC_SHA256(bytes.bytes,(CC_LONG)bytes.length,hash);
            NSMutableString *hex=[NSMutableString string];
            for (NSUInteger i=0;i<sizeof(hash);i++) [hex appendFormat:@"%02x",hash[i]];
            NSData *receipt=[NSJSONSerialization dataWithJSONObject:@{@"source":pack.downloadURL.absoluteString,@"sha256":hex,@"format":@"Vosk",@"license":@"Apache-2.0"} options:0 error:&extractError];
            ok=receipt && [receipt writeToURL:[model URLByAppendingPathComponent:@".captionlet-install.json"] options:NSDataWritingWithoutOverwriting error:&extractError];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation!=self->_generation || self->_active!=pack) { [fm removeItemAtURL:stage error:nil]; return; }
            NSError *moveError=nil;
            BOOL installed=ok && [fm moveItemAtURL:model toURL:[self modelURL:pack] error:&moveError];
            [fm removeItemAtURL:stage error:nil];
            [self finish:installed?[NSString stringWithFormat:@"%@ installed locally.",pack.title]:(extractError.localizedDescription?:moveError.localizedDescription?:@"Pack installation failed.")];
        });
    });
}
@end
