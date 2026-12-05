//
//  AudioActivity.m
//  AOK-Workstation
//

#import "AudioActivity.h"
#import "AudioCapture.h"
#include <stdatomic.h>
#include <string.h>
#include "kernel/task.h"

NSString *const AudioActivityDidChangeNotification = @"AudioActivityDidChangeNotification";

static NSString *const kVolumeDefaultsKey = @"ISHGuestAudioVolume";
static NSString *const kMutedDefaultsKey = @"ISHGuestAudioMuted";
static NSString *const kRecordingAllowedDefaultsKey = @"ISHGuestAudioRecordingAllowed";

// What the audio threads read. The gain is a 16.16 fraction: 65536 plays as
// is, 0 is silence. The peaks are the largest sample magnitude (0...32768)
// since the applet last took them.
static _Atomic uint32_t g_gain = 65536;
static _Atomic uint32_t g_playback_peak = 0;
static _Atomic uint32_t g_capture_peak = 0;
static _Atomic bool g_recording_allowed = true;

static void peak_raise(_Atomic uint32_t *slot, uint32_t value) {
    uint32_t old = atomic_load_explicit(slot, memory_order_relaxed);
    while (value > old &&
           !atomic_compare_exchange_weak_explicit(slot, &old, value, memory_order_relaxed, memory_order_relaxed)) {
    }
}

static uint32_t peak_of(const int16_t *samples, size_t count) {
    uint32_t peak = 0;
    for (size_t i = 0; i < count; i++) {
        int32_t s = samples[i];
        uint32_t magnitude = (uint32_t) (s < 0 ? -s : s);
        if (magnitude > peak)
            peak = magnitude;
    }
    return peak;
}

void AudioActivityProcessPlayback(int16_t *samples, size_t count) {
    peak_raise(&g_playback_peak, peak_of(samples, count));
    uint32_t gain = atomic_load_explicit(&g_gain, memory_order_relaxed);
    if (gain >= 65536)
        return;
    if (gain == 0) {
        memset(samples, 0, count * sizeof(int16_t));
        return;
    }
    // 32768 * 65535 still fits an int32_t, either sign.
    for (size_t i = 0; i < count; i++)
        samples[i] = (int16_t) (((int32_t) samples[i] * (int32_t) gain) >> 16);
}

void AudioActivityNoteCapture(const void *bytes, size_t length) {
    peak_raise(&g_capture_peak, peak_of(bytes, length / sizeof(int16_t)));
}

@interface AudioActivityStream ()
@property (nonatomic, readwrite) NSString *device;
@property (nonatomic, readwrite) BOOL capture;
@property (nonatomic, readwrite) int pid;
@property (nonatomic, readwrite) NSString *command;
@property (nonatomic, readwrite) int sampleRate;
@property (nonatomic, readwrite) int channels;
@property (nonatomic, readwrite) NSDate *openedAt;
@end

@implementation AudioActivityStream
@end

@implementation AudioActivity {
    NSMutableArray<AudioActivityStream *> *_streams;
    float _volume;
    BOOL _muted;
}

+ (AudioActivity *)shared {
    static AudioActivity *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [AudioActivity new];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _streams = [NSMutableArray array];
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        id volume = [defaults objectForKey:kVolumeDefaultsKey];
        _volume = [volume isKindOfClass:NSNumber.class] ? MIN(MAX([volume floatValue], 0), 1) : 1;
        _muted = [defaults boolForKey:kMutedDefaultsKey];
        id allowed = [defaults objectForKey:kRecordingAllowedDefaultsKey];
        atomic_store(&g_recording_allowed, [allowed isKindOfClass:NSNumber.class] ? [allowed boolValue] : true);
        [self applyGain];
    }
    return self;
}

- (void)postChange {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:AudioActivityDidChangeNotification object:self];
    });
}

#pragma mark Streams

