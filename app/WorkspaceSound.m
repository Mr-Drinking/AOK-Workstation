//
//  WorkspaceSound.m
//  AOK-Workstation
//

#import "WorkspaceSound.h"
#import "AudioActivity.h"
#import "UIApplication+OpenURL.h"
#import <AVFoundation/AVFoundation.h>

// A level meter reads in decibels: -60 dBFS is empty, full scale is full.
static float ISHSoundMeterValue(float level) {
    if (level <= 0.001f)
        return 0;
    float db = 20.0f * log10f(level);
    return MIN(MAX((db + 60.0f) / 60.0f, 0.0f), 1.0f);
}

static NSString *ISHSoundDuration(NSTimeInterval seconds) {
    long total = (long) MAX(seconds, 0);
    if (total >= 3600)
        return [NSString stringWithFormat:@"%ld:%02ld:%02ld", total / 3600, total / 60 % 60, total % 60];
    return [NSString stringWithFormat:@"%ld:%02ld", total / 60, total % 60];
}

typedef NS_ENUM(NSInteger, ISHSoundMicPermission) {
    ISHSoundMicPermissionUndetermined,
    ISHSoundMicPermissionGranted,
    ISHSoundMicPermissionDenied,
};

static ISHSoundMicPermission ISHSoundCurrentMicPermission(void) {
    if (@available(iOS 17.0, *)) {
        switch (AVAudioApplication.sharedInstance.recordPermission) {
            case AVAudioApplicationRecordPermissionGranted:
                return ISHSoundMicPermissionGranted;
            case AVAudioApplicationRecordPermissionDenied:
                return ISHSoundMicPermissionDenied;
            default:
                return ISHSoundMicPermissionUndetermined;
        }
    }
    switch (AVAudioSession.sharedInstance.recordPermission) {
        case AVAudioSessionRecordPermissionGranted:
            return ISHSoundMicPermissionGranted;
        case AVAudioSessionRecordPermissionDenied:
            return ISHSoundMicPermissionDenied;
        default:
            return ISHSoundMicPermissionUndetermined;
    }
}

@interface WorkspaceSoundToolViewController () <WorkspaceTextScalable>
@end

