#import "VoskCaptionSession.h"
#include <dlfcn.h>
#include <math.h>

typedef void *(*ModelNew)(const char *);
typedef void (*ModelFree)(void *);
typedef void *(*RecognizerNew)(void *,float);
typedef void (*RecognizerFree)(void *);
typedef int (*RecognizerAccept)(void *,const short *,int);
typedef const char *(*RecognizerResult)(void *);
typedef void (*SetLogLevel)(int);

@implementation VoskCaptionSession {
    NSURL *_libraryURL;
    dispatch_queue_t _worker;
    dispatch_source_t _timer;
    void *_library;
    void *_model;
    void *_recognizer;
    ModelNew _modelNew;
    ModelFree _modelFree;
    RecognizerNew _recognizerNew;
    RecognizerFree _recognizerFree;
    RecognizerAccept _accept;
    RecognizerResult _result,_partial;
}
- (instancetype)initWithLibraryURL:(NSURL *)libraryURL {
    if ((self=[super init])) {
        _libraryURL=libraryURL; _worker=dispatch_queue_create("com.captionlet.vosk",DISPATCH_QUEUE_SERIAL);
    }
    return self;
}
- (NSError *)failure:(NSString *)message {
    return [NSError errorWithDomain:@"CaptionletVosk" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
}
- (void)prepareModel:(NSURL *)modelURL completion:(void (^)(NSError *))completion {
    dispatch_async(_worker, ^{
        NSError *error=nil;
        self->_library=dlopen(self->_libraryURL.fileSystemRepresentation,RTLD_NOW|RTLD_LOCAL);
        if (!self->_library) error=[self failure:@"Offline speech runtime unavailable. Rebuild or reinstall Captionlet."];
        if (!error) {
            self->_modelNew=(ModelNew)dlsym(self->_library,"vosk_model_new");
            self->_modelFree=(ModelFree)dlsym(self->_library,"vosk_model_free");
            self->_recognizerNew=(RecognizerNew)dlsym(self->_library,"vosk_recognizer_new");
            self->_recognizerFree=(RecognizerFree)dlsym(self->_library,"vosk_recognizer_free");
            self->_accept=(RecognizerAccept)dlsym(self->_library,"vosk_recognizer_accept_waveform_s");
            self->_result=(RecognizerResult)dlsym(self->_library,"vosk_recognizer_result");
            self->_partial=(RecognizerResult)dlsym(self->_library,"vosk_recognizer_partial_result");
            SetLogLevel setLogLevel=(SetLogLevel)dlsym(self->_library,"vosk_set_log_level");
            if (setLogLevel) setLogLevel(-1); // No transcription output in logs.
            if (!self->_modelNew || !self->_modelFree || !self->_recognizerNew || !self->_recognizerFree ||
                !self->_accept || !self->_result || !self->_partial) error=[self failure:@"Incompatible offline speech runtime."];
        }
        if (!error) {
            self->_model=self->_modelNew(modelURL.fileSystemRepresentation);
            if (!self->_model) error=[self failure:@"Could not load language pack. Delete and reinstall the pack."];
        }
        dispatch_async(dispatch_get_main_queue(),^{ completion(error); });
    });
}

- (BOOL)startWithRing:(AudioRing *)ring sampleRate:(double)sampleRate caption:(void (^)(NSString *,BOOL))caption failure:(void (^)(NSString *))failure {
    if (!ring || sampleRate<16000 || sampleRate>192000 || !isfinite(sampleRate)) return NO;
    __block BOOL ok=NO;
    dispatch_sync(_worker, ^{
        if (!self->_model || self->_timer) return;
        // Vosk/Kaldi resamples PCM from the declared input rate to the model's training rate.
        self->_recognizer=self->_recognizerNew(self->_model,(float)sampleRate);
        if (!self->_recognizer) return;
        dispatch_source_t timer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,self->_worker);
        self->_timer=timer;
        dispatch_source_set_timer(timer,dispatch_time(DISPATCH_TIME_NOW,0),100*NSEC_PER_MSEC,15*NSEC_PER_MSEC);
        __weak VoskCaptionSession *weakSelf=self;
        dispatch_source_set_event_handler(timer, ^{
            VoskCaptionSession *strongSelf=weakSelf;
            if (!strongSelf || !strongSelf->_recognizer) return;
            @autoreleasepool {
                float samples[8192];
                short pcm[8192];
                for (int i=0;i<4;i++) {
                    size_t count=AudioRingPop(ring,samples,8192);
                    if (!count) break;
                    for (size_t j=0;j<count;j++) {
                        float x=samples[j];
                        pcm[j]=isfinite(x)?(short)lrintf(fmaxf(-1.0f,fminf(1.0f,x))*32767.0f):0;
                    }
                    int status=strongSelf->_accept(strongSelf->_recognizer,pcm,(int)count);
                    memset_s(samples,sizeof(samples),0,sizeof(samples));
                    memset_s(pcm,sizeof(pcm),0,sizeof(pcm));
                    if (status<0) {
                        dispatch_source_cancel(timer);
                        dispatch_async(dispatch_get_main_queue(),^{ failure(@"Local pack recognition failed. Captions stopped."); });
                        return;
                    }
                    const char *json=status==1?strongSelf->_result(strongSelf->_recognizer):strongSelf->_partial(strongSelf->_recognizer);
                    if (!json) continue;
                    NSData *bytes=[NSData dataWithBytes:json length:strlen(json)];
                    NSDictionary *result=[NSJSONSerialization JSONObjectWithData:bytes options:0 error:NULL];
                    NSString *text=[result isKindOfClass:NSDictionary.class]?result[status==1?@"text":@"partial"]:nil;
                    BOOL isFinal=status==1;
                    if ([text isKindOfClass:NSString.class] && (text.length || isFinal))
                        dispatch_async(dispatch_get_main_queue(),^{ caption(text,isFinal); });
                }
            }
        });
        dispatch_resume(timer); ok=YES;
    });
    return ok;
}
- (void)stop {
    dispatch_sync(_worker, ^{
        if (self->_timer) { dispatch_source_cancel(self->_timer); self->_timer=nil; }
        if (self->_recognizer) { self->_recognizerFree(self->_recognizer); self->_recognizer=NULL; }
        if (self->_model) { self->_modelFree(self->_model); self->_model=NULL; }
        // All recognition work and model state have been released on the serial queue.
        if (self->_library) { dlclose(self->_library); self->_library=NULL; }
    });
}
@end
