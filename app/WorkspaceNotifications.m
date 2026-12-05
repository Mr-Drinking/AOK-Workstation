//
//  WorkspaceNotifications.m
//  AOK-Workstation
//

#import "WorkspaceNotifications.h"
#import "NotificationDevice.h"
#import "Terminal.h"
#import "UIApplication+OpenURL.h"
#import <UserNotifications/UserNotifications.h>
#include <string.h>
#include "kernel/task.h"
#include "platform/platform.h"

#pragma mark - Notify When Done

// A watch on one terminal. It waits for a command to be in the foreground --
// the tty's foreground group is not the shell's -- and fires when the shell
// has the terminal back, or when the terminal's session ends.
@interface ISHDoneWatch : NSObject
@property (nonatomic, copy) NSString *windowTitle;
@property (nonatomic, copy, nullable) NSString *command;
@property (nonatomic, strong, nullable) NSDate *startedAt;
@property (nonatomic) BOOL knowsStart;      // startedAt is when the command started, not when it was noticed
@property (nonatomic) BOOL sawIdle;         // armed at the prompt, so the next command's start is seen
@end

@implementation ISHDoneWatch
@end

static NSMapTable<Terminal *, ISHDoneWatch *> *ISHDoneWatches(void) {
    static NSMapTable *watches;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        watches = [NSMapTable weakToStrongObjectsMapTable];
    });
    return watches;
}

static NSTimer *g_done_timer;

// The words of a shell command string, unquoted, up to the end of its first
// simple command. Native zsh hands a job its expanded words quoted ('sleep'
// '3'), so the quoting has to come off before a word is a name.
static NSArray<NSString *> *ISHShellWords(NSString *command) {
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    NSMutableString *word = nil;
    NSUInteger length = command.length;
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = [command characterAtIndex:i];
        if (c == ' ' || c == '\t' || c == '\n') {
            if (word != nil)
                [words addObject:word];
            word = nil;
            continue;
        }
        if (c == ';' || c == '&' || c == '|' || c == '<' || c == '>' || c == '(' || c == ')')
            break;
        if (word == nil)
            word = [NSMutableString string];
        if (c == '\'') {
            NSUInteger close = i + 1;
            while (close < length && [command characterAtIndex:close] != '\'')
                close++;
            [word appendString:[command substringWithRange:NSMakeRange(i + 1, MIN(close, length) - i - 1)]];
            i = close;
        } else if (c == '"') {
            for (i++; i < length && [command characterAtIndex:i] != '"'; i++) {
                unichar q = [command characterAtIndex:i];
                if (q == '\\' && i + 1 < length)
                    q = [command characterAtIndex:++i];
                [word appendFormat:@"%C", q];
            }
        } else if (c == '\\' && i + 1 < length) {
            [word appendFormat:@"%C", [command characterAtIndex:++i]];
        } else {
            [word appendFormat:@"%C", c];
        }
    }
    if (word != nil)
        [words addObject:word];
    return words;
}

// The name of the command a shell command string runs: its first word, past
// any VAR=value and the precommand modifiers that only change how it runs.
static NSString *_Nullable ISHCommandNameFromShellString(NSString *command) {
    static NSSet<NSString *> *modifiers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        modifiers = [NSSet setWithArray:@[@"builtin", @"command", @"exec", @"noglob", @"nocorrect", @"-"]];
    });
    NSCharacterSet *nameChars = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_"];
    for (NSString *word in ISHShellWords(command)) {
        NSRange equals = [word rangeOfString:@"="];
        if (equals.location != NSNotFound && equals.location != 0 &&
            [[word substringToIndex:equals.location] rangeOfCharacterFromSet:nameChars.invertedSet].location == NSNotFound)
            continue;
        if (word.length == 0 || [modifiers containsObject:word])
            continue;
        return word.lastPathComponent;
    }
    return nil;
}

