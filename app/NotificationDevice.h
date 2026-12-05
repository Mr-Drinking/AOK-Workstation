//
//  NotificationDevice.h
//  AOK-Workstation
//
//  /dev/notification: write a JSON notification, iOS shows it.
//

#ifndef NotificationDevice_h
#define NotificationDevice_h

#include "fs/dev.h"

// The /dev/notification character device. Writing a JSON object to it posts a
// local notification through UNUserNotificationCenter. The device is write-only,
// like /dev/url: reads return nothing and poll says POLL_WRITE.
//
// This is a device rather than a command for the same reason /dev/url and
// /dev/clipboard are: it is "something only the host can do", it composes with
// redirection the way a shell expects, and it needs no binary in the guest
// filesystem.
extern struct dev_ops notification_dev;

// Install the UNUserNotificationCenter delegate that presents a notification
// while the app is in the foreground (banner + Notification Center entry + sound
// by default, or whatever the most recent "present" field asked for). Call once
// from the app delegate at launch; it is idempotent and also called lazily from
// the device's open().
void notification_install_delegate(void);

#ifdef __OBJC__
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// What became of a notification. A write returns before iOS answers when the
// permission prompt is up, so the outcome is filled in when the answer comes.
typedef NS_ENUM(NSInteger, AOKNotificationOutcome) {
    AOKNotificationOutcomePending,      // waiting for iOS
    AOKNotificationOutcomeDelivered,    // iOS took it: shown, or scheduled if it has a delay
    AOKNotificationOutcomeMuted,        // muted in the Notifications applet: recorded, not posted
    AOKNotificationOutcomeNotAllowed,   // notifications are not allowed
    AOKNotificationOutcomeFailed,       // iOS refused the request
};

// Posted on the main queue when the history or the mute switch changes.
extern NSString *const AOKNotificationHistoryDidChangeNotification;

@interface AOKNotificationRecord : NSObject
@property (nonatomic, readonly) NSDate *date;
@property (nonatomic, readonly) NSString *title;
@property (nonatomic, readonly) NSString *body;
// The guest program that wrote it; nil for one the app posted itself.
@property (nonatomic, readonly, nullable) NSString *command;
@property (nonatomic, readonly) int pid;
@property (nonatomic, readonly) NSTimeInterval delay;
@property (nonatomic, readonly) AOKNotificationOutcome outcome;
@end

// The notifications posted since launch, for the Notifications applet. Kept
// in memory only: they can hold whatever a script put in them.
@interface AOKNotificationHistory : NSObject
+ (AOKNotificationHistory *)shared;
@property (nonatomic, readonly) NSArray<AOKNotificationRecord *> *records;   // newest first, at most 200
// Muted, a write to /dev/notification still succeeds and is recorded, but
// nothing is shown. Kept across launches.
@property (nonatomic) BOOL muted;
- (void)clear;
@end

// Post a notification from the app itself (Notify When Done). It asks for
// permission the first time, as a write does, is not affected by Mute, and is
// recorded in the history.
void notification_post_from_app(NSString *title, NSString *body);

NS_ASSUME_NONNULL_END
#endif

#endif /* NotificationDevice_h */
