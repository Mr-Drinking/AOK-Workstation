// Host unit test for the LLM Chat's model list (app/LLMChatModels.m): what
// Choose Model and /models read from a server's /models response, which ones
// count as free, and the search over them.
//
// Built by meson on macOS (`meson test -C build llm_models`), or alone:
//   clang -fobjc-arc -framework Foundation -Iapp app/LLMChatModels.m \
//         tests/unit/llm_models_test.m -o /tmp/t && /tmp/t

#import <Foundation/Foundation.h>
#import "LLMChatModels.h"

static int failures = 0;

#define CHECK(cond, ...) do { \
    if (!(cond)) { failures++; fprintf(stderr, "FAIL %s:%d: ", __FILE__, __LINE__); fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); } \
} while (0)

static id json(NSString *text) {
    return [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
}

static NSString *ids(NSArray<NSDictionary<NSString *, id> *> *entries) {
    return [[entries valueForKey:kISHLLMModelEntryID] componentsJoinedByString:@","];
}

static NSDictionary<NSString *, id> *entryWithID(NSArray<NSDictionary<NSString *, id> *> *entries, NSString *identifier) {
    for (NSDictionary<NSString *, id> *entry in entries) {
        if ([entry[kISHLLMModelEntryID] isEqualToString:identifier])
            return entry;
    }
    return nil;
}

static BOOL isFree(NSArray<NSDictionary<NSString *, id> *> *entries, NSString *identifier) {
    return [entryWithID(entries, identifier)[kISHLLMModelEntryFree] boolValue];
}

// Shaped like OpenRouter's /api/v1/models, cut down to the cases that matter.
static NSString *const kOpenRouter = @"{\"data\": ["
    "{\"id\": \"meta-llama/llama-3.3-70b-instruct:free\", \"name\": \"Meta: Llama 3.3 70B Instruct (free)\", \"pricing\": {\"prompt\": \"0\", \"completion\": \"0\"}},"
    "{\"id\": \"meta-llama/llama-3.3-70b-instruct\", \"name\": \"Meta: Llama 3.3 70B Instruct\", \"pricing\": {\"prompt\": \"0.0000001\", \"completion\": \"0.00000025\"}},"
    "{\"id\": \"openrouter/free\", \"name\": \"Free Models Router\", \"pricing\": {\"prompt\": \"0\", \"completion\": \"0\"}},"
    "{\"id\": \"openrouter/auto\", \"name\": \"Auto Router\", \"pricing\": {\"prompt\": \"-1\", \"completion\": \"-1\"}},"
    "{\"id\": \"Zeta/request-fee\", \"name\": \"Zeta\", \"pricing\": {\"prompt\": \"0\", \"completion\": \"0\", \"request\": \"0.005\"}},"
    "{\"id\": \"acme/blank-price\", \"pricing\": {\"prompt\": \"\", \"completion\": \"0\"}},"
    "{\"id\": \"acme/no-pricing\", \"name\": \"acme/no-pricing\"},"
    "{\"id\": \"acme/empty-pricing\", \"pricing\": {}},"
    "{\"id\": \"acme/numeric-zero\", \"pricing\": {\"prompt\": 0, \"completion\": 0.0}},"
    "{\"id\": \"mistral/café-7b\", \"name\": \"Mistral: Café 7B\"},"
    "{\"name\": \"no id at all\"},"
    "\"not an object\","
    "{\"id\": \"\"}"
    "]}";

static void test_openrouter(void) {
    NSArray<NSDictionary<NSString *, id> *> *entries = ISHLLMModelEntriesFromJSON(json(kOpenRouter), NO);
    CHECK(entries.count == 10, "10 usable entries, got %lu: %s", (unsigned long) entries.count, ids(entries).UTF8String);
    CHECK([ids(entries) isEqualToString:@"acme/blank-price,acme/empty-pricing,acme/no-pricing,acme/numeric-zero,meta-llama/llama-3.3-70b-instruct,meta-llama/llama-3.3-70b-instruct:free,mistral/café-7b,openrouter/auto,openrouter/free,Zeta/request-fee"],
          "sorted by id, ignoring case: %s", ids(entries).UTF8String);

    CHECK(isFree(entries, @"meta-llama/llama-3.3-70b-instruct:free"), ":free id");
    CHECK(isFree(entries, @"openrouter/free"), "every price zero");
    CHECK(isFree(entries, @"acme/numeric-zero"), "prices as numbers");
    CHECK(!isFree(entries, @"meta-llama/llama-3.3-70b-instruct"), "paid");
    CHECK(!isFree(entries, @"openrouter/auto"), "-1 means the price varies");
    CHECK(!isFree(entries, @"Zeta/request-fee"), "a per-request fee is not free");
    CHECK(!isFree(entries, @"acme/blank-price"), "a blank price is not zero");
    CHECK(!isFree(entries, @"acme/no-pricing"), "no pricing says nothing");
    CHECK(!isFree(entries, @"acme/empty-pricing"), "empty pricing says nothing");
    CHECK(ISHLLMCountFreeModelEntries(entries) == 3, "three free, got %lu", (unsigned long) ISHLLMCountFreeModelEntries(entries));

    CHECK([entryWithID(entries, @"openrouter/free")[kISHLLMModelEntryName] isEqualToString:@"Free Models Router"], "name kept");
    CHECK(entryWithID(entries, @"acme/no-pricing")[kISHLLMModelEntryName] == nil, "a name equal to the id is dropped");
    CHECK(entryWithID(entries, @"acme/empty-pricing")[kISHLLMModelEntryName] == nil, "no name");
}

static void test_gemini(void) {
    NSString *text = @"{\"models\": ["
        "{\"name\": \"models/gemini-2.5-flash\", \"displayName\": \"Gemini 2.5 Flash\", \"supportedGenerationMethods\": [\"generateContent\", \"countTokens\"]},"
        "{\"name\": \"models/text-embedding-004\", \"displayName\": \"Text Embedding 004\", \"supportedGenerationMethods\": [\"embedContent\"]},"
        "{\"name\": \"models/gemini-free-sounding:free\", \"supportedGenerationMethods\": [\"generateContent\"]}"
        "]}";
    NSArray<NSDictionary<NSString *, id> *> *entries = ISHLLMModelEntriesFromJSON(json(text), YES);
    CHECK([ids(entries) isEqualToString:@"gemini-2.5-flash,gemini-free-sounding:free"], "Gemini ids, generateContent only: %s", ids(entries).UTF8String);
    CHECK([entryWithID(entries, @"gemini-2.5-flash")[kISHLLMModelEntryName] isEqualToString:@"Gemini 2.5 Flash"], "displayName");
    CHECK(ISHLLMCountFreeModelEntries(entries) == 0, "Gemini marks nothing free");
    CHECK(ISHLLMModelEntriesFromJSON(json(text), NO).count == 0, "the OpenAI reading finds no data[]");
    CHECK(ISHLLMModelEntriesFromJSON(json(kOpenRouter), YES).count == 0, "the Gemini reading finds no models[]");
    CHECK(ISHLLMModelEntriesFromJSON(nil, NO).count == 0, "no JSON");
    CHECK(ISHLLMModelEntriesFromJSON(json(@"[1, 2]"), NO).count == 0, "not an object");
}

static void test_filter(void) {
    NSArray<NSDictionary<NSString *, id> *> *entries = ISHLLMModelEntriesFromJSON(json(kOpenRouter), NO);
    CHECK(ISHLLMFilterModelEntries(entries, nil, NO).count == entries.count, "no search: all");
    CHECK(ISHLLMFilterModelEntries(entries, @"  \n", NO).count == entries.count, "blank search: all");
    CHECK([ids(ISHLLMFilterModelEntries(entries, @"LLAMA", NO)) isEqualToString:@"meta-llama/llama-3.3-70b-instruct,meta-llama/llama-3.3-70b-instruct:free"], "case: %s", ids(ISHLLMFilterModelEntries(entries, @"LLAMA", NO)).UTF8String);
    CHECK([ids(ISHLLMFilterModelEntries(entries, @"router", NO)) isEqualToString:@"openrouter/auto,openrouter/free"], "id substring");
    CHECK([ids(ISHLLMFilterModelEntries(entries, @"Models Router", NO)) isEqualToString:@"openrouter/free"], "every word, across id and name: %s", ids(ISHLLMFilterModelEntries(entries, @"Models Router", NO)).UTF8String);
    CHECK([ids(ISHLLMFilterModelEntries(entries, @"cafe", NO)) isEqualToString:@"mistral/café-7b"], "accents ignored");
    CHECK([ids(ISHLLMFilterModelEntries(entries, @"Meta Instruct (free)", NO)) isEqualToString:@"meta-llama/llama-3.3-70b-instruct:free"], "name words");
    CHECK(ISHLLMFilterModelEntries(entries, @"llama nothing", NO).count == 0, "a word that matches nothing");
    CHECK([ids(ISHLLMFilterModelEntries(entries, nil, YES)) isEqualToString:@"acme/numeric-zero,meta-llama/llama-3.3-70b-instruct:free,openrouter/free"], "free only: %s", ids(ISHLLMFilterModelEntries(entries, nil, YES)).UTF8String);
    CHECK([ids(ISHLLMFilterModelEntries(entries, @"llama", YES)) isEqualToString:@"meta-llama/llama-3.3-70b-instruct:free"], "free and a word");
}

static void test_search_text(void) {
    BOOL free = YES;
    CHECK([ISHLLMModelSearchText(@"", &free) isEqualToString:@""] && !free, "empty");
    CHECK([ISHLLMModelSearchText(@" free", &free) isEqualToString:@""] && free, "free alone");
    CHECK([ISHLLMModelSearchText(@" llama  FREE 70b", &free) isEqualToString:@"llama 70b"] && free, "free among words, any case");
    CHECK([ISHLLMModelSearchText(@" freedom", &free) isEqualToString:@"freedom"] && !free, "a word starting with free is a search");
    CHECK([ISHLLMModelSearchText(@"qwen", NULL) isEqualToString:@"qwen"], "NULL out");
}

int main(void) {
    @autoreleasepool {
        test_openrouter();
        test_gemini();
        test_filter();
        test_search_text();
    }
    if (failures > 0) {
        fprintf(stderr, "%d failure(s)\n", failures);
        return 1;
    }
    printf("llm_models: all passed\n");
    return 0;
}