// When a process group's leader started, from its start time in the guest's
// uptime ticks; nil once the leader has gone.
static NSDate *_Nullable ISHProcessGroupStartDate(int pgid) {
    if (pgid <= 0)
        return nil;
    struct task *task = pid_get_task_global_ref((dword_t) pgid);
    if (task == NULL)
        return nil;
    uint64_t started = task->start_time_ticks;
    task_ref_cnt_mod(task, -1);
    uint64_t now = get_uptime().uptime_ticks;
    if (started == 0 || started > now)
        return nil;
    return [NSDate dateWithTimeIntervalSinceNow:-(double) (now - started) / 100.0];
}

// What to call the command a process group is running. Its leader's name,
// except where that is the shell: a job of AOK's native zsh is a fresh
// "zsh -f -c -- <command>" (native mode has no fork to keep the image), and
// one that stays in zsh -- a builtin, or an applet run in process -- keeps
// that name, so the command is read from its -c string instead.
static NSString *_Nullable ISHCommandNameForProcessGroup(int pgid) {
    if (pgid <= 0)
        return nil;
    struct task *task = pid_get_task_global_ref((dword_t) pgid);
    if (task == NULL)
        return nil;
    char comm[sizeof(task->comm) + 1] = {0};
    NSData *cmdline = nil;
    lock(&task->general_lock, 0);
    memcpy(comm, task->comm, sizeof(task->comm));
    if (task->native_cmdline != NULL && task->native_cmdline_len != 0)
        cmdline = [NSData dataWithBytes:task->native_cmdline length:task->native_cmdline_len];
    unlock(&task->general_lock);
    task_ref_cnt_mod(task, -1);

    if (cmdline != nil) {
        // NUL-separated arguments, as /proc/<pid>/cmdline shows them.
        NSMutableArray<NSString *> *args = [NSMutableArray array];
        const char *bytes = cmdline.bytes;
        size_t length = cmdline.length, start = 0;
        for (size_t i = 0; i <= length; i++) {
            if (i < length && bytes[i] != '\0')
                continue;
            if (i > start) {
                NSString *arg = [[NSString alloc] initWithBytes:bytes + start length:i - start encoding:NSUTF8StringEncoding];
                [args addObject:arg ?: @""];
            } else {
                [args addObject:@""];
            }
            start = i + 1;
        }
        NSUInteger flag = [args indexOfObject:@"-c"];
        if (flag != NSNotFound) {
            NSUInteger next = flag + 1;
            if (next < args.count && [args[next] isEqualToString:@"--"])
                next++;
            NSString *name = next < args.count ? ISHCommandNameFromShellString(args[next]) : nil;
            if (name.length != 0)
                return name;
        }
        // Not a shell's -c: argv[0], which comm cuts at 15 characters.
        NSString *argv0 = args.firstObject.lastPathComponent;
        if ([argv0 hasPrefix:@"-"])
            argv0 = [argv0 substringFromIndex:1];
        if (argv0.length != 0)
            return argv0;
    }
    NSString *name = [NSString stringWithUTF8String:comm];
    return name.length != 0 ? name : nil;
}

// Whether the terminal's foreground is its shell rather than a command the
// shell started. The group is the session itself (a shell that leads its own
// session), or its leader is a child of the session leader: AOK's terminals
// start the shell under a login wrapper, so zsh is not the session leader and
// sits in a process group of its own.
static BOOL ISHForegroundIsShell(int session, int group) {
    if (group <= 0 || group == session)
        return YES;
    BOOL shell = NO;
    complex_lockt(&pids_lock, 0);
    struct task *leader = pid_get_task_global((dword_t) group);
    if (leader != NULL && leader->parent != NULL && (int) leader->parent->tgid == session)
        shell = YES;
    unlock(&pids_lock);
    return shell;
}

static NSString *ISHDoneDuration(NSTimeInterval seconds) {
    static NSDateComponentsFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [NSDateComponentsFormatter new];
        formatter.unitsStyle = NSDateComponentsFormatterUnitsStyleAbbreviated;
        formatter.allowedUnits = NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond;
        formatter.maximumUnitCount = 2;
    });
    // Down, not to the nearest: the end is noticed up to half a second late.
    return [formatter stringFromTimeInterval:MAX(floor(seconds), 1)] ?: @"";
}

