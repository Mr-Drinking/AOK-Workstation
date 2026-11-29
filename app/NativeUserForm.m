//
//  NativeUserForm.m
//  AOK-Workstation
//
//  See NativeUserForm.h.
//

#import "NativeUserForm.h"

enum {
    ISHNativeUserFormTextSection,   // the title, the problem if any, the message
    ISHNativeUserFormFieldSection,  // name, password, password again
    ISHNativeUserFormSectionCount,
};

@interface ISHNativeUserForm () <UITextFieldDelegate>
@end

@implementation ISHNativeUserForm {
    NSString *_heading;
    NSString *_message;
    NSString *_cancelTitle;
    NSString *_submitTitle;
    NSString *_Nullable (^_submit)(NSString *, NSString *, NSString *);
    void (^_finished)(BOOL);
    NSArray<UITextField *> *_fields;
    NSArray<UITableViewCell *> *_fieldCells; // one each, made once: a cell holds its field
    NSString *_problem;
    BOOL _finishing;
}

- (instancetype)initWithTitle:(NSString *)title
                      message:(NSString *)message
                  cancelTitle:(NSString *)cancelTitle
                  submitTitle:(NSString *)submitTitle
                       submit:(NSString *_Nullable (^)(NSString *, NSString *, NSString *))submit
                     finished:(void (^)(BOOL))finished {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self == nil)
        return nil;
    _heading = [title copy];
    _message = [message copy];
    _cancelTitle = [cancelTitle copy];
    _submitTitle = [submitTitle copy];
    _submit = [submit copy];
    _finished = [finished copy];
    // The title is a heading in the form, not in the bar: there it shares a
    // phone's width with both buttons, and in German or Russian it would be
    // cut to a few letters.
    self.title = title;
    self.navigationItem.titleView = [UIView new];

    NSMutableArray<UITextField *> *fields = [NSMutableArray array];
    NSMutableArray<UITableViewCell *> *cells = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        UITextField *field = [UITextField new];
        field.translatesAutoresizingMaskIntoConstraints = NO;
        field.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        field.adjustsFontForContentSizeCategory = YES;
        field.returnKeyType = i < 2 ? UIReturnKeyNext : UIReturnKeyDone;
        field.delegate = self;
        [fields addObject:field];

        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        [cell.contentView addSubview:field];
        UILayoutGuide *margins = cell.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [field.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
            [field.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
            [field.topAnchor constraintEqualToAnchor:margins.topAnchor],
            [field.bottomAnchor constraintEqualToAnchor:margins.bottomAnchor],
            [field.heightAnchor constraintGreaterThanOrEqualToConstant:30],
        ]];
        [cells addObject:cell];
    }
    _fields = fields;
    _fieldCells = cells;
    return self;
}

- (NSArray<UITextField *> *)textFields {
    return _fields;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:_cancelTitle style:UIBarButtonItemStylePlain
                                        target:self action:@selector(_cancel)];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:_submitTitle style:UIBarButtonItemStyleDone
                                        target:self action:@selector(_submit)];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
}

// As the alert did, the name field is ready for typing -- where there is
// room. On a phone the keyboard would scroll the heading and the start of the
// message out of sight before anyone read them, so there the field waits for
// a tap, and the form itself takes the first responder meanwhile: otherwise
// the terminal underneath keeps it, with its keyboard and its key row drawn
// over the form.
- (BOOL)_roomToTypeAtOnce {
    // The presenter's size classes, not the form's: a form sheet is compact
    // width even on a full-screen iPad.
    UIViewController *presenter = (self.navigationController ?: self).presentingViewController;
    UITraitCollection *traits = presenter != nil ? presenter.traitCollection : self.traitCollection;
    return traits.horizontalSizeClass == UIUserInterfaceSizeClassRegular &&
           traits.verticalSizeClass == UIUserInterfaceSizeClassRegular;
}

- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (!_finishing && ![self _anyFieldIsEditing] && ![self _roomToTypeAtOnce])
        [self becomeFirstResponder];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!_finishing && ![self _anyFieldIsEditing] && [self _roomToTypeAtOnce])
        [_fields.firstObject becomeFirstResponder];
}

- (BOOL)_anyFieldIsEditing {
    for (UITextField *field in _fields)
        if (field.isFirstResponder)
            return YES;
    return NO;
}

- (void)presentFromViewController:(UIViewController *)host {
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:self];
    navigation.modalPresentationStyle = UIModalPresentationFormSheet;
    navigation.modalInPresentation = YES;
    [host presentViewController:navigation animated:YES completion:nil];
}

#pragma mark - Buttons

- (void)_cancel {
    [self _finish:NO];
}

- (void)_submit {
    if (_finishing || _submit == nil)
        return;
    NSString *problem = _submit(_fields[0].text ?: @"", _fields[1].text ?: @"", _fields[2].text ?: @"");
    if (problem == nil) {
        [self _finish:YES];
        return;
    }
    _problem = [problem copy];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:ISHNativeUserFormTextSection]
                  withRowAnimation:UITableViewRowAnimationNone];
    [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:ISHNativeUserFormTextSection]
                          atScrollPosition:UITableViewScrollPositionTop animated:YES];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, _problem);
}

- (void)_finish:(BOOL)submitted {
    if (_finishing)
        return;
    _finishing = YES;
    [self.view endEditing:YES];
    // The answer is acted on before the form goes, not after its animation:
    // an app quit or killed in between would otherwise lose a Skip, and the
    // question would come back.
    void (^finished)(BOOL) = _finished;
    _finished = nil;
    if (finished)
        finished(submitted);
    UIViewController *presented = self.navigationController ?: self;
    [presented.presentingViewController dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Test hooks

- (NSString *)displayedMessage {
    return _problem.length != 0 ? [NSString stringWithFormat:@"%@\n\n%@", _problem, _message] : _message;
}

- (NSArray<NSString *> *)buttonTitles {
    return @[_cancelTitle, _submitTitle];
}

- (BOOL)pressButtonWithTitlePrefix:(NSString *)prefix {
    if ([_cancelTitle hasPrefix:prefix]) {
        [self _cancel];
        return YES;
    }
    if ([_submitTitle hasPrefix:prefix]) {
        [self _submit];
        return YES;
    }
    return NO;
}

#pragma mark - Return key

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    NSUInteger index = [_fields indexOfObject:textField];
    if (index != NSNotFound && index + 1 < _fields.count)
        [_fields[index + 1] becomeFirstResponder];
    else
        [self _submit];
    return NO;
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return ISHNativeUserFormSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == ISHNativeUserFormFieldSection)
        return (NSInteger) _fields.count;
    return _problem.length != 0 ? 3 : 2;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == ISHNativeUserFormFieldSection)
        return _fieldCells[(NSUInteger) indexPath.row];

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Text"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"Text"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.numberOfLines = 0;
        cell.textLabel.adjustsFontForContentSizeCategory = YES;
    }
    NSInteger row = indexPath.row;
    if (row == 0) {
        cell.textLabel.text = _heading;
        cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
        UIFontDescriptor *bold = [cell.textLabel.font.fontDescriptor fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitBold];
        if (bold != nil)
            cell.textLabel.font = [UIFont fontWithDescriptor:bold size:0];
        cell.textLabel.textColor = UIColor.labelColor;
        cell.accessibilityTraits = UIAccessibilityTraitHeader;
    } else if (row == 1 && _problem.length != 0) {
        cell.textLabel.text = _problem;
        cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        cell.textLabel.textColor = UIColor.systemRedColor;
        cell.accessibilityTraits = UIAccessibilityTraitStaticText;
    } else {
        cell.textLabel.text = _message;
        cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        cell.textLabel.textColor = UIColor.secondaryLabelColor;
        cell.accessibilityTraits = UIAccessibilityTraitStaticText;
    }
    return cell;
}

@end
