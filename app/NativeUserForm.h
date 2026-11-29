//
//  NativeUserForm.h
//  AOK-Workstation
//
//  The form both native-account questions use: Create Your Account, at a
//  native root's first boot, and Settings' Add a User. They were alerts, and
//  an alert with a two-paragraph message and three text fields does not fit
//  above an iPhone's keyboard: UIKit scrolled the buttons, so the screen
//  showed Skip and hid Create. Here both buttons are in the navigation bar,
//  which the keyboard never covers, and the text scrolls under it.
//
//  The form has no words of its own. Its caller passes the title, message and
//  button titles, and gives the three fields their placeholders.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface ISHNativeUserForm : UITableViewController

// SUBMIT gets the fields' text when the right-hand button (or Return in the
// last field) is pressed. It returns nil when it is done, and the form goes;
// otherwise what to tell the user, which the form shows above the message,
// staying up with the fields as they were. FINISHED runs as the form goes:
// YES after a SUBMIT that returned nil, NO after the left-hand button.
- (instancetype)initWithTitle:(NSString *)title
                      message:(NSString *)message
                  cancelTitle:(NSString *)cancelTitle
                  submitTitle:(NSString *)submitTitle
                       submit:(NSString *_Nullable (^)(NSString *name, NSString *password, NSString *again))submit
                     finished:(void (^_Nullable)(BOOL submitted))finished;

// The name, password and password-again fields, in that order.
@property (nonatomic, readonly) NSArray<UITextField *> *textFields;

// As a sheet that only its buttons close: a swipe down would be an answer
// nobody gave, and Create Your Account remembers a Skip.
- (void)presentFromViewController:(UIViewController *)host;

// For the Workspace test hooks (WorkspaceTestHooks.m), which drove the alerts
// these replaced: the message as an alert would show it (the problem first),
// the two button titles, and a press of the button whose title starts with
// PREFIX. NO when there is no such button.
@property (nonatomic, readonly) NSString *displayedMessage;
@property (nonatomic, readonly) NSArray<NSString *> *buttonTitles;
- (BOOL)pressButtonWithTitlePrefix:(NSString *)prefix;

@end

NS_ASSUME_NONNULL_END