@implementation WorkspaceSoundToolViewController {
    UIScrollView *_scrollView;
    UIStackView *_contentStack;
    UIImageView *_recordingIcon;
    UILabel *_recordingLabel;
    UIButton *_stopButton;
    UIProgressView *_inputMeter;
    UISwitch *_allowSwitch;
    UILabel *_permissionValue;
    UIButton *_openSettingsButton;
    UIProgressView *_outputMeter;
    UISlider *_volumeSlider;
    UILabel *_volumeValue;
    UISwitch *_muteSwitch;
    UIStackView *_streamStack;
    NSMutableArray<UILabel *> *_scaledLabels;
    NSArray<AudioActivityStream *> *_streams;
    NSMutableArray<UILabel *> *_streamDetailLabels;   // one per entry of _streams
    NSTimer *_timer;
    float _inputDisplay;
    float _outputDisplay;
    NSUInteger _ticks;
    BOOL _recording;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = NSLocalizedString(@"Sound", @"Sound tool title");
    _scaledLabels = [NSMutableArray array];
    _streamDetailLabels = [NSMutableArray array];

    _scrollView = [UIScrollView new];
    _scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _scrollView.alwaysBounceVertical = YES;
    [self.toolContentView addSubview:_scrollView];

    _contentStack = [UIStackView new];
    _contentStack.translatesAutoresizingMaskIntoConstraints = NO;
    _contentStack.axis = UILayoutConstraintAxisVertical;
    _contentStack.spacing = 8;
    [_scrollView addSubview:_contentStack];

    // Microphone: who is recording, Stop, the input level, the switch and the
    // app's own permission.
    _recordingIcon = [self workspaceThemeAccentIconNamed:@"mic" pointSize:14];
    [_recordingIcon.widthAnchor constraintEqualToConstant:20].active = YES;
    _recordingLabel = [UILabel new];
    _recordingLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    _recordingLabel.numberOfLines = 0;
    [_recordingLabel setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_scaledLabels addObject:_recordingLabel];
    _stopButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_stopButton setTitle:NSLocalizedString(@"Stop", @"Sound tool button: stop the recording") forState:UIControlStateNormal];
    _stopButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    _stopButton.tintColor = UIColor.systemRedColor;
    [_stopButton addTarget:self action:@selector(stopTapped) forControlEvents:UIControlEventTouchUpInside];
    [_stopButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIView *recordingRow = [self soundRowWithViews:@[_recordingIcon, _recordingLabel, _stopButton]];

    _inputMeter = [self workspaceThemeProgressView];
    UIView *inputRow = [self soundRowWithViews:@[[self soundRowTitle:NSLocalizedString(@"Input", @"Sound tool: the microphone level meter") hugging:YES], _inputMeter]];

    _allowSwitch = [UISwitch new];
    [_allowSwitch addTarget:self action:@selector(allowChanged) forControlEvents:UIControlEventValueChanged];
    UIView *allowRow = [self soundRowWithViews:@[[self soundRowTitle:NSLocalizedString(@"Allow recording", @"Sound tool switch: whether guest programs may use the microphone") hugging:NO], _allowSwitch]];

    _permissionValue = [self workspaceThemeSecondaryLabelWithTextStyle:UIFontTextStyleSubheadline monospaced:NO];
    _permissionValue.textAlignment = NSTextAlignmentRight;
    [_scaledLabels addObject:_permissionValue];
    _openSettingsButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_openSettingsButton setTitle:NSLocalizedString(@"Open Settings", @"Alert button that opens the iOS Settings app") forState:UIControlStateNormal];
    _openSettingsButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    [_openSettingsButton addTarget:self action:@selector(openSettingsTapped) forControlEvents:UIControlEventTouchUpInside];
    UIView *permissionRow = [self soundRowWithViews:@[[self soundRowTitle:NSLocalizedString(@"Microphone access", @"Sound tool row: whether iOS lets the app use the microphone") hugging:NO], _permissionValue, _openSettingsButton]];

    [_contentStack addArrangedSubview:[self soundCardWithTitle:NSLocalizedString(@"Microphone", @"Sound tool section heading")
                                                          rows:@[recordingRow, inputRow, allowRow, permissionRow]]];

    // Playback: the output level, volume and mute.
    _outputMeter = [self workspaceThemeProgressView];
    UIView *outputRow = [self soundRowWithViews:@[[self soundRowTitle:NSLocalizedString(@"Output", @"Sound tool: the playback level meter") hugging:YES], _outputMeter]];

    _volumeSlider = [UISlider new];
    _volumeSlider.minimumValue = 0;
    _volumeSlider.maximumValue = 1;
    [_volumeSlider addTarget:self action:@selector(volumeChanged) forControlEvents:UIControlEventValueChanged];
    [_volumeSlider setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    _volumeValue = [self workspaceThemeSecondaryLabelWithTextStyle:UIFontTextStyleSubheadline monospaced:YES];
    _volumeValue.textAlignment = NSTextAlignmentRight;
    [_volumeValue.widthAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [_volumeValue setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_scaledLabels addObject:_volumeValue];
    UIView *volumeRow = [self soundRowWithViews:@[[self soundRowTitle:NSLocalizedString(@"Volume", @"accessibility label for Music button") hugging:YES], _volumeSlider, _volumeValue]];

    _muteSwitch = [UISwitch new];
    [_muteSwitch addTarget:self action:@selector(muteChanged) forControlEvents:UIControlEventValueChanged];
    UIView *muteRow = [self soundRowWithViews:@[[self soundRowTitle:NSLocalizedString(@"Mute", @"Sound tool switch: silence everything guest programs play") hugging:NO], _muteSwitch]];

    [_contentStack addArrangedSubview:[self soundCardWithTitle:NSLocalizedString(@"Playback", @"Sound tool section heading")
                                                          rows:@[outputRow, volumeRow, muteRow]]];

    // The programs with a sound device open.
    _streamStack = [UIStackView new];
    _streamStack.axis = UILayoutConstraintAxisVertical;
    _streamStack.spacing = 8;
    [_contentStack addArrangedSubview:[self soundCardWithTitle:NSLocalizedString(@"Programs using sound", @"Sound tool section heading")
                                                          rows:@[_streamStack]]];

    [NSLayoutConstraint activateConstraints:@[
        [_scrollView.topAnchor constraintEqualToAnchor:self.toolContentView.topAnchor],
        [_scrollView.leadingAnchor constraintEqualToAnchor:self.toolContentView.leadingAnchor],
        [_scrollView.trailingAnchor constraintEqualToAnchor:self.toolContentView.trailingAnchor],
        [_scrollView.bottomAnchor constraintEqualToAnchor:self.toolContentView.bottomAnchor],
        [_contentStack.topAnchor constraintEqualToAnchor:_scrollView.contentLayoutGuide.topAnchor constant:6],
        [_contentStack.leadingAnchor constraintEqualToAnchor:_scrollView.frameLayoutGuide.leadingAnchor constant:6],
        [_contentStack.trailingAnchor constraintEqualToAnchor:_scrollView.frameLayoutGuide.trailingAnchor constant:-6],
        [_contentStack.bottomAnchor constraintEqualToAnchor:_scrollView.contentLayoutGuide.bottomAnchor constant:-6],
        [_contentStack.widthAnchor constraintEqualToAnchor:_scrollView.frameLayoutGuide.widthAnchor constant:-12],
    ]];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(activityChanged)
                                               name:AudioActivityDidChangeNotification object:nil];
    // The microphone permission can change in Settings while the app is away.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshRecording)
                                               name:UIApplicationDidBecomeActiveNotification object:nil];
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(__unused NSTimer *timer) {
        [weakSelf tick];
    }];

    [self workspaceApplyTheme];
    [self activityChanged];
}

