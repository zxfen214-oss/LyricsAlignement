#import <Foundation/Foundation.h>

@interface MPModelLyrics : NSObject
- (NSString *)text;
@end

// Each map: start time in ms -> "v1" (left) or "v2" (right), one per tagged song.
static NSMutableArray<NSDictionary *> *LAMaps;

static NSRegularExpression *LARegex(NSString *p) {
    return [NSRegularExpression regularExpressionWithPattern:p options:NSRegularExpressionCaseInsensitive error:nil];
}

static NSInteger LAMillis(NSString *t) {
    double s = 0;
    for (NSString *part in [[t stringByReplacingOccurrencesOfString:@"s" withString:@""] componentsSeparatedByString:@":"])
        s = s * 60 + part.doubleValue;
    return (NSInteger)llround(s * 1000);
}

// Reads <left>/<right> tags, remembers each line's side, returns the text without tags.
static NSString *LAStripTags(NSString *text) {
    if (![text isKindOfClass:NSString.class]) return text;
    NSRegularExpression *tag = LARegex(@"</?(left|right)>");
    if (![tag firstMatchInString:text options:0 range:NSMakeRange(0, text.length)]) return text;

    NSRegularExpression *stamp = LARegex(@"\\[(\\d+:\\d+(?:\\.\\d+)?)\\]");
    NSMutableDictionary *map = [NSMutableDictionary dictionary];
    NSMutableArray *clean = [NSMutableArray array];
    NSString *side = @"v1";
    for (NSString *line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        for (NSTextCheckingResult *m in [tag matchesInString:line options:0 range:NSMakeRange(0, line.length)]) {
            NSString *whole = [line substringWithRange:m.range].lowercaseString;
            side = [whole isEqualToString:@"<right>"] ? @"v2" : @"v1";
        }
        NSString *stripped = [tag stringByReplacingMatchesInString:line options:0 range:NSMakeRange(0, line.length) withTemplate:@""];
        for (NSTextCheckingResult *m in [stamp matchesInString:stripped options:0 range:NSMakeRange(0, stripped.length)])
            map[@(LAMillis([stripped substringWithRange:[m rangeAtIndex:1]]))] = side;
        // Drop lines that held only a tag.
        if (stripped.length || !line.length) [clean addObject:stripped];
    }
    if (map.count) {
        @synchronized (LAMaps) {
            [LAMaps removeObject:map];
            [LAMaps addObject:map];
            if (LAMaps.count > 20) [LAMaps removeObjectAtIndex:0];
        }
        NSLog(@"[LyricsAlign] tags read, %lu timed lines", (unsigned long)map.count);
    }
    return [clean componentsJoinedByString:@"\n"];
}

static NSString *LASideAt(NSDictionary *map, NSInteger ms) {
    for (NSNumber *k in map)
        if (labs(k.integerValue - ms) <= 60) return map[k];
    return nil;
}

static NSData *LAApply(NSData *data) {
    if (![data isKindOfClass:NSData.class]) return data;
    NSString *xml = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!xml || [xml rangeOfString:@"<tt"].location == NSNotFound) return data;

    NSRegularExpression *para = LARegex(@"<p\\s[^>]*>");
    NSRegularExpression *begin = LARegex(@"\\sbegin\\s*=\\s*[\"']([^\"']+)[\"']");
    NSArray *paras = [para matchesInString:xml options:0 range:NSMakeRange(0, xml.length)];
    NSMutableArray *times = [NSMutableArray array];
    for (NSTextCheckingResult *p in paras) {
        NSTextCheckingResult *b = [begin firstMatchInString:xml options:0 range:p.range];
        [times addObject:@(b ? LAMillis([xml substringWithRange:[b rangeAtIndex:1]]) : -1)];
    }

    // Pick the tagged song whose timestamps match this one.
    NSDictionary *best = nil;
    NSUInteger bestHits = 0;
    @synchronized (LAMaps) {
        for (NSDictionary *map in LAMaps) {
            NSUInteger hits = 0;
            for (NSNumber *t in times) if (LASideAt(map, t.integerValue)) hits++;
            if (hits >= bestHits && hits * 10 >= times.count * 8) { best = map; bestHits = hits; }
        }
    }
    NSLog(@"[LyricsAlign] parser: %lu lines, matched %lu", (unsigned long)times.count, (unsigned long)bestHits);
    if (!bestHits) return data;

    NSRegularExpression *agent = LARegex(@"\\sttm:agent\\s*=\\s*(\"[^\"]*\"|'[^']*')");
    NSMutableString *s = [xml mutableCopy];
    // Go backwards so earlier ranges stay valid.
    for (NSInteger i = (NSInteger)paras.count - 1; i >= 0; i--) {
        NSRange r = [paras[i] range];
        NSString *side = LASideAt(best, [times[i] integerValue]) ?: @"v1";
        NSString *open = [xml substringWithRange:r];
        open = [agent stringByReplacingMatchesInString:open options:0 range:NSMakeRange(0, open.length) withTemplate:@""];
        open = [NSString stringWithFormat:@"<p ttm:agent=\"%@\" %@", side, [open substringFromIndex:3]];
        [s replaceCharactersInRange:r withString:open];
    }

    NSMutableString *decl = [NSMutableString string];
    for (NSString *a in @[@"v1", @"v2"])
        if ([s rangeOfString:[NSString stringWithFormat:@"xml:id=\"%@\"", a]].location == NSNotFound)
            [decl appendFormat:@"<ttm:agent type=\"person\" xml:id=\"%@\"/>", a];
    if (decl.length) {
        NSRange body = [s rangeOfString:@"<body"];
        if (body.location == NSNotFound) return data;
        NSRange meta = [s rangeOfString:@"<metadata[^>]*(?<!/)>" options:NSRegularExpressionSearch];
        NSRange head = [s rangeOfString:@"</head>"];
        if (meta.location != NSNotFound)
            [s insertString:decl atIndex:NSMaxRange(meta)];
        else if (head.location != NSNotFound)
            [s insertString:[NSString stringWithFormat:@"<metadata>%@</metadata>", decl] atIndex:head.location];
        else
            [s insertString:[NSString stringWithFormat:@"<head><metadata>%@</metadata></head>", decl] atIndex:body.location];
    }
    if ([s rangeOfString:@"xmlns:ttm"].location == NSNotFound) {
        NSRange tt = [s rangeOfString:@"<tt"];
        [s insertString:@" xmlns:ttm=\"http://www.w3.org/ns/ttml#metadata\"" atIndex:NSMaxRange(tt)];
    }
    return [s dataUsingEncoding:NSUTF8StringEncoding];
}

%hook MPModelLyrics
- (NSString *)text {
    return LAStripTags(%orig);
}
%end

%hook MSVLyricsTTMLParser
- (id)initWithTTMLData:(NSData *)data {
    return %orig(LAApply(data));
}
%end

%ctor {
    LAMaps = [NSMutableArray array];
    %init;
}
