//
//  WorkspaceNotifications.h
//  AOK-Workstation
//
//  The Notifications applet: what guest programs have sent to
//  /dev/notification, a switch to mute them, and the app's permission. Also
//  Notify When Done, from a terminal window's menu.
//

#import <UIKit/UIKit.h>
#import "WorkspaceViewController.h"

NS_ASSUME_NONNULL_BEGIN

@class Terminal;

@interface WorkspaceNotificationsToolViewController : WorkspaceThemedToolViewController
@end

// Notify When Done: a notification when the command running in the
// foreground of `terminal` finishes -- or, if none is running, the next one.
// One notification, then the watch ends. `windowTitle` names the terminal in
// the notification.
BOOL ISHNotifyWhenDoneIsArmed(Terminal *terminal);
void ISHNotifyWhenDoneToggle(Terminal *terminal, NSString *windowTitle);

NS_ASSUME_NONNULL_END
