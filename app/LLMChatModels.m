//
//  LLMChatModels.m
//  AOK-Workstation
//
//  See LLMChatModels.h.
//

#import "LLMChatModels.h"

NSString *const kISHLLMModelEntryID = @"id";
NSString *const kISHLLMModelEntryName = @"name";
NSString *const kISHLLMModelEntryFree = @"free";

static BOOL ISHLLMPriceIsZero(id value) {
    if ([value isKindOfClass:NSNumber.class])
        return [value doubleValue] == 0;
    if (![value isKindOfClass:NSString.class])
        return NO;
    // OpenRouter writes prices as decimal strings. Anything else, an empty
    // string included, is not a zero price.
    NSScanner *scanner = [NSScanner scannerWithString:value];
    double price = 1;
    return [scanner scanDouble:&price] && scanner.isAtEnd && price == 0;
}

static BOOL ISHLLMPricingIsFree(id pricing) {
    if (![pricing isKindOfClass:NSDictionary.class] || [pricing count] == 0)
        return NO;
    for (id value in [pricing allValues]) {
        if (!ISHLLMPriceIsZero(value))
            return NO;
    }
    return YES;
}

static NSString *ISHLLMNonEmptyString(id value) {
    return [value isKindOfClass:NSString.class] && [value length] > 0 ? value : nil;
}

NSArray<NSDictionary<NSString *, id> *> *ISHLLMModelEntriesFromJSON(id json, BOOL gemini) {
    if (![json isKindOfClass:NSDictionary.class])
        return @[];
    NSArray *models = gemini ? json[@"models"] : json[@"data"];
    if (![models isKindOfClass:NSArray.class])
        return @[];
    NSMutableArray<NSDictionary<NSString *, id> *> *entries = [NSMutableArray array];
    for (id model in models) {
        if (![model isKindOfClass:NSDictionary.class])
            continue;
        NSString *identifier, *name;
        BOOL free = NO;
        if (gemini) {
            NSArray *methods = model[@"supportedGenerationMethods"];
            if ([methods isKindOfClass:NSArray.class] && ![methods containsObject:@"generateContent"])
                continue;
            identifier = ISHLLMNonEmptyString(model[@"name"]);
            if ([identifier hasPrefix:@"models/"])
                identifier = [identifier substringFromIndex:@"models/".length];
            name = ISHLLMNonEmptyString(model[@"displayName"]);
        } else {
            identifier = ISHLLMNonEmptyString(model[@"id"]);
            name = ISHLLMNonEmptyString(model[@"name"]);
            free = [identifier hasSuffix:@":free"] || ISHLLMPricingIsFree(model[@"pricing"]);
        }
        if (identifier.length == 0)
            continue;
        NSMutableDictionary<NSString *, id> *entry = [NSMutableDictionary dictionary];
        entry[kISHLLMModelEntryID] = identifier;
        entry[kISHLLMModelEntryFree] = @(free);
        if (name != nil && ![name isEqualToString:identifier])
            entry[kISHLLMModelEntryName] = name;
        [entries addObject:entry];
    }
    [entries sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[kISHLLMModelEntryID] localizedCaseInsensitiveCompare:b[kISHLLMModelEntryID]];
    }];
    return entries;
}

static NSArray<NSString *> *ISHLLMSearchWords(NSString *text) {
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    for (NSString *word in [text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
        if (word.length > 0)
            [words addObject:word];
    }
    return words;
}

NSArray<NSDictionary<NSString *, id> *> *ISHLLMFilterModelEntries(NSArray<NSDictionary<NSString *, id> *> *entries,
                                                                  NSString *text, BOOL freeOnly) {
    NSArray<NSString *> *words = ISHLLMSearchWords(text ?: @"");
    if (words.count == 0 && !freeOnly)
        return entries;
    NSStringCompareOptions options = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
    NSMutableArray<NSDictionary<NSString *, id> *> *matches = [NSMutableArray array];
    for (NSDictionary<NSString *, id> *entry in entries) {
        if (freeOnly && ![entry[kISHLLMModelEntryFree] boolValue])
            continue;
        NSString *identifier = entry[kISHLLMModelEntryID] ?: @"";
        NSString *name = entry[kISHLLMModelEntryName] ?: @"";
        BOOL all = YES;
        for (NSString *word in words) {
            if ([identifier rangeOfString:word options:options].location == NSNotFound &&
                [name rangeOfString:word options:options].location == NSNotFound) {
                all = NO;
                break;
            }
        }
        if (all)
            [matches addObject:entry];
    }
    return matches;
}

NSUInteger ISHLLMCountFreeModelEntries(NSArray<NSDictionary<NSString *, id> *> *entries) {
    NSUInteger count = 0;
    for (NSDictionary<NSString *, id> *entry in entries) {
        if ([entry[kISHLLMModelEntryFree] boolValue])
            count++;
    }
    return count;
}

NSString *ISHLLMModelSearchText(NSString *argument, BOOL *freeOnly) {
    BOOL free = NO;
    NSMutableArray<NSString *> *rest = [NSMutableArray array];
    for (NSString *word in ISHLLMSearchWords(argument ?: @"")) {
        if ([word caseInsensitiveCompare:@"free"] == NSOrderedSame)
            free = YES;
        else
            [rest addObject:word];
    }
    if (freeOnly != NULL)
        *freeOnly = free;
    return [rest componentsJoinedByString:@" "];
}