- (void)dealloc {
    [_timer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

#pragma mark Building

- (UILabel *)soundRowTitle:(NSString *)text hugging:(BOOL)hugging {
    UILabel *label = [self workspaceThemePrimaryLabelWithTextStyle:UIFontTextStyleSubheadline monospaced:NO];
    label.text = text;
    label.numberOfLines = 0;
    UILayoutPriority priority = hugging ? UILayoutPriorityRequired : UILayoutPriorityDefaultLow;
    [label setContentHuggingPriority:priority forAxis:UILayoutConstraintAxisHorizontal];
    [label setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_scaledLabels addObject:label];
    return label;
}

- (UIView *)soundRowWithViews:(NSArray<UIView *> *)views {
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:views];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.spacing = 10;
    row.alignment = UIStackViewAlignmentCenter;
    [row.heightAnchor constraintGreaterThanOrEqualToConstant:36].active = YES;
    return row;
}

- (UIView *)soundCardWithTitle:(NSString *)title rows:(NSArray<UIView *> *)rows {
    UILabel *heading = [self workspaceThemeAccentLabelWithTextStyle:UIFontTextStyleFootnote monospaced:NO];
    heading.text = title.localizedUppercaseString;
    [_scaledLabels addObject:heading];
    return [self workspaceRowsCardWithRows:[@[heading] arrayByAddingObjectsFromArray:rows]];
}

#pragma mark Refreshing

- (void)activityChanged {
    AudioActivity *activity = AudioActivity.shared;
    _allowSwitch.on = activity.recordingAllowed;
    _muteSwitch.on = activity.muted;
    if (!_volumeSlider.isTracking)
        _volumeSlider.value = activity.volume;
    _volumeValue.text = [NSString stringWithFormat:@"%ld%%", lroundf(activity.volume * 100)];
    _volumeSlider.enabled = !activity.muted;
    [self rebuildStreams];
    [self refreshRecording];
}

- (void)refreshRecording {
    AudioActivity *activity = AudioActivity.shared;
    _recording = activity.recording;
    NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
    for (AudioActivityStream *stream in _streams) {
        if (stream.capture)
            [names addObject:stream.command];
    }
    if (_recording) {
        _recordingLabel.text = names.count != 0
            ? [NSString stringWithFormat:NSLocalizedString(@"%@ is recording", @"Sound tool: the programs using the microphone"),
                                         [names.array componentsJoinedByString:@", "]]
            : NSLocalizedString(@"Recording", @"Sound tool: the microphone is on");
        _recordingLabel.textColor = UIColor.systemRedColor;
        _recordingIcon.image = [UIImage systemImageNamed:@"mic.fill"];
        _recordingIcon.tintColor = UIColor.systemRedColor;
    } else {
        _recordingLabel.text = NSLocalizedString(@"Not recording", @"Sound tool: the microphone is off");
        _recordingLabel.textColor = self.workspaceTheme[@"secondary"];
        _recordingIcon.image = [UIImage systemImageNamed:activity.recordingAllowed ? @"mic" : @"mic.slash"];
        _recordingIcon.tintColor = self.workspaceTheme[@"accent"];
    }
    _stopButton.hidden = !_recording;

    switch (ISHSoundCurrentMicPermission()) {
        case ISHSoundMicPermissionGranted:
            _permissionValue.text = NSLocalizedString(@"Allowed", @"Sound tool: iOS lets the app use the microphone");
            _openSettingsButton.hidden = YES;
            break;
        case ISHSoundMicPermissionDenied:
            _permissionValue.text = NSLocalizedString(@"Not allowed", @"Sound tool: iOS does not let the app use the microphone");
            _openSettingsButton.hidden = NO;
            break;
        case ISHSoundMicPermissionUndetermined:
            _permissionValue.text = NSLocalizedString(@"Not asked yet", @"Sound tool: the microphone permission prompt has not been shown");
            _openSettingsButton.hidden = YES;
            break;
    }
}

- (NSString *)detailForStream:(AudioActivityStream *)stream {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    [parts addObject:stream.capture ? NSLocalizedString(@"Input", @"Sound tool: the microphone level meter")
                                    : NSLocalizedString(@"Output", @"Sound tool: the playback level meter")];
    [parts addObject:stream.device];
    if (stream.sampleRate > 0) {
        NSString *layout = stream.channels == 1 ? NSLocalizedString(@"mono", @"Sound tool: one audio channel")
                                                : NSLocalizedString(@"stereo", @"Sound tool: two audio channels");
        [parts addObject:[NSString stringWithFormat:@"%d Hz %@", stream.sampleRate, layout]];
    }
    [parts addObject:ISHSoundDuration(-stream.openedAt.timeIntervalSinceNow)];
    return [parts componentsJoinedByString:@" · "];
}

- (void)rebuildStreams {
    _streams = AudioActivity.shared.streams;
    for (UIView *view in _streamStack.arrangedSubviews) {
        [_streamStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    [_streamDetailLabels removeAllObjects];

    if (_streams.count == 0) {
        UILabel *empty = [self workspaceThemeSecondaryLabelWithTextStyle:UIFontTextStyleSubheadline monospaced:NO];
        empty.text = NSLocalizedString(@"No program is using sound.", @"Sound tool: the program list is empty");
        empty.numberOfLines = 0;
        [self workspaceScaleLabel:empty];
        [_streamStack addArrangedSubview:empty];
        return;
    }
    for (AudioActivityStream *stream in _streams) {
        UIImageView *icon = [self workspaceThemeAccentIconNamed:stream.capture ? @"mic" : @"speaker.wave.2" pointSize:13];
        [icon.widthAnchor constraintEqualToConstant:20].active = YES;
        UILabel *name = [self workspaceThemePrimaryLabelWithTextStyle:UIFontTextStyleSubheadline monospaced:NO];
        name.text = stream.pid > 0 ? [NSString stringWithFormat:@"%@ (%d)", stream.command, stream.pid] : stream.command;
        [self workspaceScaleLabel:name];
        UILabel *detail = [self workspaceThemeSecondaryLabelWithTextStyle:UIFontTextStyleFootnote monospaced:NO];
        detail.text = [self detailForStream:stream];
        detail.numberOfLines = 0;
        [self workspaceScaleLabel:detail];
        [_streamDetailLabels addObject:detail];
        UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[name, detail]];
        text.axis = UILayoutConstraintAxisVertical;
        text.spacing = 1;
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[icon, text]];
        row.axis = UILayoutConstraintAxisHorizontal;
        row.spacing = 10;
        row.alignment = UIStackViewAlignmentCenter;
        [_streamStack addArrangedSubview:row];
    }
}

- (void)tick {
    if (self.view.window == nil)
        return;
    AudioActivity *activity = AudioActivity.shared;
    // Rise at once, fall over about half a second.
    _inputDisplay = MAX(ISHSoundMeterValue([activity takeCapturePeak]), _inputDisplay * 0.8f);
    _outputDisplay = MAX(ISHSoundMeterValue([activity takePlaybackPeak]), _outputDisplay * 0.8f);
    // A progress view draws a sliver for any value above zero.
    if (_inputDisplay < 0.01f)
        _inputDisplay = 0;
    if (_outputDisplay < 0.01f)
        _outputDisplay = 0;
    _inputMeter.progress = _inputDisplay;
    _outputMeter.progress = _outputDisplay;

    _ticks++;
    if (_ticks % 5 == 0 && activity.recording != _recording)
        [self refreshRecording];
    if (_ticks % 10 == 0) {
        for (NSUInteger i = 0; i < _streamDetailLabels.count && i < _streams.count; i++)
            _streamDetailLabels[i].text = [self detailForStream:_streams[i]];
    }
}

#pragma mark Actions

- (void)stopTapped {
    [AudioActivity.shared stopRecording];
    [self refreshRecording];
}

- (void)allowChanged {
    AudioActivity.shared.recordingAllowed = _allowSwitch.on;
}

- (void)volumeChanged {
    AudioActivity.shared.volume = _volumeSlider.value;
}

- (void)muteChanged {
    AudioActivity.shared.muted = _muteSwitch.on;
}

- (void)openSettingsTapped {
    [UIApplication openURL:UIApplicationOpenSettingsURLString];
}

#pragma mark Theme and text size

- (void)workspaceApplyTheme {
    [super workspaceApplyTheme];
    [self refreshRecording];
}

- (void)workspaceApplyTextScale {
    [super workspaceApplyTextScale];
    for (UILabel *label in _scaledLabels)
        [self workspaceScaleLabel:label];
    // The program list is rebuilt at the current scale.
    [self rebuildStreams];
}

@end