- (AudioActivityStream *)registerStreamForDevice:(NSString *)device
                                         capture:(BOOL)capture
                                      sampleRate:(int)sampleRate
                                        channels:(int)channels {
    AudioActivityStream *stream = [AudioActivityStream new];
    stream.device = device;
    stream.capture = capture;
    stream.sampleRate = sampleRate;
    stream.channels = channels;
    stream.openedAt = [NSDate date];
    stream.command = @"?";
    struct task *task = current;
    if (task != NULL) {
        // Called from the opener's own thread, so the task cannot go away
        // under us. comm is copied out whole; a rename racing this costs a
        // stale name, nothing worse.
        char comm[sizeof(task->comm) + 1] = {0};
        memcpy(comm, task->comm, sizeof(task->comm));
        stream.pid = (int) task->tgid;
        NSString *name = [NSString stringWithUTF8String:comm];
        if (name.length != 0)
            stream.command = name;
    }
    @synchronized (self) {
        [_streams addObject:stream];
    }
    [self postChange];
    return stream;
}

- (void)updateStream:(AudioActivityStream *)stream sampleRate:(int)sampleRate channels:(int)channels {
    if (stream == nil)
        return;
    @synchronized (self) {
        if (stream.sampleRate == sampleRate && stream.channels == channels)
            return;
        stream.sampleRate = sampleRate;
        stream.channels = channels;
    }
    [self postChange];
}

- (void)unregisterStream:(AudioActivityStream *)stream {
    if (stream == nil)
        return;
    BOOL removed = NO;
    @synchronized (self) {
        NSUInteger index = [_streams indexOfObjectIdenticalTo:stream];
        if (index != NSNotFound) {
            [_streams removeObjectAtIndex:index];
            removed = YES;
        }
    }
    if (removed)
        [self postChange];
}

- (NSArray<AudioActivityStream *> *)streams {
    @synchronized (self) {
        return [_streams copy];
    }
}

#pragma mark Volume

- (void)applyGain {
    float volume, scaled;
    BOOL muted;
    @synchronized (self) {
        volume = _volume;
        muted = _muted;
    }
    // Square the slider so its travel sounds even: half way is about -12 dB,
    // not -6 dB.
    scaled = muted ? 0 : volume * volume;
    atomic_store(&g_gain, (uint32_t) lroundf(scaled * 65536.0f));
}

- (float)volume {
    @synchronized (self) {
        return _volume;
    }
}

- (void)setVolume:(float)volume {
    volume = MIN(MAX(volume, 0), 1);
    @synchronized (self) {
        _volume = volume;
    }
    [NSUserDefaults.standardUserDefaults setFloat:volume forKey:kVolumeDefaultsKey];
    [self applyGain];
    [self postChange];
}

- (BOOL)muted {
    @synchronized (self) {
        return _muted;
    }
}

- (void)setMuted:(BOOL)muted {
    @synchronized (self) {
        _muted = muted;
    }
    [NSUserDefaults.standardUserDefaults setBool:muted forKey:kMutedDefaultsKey];
    [self applyGain];
    [self postChange];
}

#pragma mark Recording

- (BOOL)recordingAllowed {
    return atomic_load(&g_recording_allowed);
}

- (void)setRecordingAllowed:(BOOL)recordingAllowed {
    atomic_store(&g_recording_allowed, (bool) recordingAllowed);
    [NSUserDefaults.standardUserDefaults setBool:recordingAllowed forKey:kRecordingAllowedDefaultsKey];
    if (!recordingAllowed)
        [AudioCapture.sharedCapture revoke];
    [self postChange];
}

- (BOOL)recording {
    return [AudioCapture.sharedCapture isRunning];
}

- (void)stopRecording {
    [AudioCapture.sharedCapture revoke];
    [self postChange];
}

#pragma mark Levels

static float level_from_peak(uint32_t peak) {
    return MIN(peak / 32768.0f, 1.0f);
}

- (float)takePlaybackPeak {
    return level_from_peak(atomic_exchange(&g_playback_peak, 0));
}

- (float)takeCapturePeak {
    return level_from_peak(atomic_exchange(&g_capture_peak, 0));
}

@end
