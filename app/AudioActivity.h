//
//  AudioActivity.h
//  AOK-Workstation
//
//  What the guest is doing with sound, and the controls the Sound applet puts
//  over it: which programs have an audio device open, how loud the guest is
//  playing and recording, a volume and mute for everything the guest plays,
//  whether the guest may record at all, and a way to stop a recording.
//

#import <Foundation/Foundation.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

// Posted on the main queue when a stream opens, closes or changes its format,
// when recording starts or stops, and when a setting below changes.
extern NSString *const AudioActivityDidChangeNotification;

// One open audio device: /dev/dsp, /dev/mic, or an ALSA PCM. The program is
// the one that opened it.
@interface AudioActivityStream : NSObject
@property (nonatomic, readonly) NSString *device;
@property (nonatomic, readonly) BOOL capture;
@property (nonatomic, readonly) int pid;
@property (nonatomic, readonly) NSString *command;
@property (nonatomic, readonly) int sampleRate;   // 0 until the program sets one
@property (nonatomic, readonly) int channels;     // 0 until the program sets one
@property (nonatomic, readonly) NSDate *openedAt;
@end

@interface AudioActivity : NSObject

+ (AudioActivity *)shared;

// For the device front-ends. Register from the opener's thread, in open():
// the stream records the calling task as its program.
- (AudioActivityStream *)registerStreamForDevice:(NSString *)device
                                         capture:(BOOL)capture
                                      sampleRate:(int)sampleRate
                                        channels:(int)channels;
- (void)updateStream:(nullable AudioActivityStream *)stream sampleRate:(int)sampleRate channels:(int)channels;
- (void)unregisterStream:(nullable AudioActivityStream *)stream;

// Open streams, oldest first.
@property (nonatomic, readonly) NSArray<AudioActivityStream *> *streams;

// Volume of everything the guest plays, 0...1, and mute. Both persist.
@property (nonatomic) float volume;
@property (nonatomic) BOOL muted;

// When NO, opening /dev/mic or the ALSA capture device fails with EACCES and
// so does starting a capture. Persists. Turning it off stops a recording
// already running.
@property (nonatomic) BOOL recordingAllowed;

// Whether the microphone is running for the guest now.
@property (nonatomic, readonly) BOOL recording;
// Stop the running recording. The programs reading it get an I/O error, and
// the microphone stays off until all of them have closed it.
- (void)stopRecording;

// Peak levels, 0...1, since the last call. The playback level is measured
// before volume and mute, so a muted program still shows that it is playing.
- (float)takePlaybackPeak;
- (float)takeCapturePeak;

@end

// Called from the audio queue threads: no locks, no allocation.
// Measures the buffer, then applies volume and mute in place.
void AudioActivityProcessPlayback(int16_t *samples, size_t count);
// Measures a block of captured S16LE samples.
void AudioActivityNoteCapture(const void *bytes, size_t length);

NS_ASSUME_NONNULL_END