static void ISHDoneWatchFire(ISHDoneWatch *watch) {
    NSString *title = watch.command ?: watch.windowTitle;
    NSString *body = watch.knowsStart
        ? [NSString stringWithFormat:NSLocalizedString(@"Finished in %1$@ after %2$@", @"Notify When Done notification: the terminal window, then how long the command ran"),
                                     watch.windowTitle, ISHDoneDuration(-watch.startedAt.timeIntervalSinceNow)]
        : [NSString stringWithFormat:NSLocalizedString(@"Finished in %@", @"Notify When Done notification: the terminal window"),
                                     watch.windowTitle];
    notification_post_from_app(title, body);
}

static void ISHDoneWatchTick(void) {
    NSMapTable<Terminal *, ISHDoneWatch *> *watches = ISHDoneWatches();
    for (Terminal *terminal in watches.keyEnumerator.allObjects) {
        ISHDoneWatch *watch = [watches objectForKey:terminal];
        int session = terminal.guestSessionId;
        int group = terminal.guestForegroundProcessGroup;
        if (session <= 0) {
            // The session is over, and with it whatever was running: a
            // Launcher command with no shell around it ends this way.
            ISHDoneWatchFire(watch);
            [watches removeObjectForKey:terminal];
            continue;
        }
        BOOL busy = !ISHForegroundIsShell(session, group);
        if (busy) {
            if (watch.startedAt == nil) {
                // From when its process started, which also gives a command
                // already running when the watch was armed its real length.
                NSDate *started = ISHProcessGroupStartDate(group);
                watch.startedAt = started ?: [NSDate date];
                watch.knowsStart = started != nil || watch.sawIdle;
            }
            if (watch.command == nil)
                watch.command = ISHCommandNameForProcessGroup(group);
        } else if (watch.startedAt != nil) {
            ISHDoneWatchFire(watch);
            [watches removeObjectForKey:terminal];
        } else {
            // Idle and armed: the next command is seen from its start.
            watch.sawIdle = YES;
        }
    }
    if (watches.count == 0) {
        [g_done_timer invalidate];
        g_done_timer = nil;
    }
}

BOOL ISHNotifyWhenDoneIsArmed(Terminal *terminal) {
    return [ISHDoneWatches() objectForKey:terminal] != nil;
}

void ISHNotifyWhenDoneToggle(Terminal *terminal, NSString *windowTitle) {
    NSMapTable<Terminal *, ISHDoneWatch *> *watches = ISHDoneWatches();
    if ([watches objectForKey:terminal] != nil) {
        [watches removeObjectForKey:terminal];
        return;
    }
    ISHDoneWatch *watch = [ISHDoneWatch new];
    watch.windowTitle = windowTitle.length != 0 ? windowTitle : NSLocalizedString(@"Terminal", @"Notify When Done: a terminal window with no title");
    [watches setObject:watch forKey:terminal];
    // See what is running now, so a command already going is the one watched.
    ISHDoneWatchTick();
    if (g_done_timer == nil && watches.count != 0) {
        g_done_timer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(__unused NSTimer *timer) {
            ISHDoneWatchTick();
        }];
    }
}

#pragma mark - The applet

typedef NS_ENUM(NSInteger, ISHNotificationsPermission) {
    ISHNotificationsPermissionUnknown,
    ISHNotificationsPermissionUndetermined,
    ISHNotificationsPermissionAllowed,
    ISHNotificationsPermissionDenied,
};

@interface WorkspaceNotificationsToolViewController () <WorkspaceTextScalable>
@end

