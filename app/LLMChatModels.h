//
//  LLMChatModels.h
//  AOK-Workstation
//
//  The models a server lists, as Choose Model and /models show them: read
//  from a /models (or Gemini ListModels) response, then searched. Foundation
//  only, so it is tested on its own (tests/unit/llm_models_test.m).
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Keys of one entry. The name is the server's display name for the model,
// present only when it gives one that differs from the id.
extern NSString *const kISHLLMModelEntryID;   // NSString
extern NSString *const kISHLLMModelEntryName; // NSString, optional
extern NSString *const kISHLLMModelEntryFree; // NSNumber (BOOL)

// One entry per model in a parsed response, sorted by id. `gemini` reads
// Gemini's ListModels (models[].name, displayName; only those that can
// generate content) instead of the OpenAI shape (data[].id, name).
//
// "Free" is OpenRouter's, the only server known to say: an id ending in
// ":free", or a "pricing" whose every price is zero (its openrouter/free
// router). A price of -1 means "varies" there, so it is not free.
NSArray<NSDictionary<NSString *, id> *> *ISHLLMModelEntriesFromJSON(id _Nullable json, BOOL gemini);

// The entries matching a search. Every word of `text` must appear in the id
// or the name, ignoring case and accents; an empty `text` matches all.
// `freeOnly` keeps only the free ones.
NSArray<NSDictionary<NSString *, id> *> *ISHLLMFilterModelEntries(NSArray<NSDictionary<NSString *, id> *> *entries,
                                                                  NSString *_Nullable text, BOOL freeOnly);

// How many entries are free.
NSUInteger ISHLLMCountFreeModelEntries(NSArray<NSDictionary<NSString *, id> *> *entries);

// /models' argument: the word "free" (any case, anywhere) asks for the free
// models and is taken out; the rest is the search text.
NSString *ISHLLMModelSearchText(NSString *argument, BOOL *_Nullable freeOnly);

NS_ASSUME_NONNULL_END
