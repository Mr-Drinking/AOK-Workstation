//
//  LLMChatCodeView.h
//  AOK-Workstation
//
//  The text of one fenced code block in an LLM chat: monospaced, unwrapped,
//  as large as its text, and drawn only where it can be seen.
//
//  It replaced a UILabel. A label paints all of its text into one surface, and
//  a long file with one wide line makes that surface hundreds of megabytes.
//  While a reply streamed in, the chat made a new label for every few
//  characters, faster than the old surfaces were freed: on 2026-12-01 macOS
//  killed the app at its 16 GB limit, and a fake server streaming 900 lines of
//  HTML took a simulator from 67 MB to 4.7 GB in 80 seconds.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface ISHLLMCodeTextView : UIView

// Shows `code`. Called again with text that has grown, it redraws only the
// tiles whose lines changed. The font must be monospaced.
- (void)setCode:(NSString *)code font:(UIFont *)font color:(UIColor *)color;

@end

NS_ASSUME_NONNULL_END