@implementation WorkspaceNotificationsToolViewController {
    UIScrollView *_scrollView;
    UIStackView *_contentStack;
    UILabel *_permissionValue;
    UIButton *_openSettingsButton;
    UISwitch *_muteSwitch;
    UIButton *_clearButton;
    UIStackView *_historyStack;
    NSMutableArray<UILabel *> *_scaledLabels;
    NSDateFormatter *_timeFormatter;
    NSDateFormatter *_dateTimeFormatter;
    ISHNotificationsPermission _permission;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = NSLocalizedString(@"Notifications", @"Notifications tool title");
    _scaledLabels = [NSMutableArray array];
    _timeFormatter = [NSDateFormatter new];
    _timeFormatter.timeStyle = NSDateFormatterMediumStyle;
    _timeFormatter.dateStyle = NSDateFormatterNoStyle;
    _dateTimeFormatter = [NSDateFormatter new];
    _dateTimeFormatter.timeStyle = NSDateFormatterShortStyle;
    _dateTimeFormatter.dateStyle = NSDateFormatterShortStyle;

    _scrollView = [UIScrollView new];
    _scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _scrollView.alwaysBounceVertical = YES;
    [self.toolContentView addSubview:_scrollView];

    _contentStack = [UIStackView new];
    _contentStack.translatesAutoresizingMaskIntoConstraints = NO;
    _contentStack.axis = UILayoutConstraintAxisVertical;
    _contentStack.spacing = 8;
    [_scrollView addSubview:_contentStack];

    // The permission and the mute switch.
    _permissionValue = [self workspaceThemeSecondaryLabelWithTextStyle:UIFontTextStyleSubheadline monospaced:NO];
    _permissionValue.textAlignment = NSTextAlignmentRight;
    [_scaledLabels addObject:_permissionValue];
    _openSettingsButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_openSettingsButton setTitle:NSLocalizedString(@"Open Settings", @"Alert button that opens the iOS Settings app") forState:UIControlStateNormal];
    _openSettingsButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    _openSettingsButton.hidden = YES;
    [_openSettingsButton addTarget:self action:@selector(openSettingsTapped) forControlEvents:UIControlEventTouchUpInside];
    UIView *permissionRow = [self notificationsRowWithViews:@[[self notificationsRowTitle:NSLocalizedString(@"Permission", @"Notifications tool row: whether iOS lets the app show notifications")], _permissionValue, _openSettingsButton]];

    _muteSwitch = [UISwitch new];
    [_muteSwitch addTarget:self action:@selector(muteChanged) forControlEvents:UIControlEventValueChanged];
    UIView *muteRow = [self notificationsRowWithViews:@[[self notificationsRowTitle:NSLocalizedString(@"Mute", @"Notifications tool switch: list what programs send without showing it")], _muteSwitch]];
    UILabel *muteNote = [self workspaceThemeSecondaryLabelWithTextStyle:UIFontTextStyleFootnote monospaced:NO];
    muteNote.text = NSLocalizedString(@"Muted, what programs send is listed here but not shown.", @"Notifications tool: what the Mute switch does");
    muteNote.numberOfLines = 0;
    [_scaledLabels addObject:muteNote];

    [_contentStack addArrangedSubview:[self notificationsCardWithHeading:[self notificationsHeading:NSLocalizedString(@"Notifications", @"Notifications tool title")]
                                                                    rows:@[permissionRow, muteRow, muteNote]]];

    // The history, newest first, with Clear.
    _clearButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_clearButton setTitle:NSLocalizedString(@"Clear", @"Notifications tool button: empty the history") forState:UIControlStateNormal];
    _clearButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    [_clearButton addTarget:self action:@selector(clearTapped) forControlEvents:UIControlEventTouchUpInside];
    UILabel *historyHeading = [self notificationsHeading:NSLocalizedString(@"History", @"Notifications tool section heading")];
    [_clearButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *historyHeader = [[UIStackView alloc] initWithArrangedSubviews:@[historyHeading, _clearButton]];
    historyHeader.axis = UILayoutConstraintAxisHorizontal;
    historyHeader.alignment = UIStackViewAlignmentCenter;
    [historyHeading setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    _historyStack = [UIStackView new];
    _historyStack.axis = UILayoutConstraintAxisVertical;
    _historyStack.spacing = 10;
    [_contentStack addArrangedSubview:[self notificationsCardWithHeading:historyHeader rows:@[_historyStack]]];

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

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(historyChanged)
                                               name:AOKNotificationHistoryDidChangeNotification object:nil];
    // The permission can change in Settings while the app is away, and the
    // first post asks for it.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshPermission)
                                               name:UIApplicationDidBecomeActiveNotification object:nil];

    [self workspaceApplyTheme];
    [self historyChanged];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

#pragma mark Building

- (UILabel *)notificationsRowTitle:(NSString *)text {
    UILabel *label = [self workspaceThemePrimaryLabelWithTextStyle:UIFontTextStyleSubheadline monospaced:NO];
    label.text = text;
    label.numberOfLines = 0;
    [label setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [label setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_scaledLabels addObject:label];
    return label;
}

- (UIView *)notificationsRowWithViews:(NSArray<UIView *> *)views {
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:views];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.spacing = 10;
    row.alignment = UIStackViewAlignmentCenter;
    [row.heightAnchor constraintGreaterThanOrEqualToConstant:36].active = YES;
    return row;
}

- (UILabel *)notificationsHeading:(NSString *)title {
    UILabel *heading = [self workspaceThemeAccentLabelWithTextStyle:UIFontTextStyleFootnote monospaced:NO];
    heading.text = title.localizedUppercaseString;
    [_scaledLabels addObject:heading];
    return heading;
}

- (UIView *)notificationsCardWithHeading:(UIView *)heading rows:(NSArray<UIView *> *)rows {
    return [self workspaceRowsCardWithRows:[@[heading] arrayByAddingObjectsFromArray:rows]];
}

#pragma mark Refreshing

- (void)historyChanged {
    _muteSwitch.on = AOKNotificationHistory.shared.muted;
    [self rebuildHistory];
    [self refreshPermission];
}

- (void)refreshPermission {
    __weak typeof(self) weakSelf = self;
    [UNUserNotificationCenter.currentNotificationCenter getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
        ISHNotificationsPermission permission;
        switch (settings.authorizationStatus) {
            case UNAuthorizationStatusNotDetermined:
                permission = ISHNotificationsPermissionUndetermined;
                break;
            case UNAuthorizationStatusDenied:
                permission = ISHNotificationsPermissionDenied;
                break;
            default:
                permission = ISHNotificationsPermissionAllowed;
                break;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf showPermission:permission];
        });
    }];
}

- (void)showPermission:(ISHNotificationsPermission)permission {
    _permission = permission;
    switch (permission) {
        case ISHNotificationsPermissionAllowed:
            _permissionValue.text = NSLocalizedString(@"Allowed", @"Sound tool: iOS lets the app use the microphone");
            break;
        case ISHNotificationsPermissionDenied:
            _permissionValue.text = NSLocalizedString(@"Not allowed", @"Sound tool: iOS does not let the app use the microphone");
            break;
        case ISHNotificationsPermissionUndetermined:
            _permissionValue.text = NSLocalizedString(@"Not asked yet", @"Sound tool: the microphone permission prompt has not been shown");
            break;
        case ISHNotificationsPermissionUnknown:
            _permissionValue.text = nil;
            break;
    }
    _openSettingsButton.hidden = permission != ISHNotificationsPermissionDenied;
}

- (NSString *)outcomeTextForRecord:(AOKNotificationRecord *)record {
    switch (record.outcome) {
        case AOKNotificationOutcomePending:
            return NSLocalizedString(@"Waiting", @"Notifications tool: iOS has not yet said whether it will show this one");
        case AOKNotificationOutcomeDelivered:
            if (record.delay > 0)
                return [NSString stringWithFormat:NSLocalizedString(@"Scheduled for %@", @"Notifications tool: when a delayed notification will show"),
                                                  [_timeFormatter stringFromDate:[record.date dateByAddingTimeInterval:record.delay]]];
            return NSLocalizedString(@"Shown", @"Notifications tool: iOS showed this notification");
        case AOKNotificationOutcomeMuted:
            return NSLocalizedString(@"Muted", @"Notifications tool: not shown because Mute was on");
        case AOKNotificationOutcomeNotAllowed:
            return NSLocalizedString(@"Not allowed", @"Sound tool: iOS does not let the app use the microphone");
        case AOKNotificationOutcomeFailed:
            return NSLocalizedString(@"Failed", @"Notifications tool: iOS refused this notification");
    }
    return @"";
}

- (void)rebuildHistory {
    // The first theme and text-size passes come from [super viewDidLoad],
    // before the list and its date formatters exist.
    if (_historyStack == nil)
        return;
    for (UIView *view in _historyStack.arrangedSubviews) {
        [_historyStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    NSArray<AOKNotificationRecord *> *records = AOKNotificationHistory.shared.records;
    _clearButton.hidden = records.count == 0;
    if (records.count == 0) {
        UILabel *empty = [self workspaceThemeSecondaryLabelWithTextStyle:UIFontTextStyleSubheadline monospaced:NO];
        empty.text = NSLocalizedString(@"Nothing has been sent yet.", @"Notifications tool: the history is empty");
        empty.numberOfLines = 0;
        [self workspaceScaleLabel:empty];
        [_historyStack addArrangedSubview:empty];
        return;
    }
    NSCalendar *calendar = NSCalendar.currentCalendar;
    for (AOKNotificationRecord *record in records) {
        UILabel *title = [self workspaceThemePrimaryLabelWithTextStyle:UIFontTextStyleSubheadline monospaced:NO];
        title.text = record.title;
        title.numberOfLines = 0;
        [self workspaceScaleLabel:title];
        UILabel *body = [self workspaceThemeSecondaryLabelWithTextStyle:UIFontTextStyleSubheadline monospaced:NO];
        body.text = record.body;
        body.numberOfLines = 3;
        [self workspaceScaleLabel:body];

        NSString *source = record.command != nil
            ? (record.pid > 0 ? [NSString stringWithFormat:@"%@ (%d)", record.command, record.pid] : record.command)
            : @"AOK-Workstation";
        NSDateFormatter *formatter = [calendar isDateInToday:record.date] ? _timeFormatter : _dateTimeFormatter;
        UILabel *meta = [self workspaceThemeSecondaryLabelWithTextStyle:UIFontTextStyleFootnote monospaced:NO];
        meta.text = [@[source, [formatter stringFromDate:record.date] ?: @"", [self outcomeTextForRecord:record]]
                     componentsJoinedByString:@" · "];
        meta.numberOfLines = 0;
        [self workspaceScaleLabel:meta];
        if (record.outcome == AOKNotificationOutcomeNotAllowed || record.outcome == AOKNotificationOutcomeFailed)
            meta.textColor = UIColor.systemRedColor;

        UIImageView *icon = [self workspaceThemeAccentIconNamed:record.outcome == AOKNotificationOutcomeMuted ? @"bell.slash" : @"bell" pointSize:13];
        [icon.widthAnchor constraintEqualToConstant:20].active = YES;
        UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[title, body, meta]];
        text.axis = UILayoutConstraintAxisVertical;
        text.spacing = 1;
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[icon, text]];
        row.axis = UILayoutConstraintAxisHorizontal;
        row.spacing = 10;
        row.alignment = UIStackViewAlignmentTop;
        [_historyStack addArrangedSubview:row];
    }
}

#pragma mark Actions

- (void)muteChanged {
    AOKNotificationHistory.shared.muted = _muteSwitch.on;
}

- (void)clearTapped {
    [AOKNotificationHistory.shared clear];
}

- (void)openSettingsTapped {
    if (@available(iOS 16.0, *))
        [UIApplication openURL:UIApplicationOpenNotificationSettingsURLString];
    else
        [UIApplication openURL:UIApplicationOpenSettingsURLString];
}

#pragma mark Theme and text size

- (void)workspaceApplyTheme {
    [super workspaceApplyTheme];
    // The red of a failed entry is set when the list is built.
    [self rebuildHistory];
}

- (void)workspaceApplyTextScale {
    [super workspaceApplyTextScale];
    for (UILabel *label in _scaledLabels)
        [self workspaceScaleLabel:label];
    [self rebuildHistory];
}

@end
