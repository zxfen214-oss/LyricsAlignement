#import "LyricsTransform.h"
#import <dispatch/dispatch.h>
#import <math.h>

static NSRegularExpression *LARegex(NSString *p) {
    return [NSRegularExpression regularExpressionWithPattern:p options:NSRegularExpressionCaseInsensitive error:NULL];
}

static NSMutableArray<NSDictionary *> *LAMaps;
static NSRegularExpression *tag, *stamp, *wordTime, *para, *span, *begin, *endTime, *agent, *markup;

static void LAInit(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        LAMaps = [NSMutableArray array];
        tag = LARegex(@"</?(left|right)>");
        stamp = LARegex(@"\\[(\\d{1,4}:[0-5]\\d(?:[.:]\\d{1,3})?)\\]");
        // Accept a missing '>' only at the very end of the line.
        wordTime = LARegex(@"<(\\d{1,4}:[0-5]\\d(?:[.:]\\d{1,3})?)(?:>|(?=\\s*$))");
        para = LARegex(@"(<p\\s[^>]*>)([\\s\\S]*?)</p\\s*>");
        span = LARegex(@"(<span\\s[^>]*>)([^<]*)</span\\s*>");
        begin = LARegex(@"\\sbegin\\s*=\\s*[\"']([^\"']+)[\"']");
        endTime = LARegex(@"\\send\\s*=\\s*[\"']([^\"']*)[\"']");
        agent = LARegex(@"\\sttm:agent\\s*=\\s*(\"[^\"]*\"|'[^']*')");
        markup = LARegex(@"<[^>]+>");
    });
}

static NSRange LAFull(NSString *s) { return NSMakeRange(0, s.length); }

static NSString *LAStrip(NSString *s, NSRegularExpression *re) {
    return [re stringByReplacingMatchesInString:s options:0 range:LAFull(s) withTemplate:@""];
}

static NSInteger LAMillis(NSString *t) {
    if (!t.length) return -1;
    if ([t hasSuffix:@"ms"]) return t.integerValue;
    if ([t hasSuffix:@"s"]) t = [t substringToIndex:t.length - 1];
    double s = 0;
    for (NSString *part in [t componentsSeparatedByString:@":"])
        s = s * 60 + part.doubleValue;
    return (NSInteger)llround(s * 1000);
}

// eLRC accepts mm:ss:ff as well as mm:ss.ff. A TTML clock may have hours.
static NSInteger LALyricTime(NSString *line, NSTextCheckingResult *match) {
    NSString *time = [line substringWithRange:[match rangeAtIndex:1]];
    NSRange last = [time rangeOfString:@":" options:NSBackwardsSearch];
    if (last.location != [time rangeOfString:@":"].location)
        time = [time stringByReplacingCharactersInRange:last withString:@"."];
    return LAMillis(time);
}

static NSString *LAKey(NSString *s) {
    return [[s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
            componentsJoinedByString:@""];
}

static NSString *LAXMLKey(NSString *s) {
    s = LAStrip(s, markup);
    s = [s stringByReplacingOccurrencesOfString:@"&apos;" withString:@"'"];
    s = [s stringByReplacingOccurrencesOfString:@"&#39;" withString:@"'"];
    s = [s stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
    s = [s stringByReplacingOccurrencesOfString:@"&lt;" withString:@"<"];
    s = [s stringByReplacingOccurrencesOfString:@"&gt;" withString:@">"];
    return LAKey([s stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"]);
}

// The Music model can return the tagged text and then the same text after
// stripping. Timing is identical in those reads. Only tags can replace sides.
static void LARemember(NSDictionary *timings, NSDictionary *sides) {
    @synchronized (LAMaps) {
        for (NSUInteger i = 0; i < LAMaps.count; i++) {
            NSDictionary *old = [LAMaps objectAtIndex:i];
            if (![[old objectForKey:@"timings"] isEqual:timings]) continue;
            if (!sides.count) sides = [old objectForKey:@"sides"];
            [LAMaps removeObjectAtIndex:i];
            break;
        }
        [LAMaps addObject:@{@"timings": timings, @"sides": sides}];
        if (LAMaps.count > 20) [LAMaps removeObjectAtIndex:0];
    }
}

// Use the original 60 ms allowance, preferring the nearest start. Keeping
// alignment separate lets a converter change punctuation without losing a side.
static NSString *LASideAt(NSDictionary *sides, NSString *key, NSInteger ms) {
    if (ms < 0 || !key.length || !sides.count) return nil;
    NSDictionary *lines = [sides objectForKey:@(ms)];
    if (!lines) {
        NSInteger closest = 61;
        for (NSNumber *time in sides) {
            NSInteger delta = labs(time.integerValue - ms);
            if (delta < closest) {
                lines = [sides objectForKey:time];
                closest = delta;
            }
        }
    }
    // Different voices can sing different lyrics at the same timestamp.
    return lines.count == 1 ? lines.allValues.firstObject : [lines objectForKey:key];
}

NSString *LAStripTags(NSString *text) {
    if (![text isKindOfClass:NSString.class] || !text.length) return text;
    LAInit();
    BOOL aligned = [tag firstMatchInString:text options:0 range:LAFull(text)] != nil;
    if (!aligned && ![text containsString:@"["]) return text;

    // Key by text as well as time. Different songs often start at 00:00.
    NSMutableDictionary<NSString *, NSMutableArray *> *map = [NSMutableDictionary dictionary];
    NSMutableDictionary *sides = [NSMutableDictionary dictionary];
    NSMutableArray *clean = [NSMutableArray array];
    NSString *side = aligned ? @"v1" : @"";
    BOOL changed = NO;
    NSString *lines = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    for (NSString *line in [lines componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *lineSide = side;
        for (NSTextCheckingResult *m in [tag matchesInString:line options:0 range:LAFull(line)]) {
            NSString *whole = [line substringWithRange:m.range].lowercaseString;
            side = [whole isEqualToString:@"<right>"] ? @"v2" : @"v1";
            if (![whole hasPrefix:@"</"]) lineSide = side;
        }
        NSString *stripped = aligned ? LAStrip(line, tag) : line;
        NSArray *starts = [stamp matchesInString:stripped options:0 range:LAFull(stripped)];
        if (starts.count) {
            NSArray<NSTextCheckingResult *> *words = [wordTime matchesInString:stripped options:0 range:LAFull(stripped)];
            NSTextCheckingResult *last = words.lastObject;
            NSString *key = LAKey(LAStrip(LAStrip(stripped, stamp), wordTime));
            NSInteger stop = -1;
            if (last && !LAKey([stripped substringFromIndex:NSMaxRange(last.range)]).length) {
                // Interior timestamps begin words. Only a timestamp after the text ends one.
                NSInteger t = LALyricTime(stripped, last);
                NSInteger prior = words.count > 1 ? LALyricTime(stripped, [words objectAtIndex:words.count - 2]) : -1;
                if (t > prior) stop = t;
                if ([stripped characterAtIndex:NSMaxRange(last.range) - 1] != '>') {
                    stripped = [stripped stringByReplacingCharactersInRange:NSMakeRange(NSMaxRange(last.range), 0)
                                                                 withString:@">"];
                    changed = YES;
                }
            }
            if (key.length) {
                if (![map objectForKey:key]) [map setObject:[NSMutableArray array] forKey:key];
                for (NSTextCheckingResult *m in starts) {
                    NSInteger start = LALyricTime(stripped, m);
                    if (aligned) {
                        if (![sides objectForKey:@(start)]) [sides setObject:[NSMutableDictionary dictionary] forKey:@(start)];
                        [[sides objectForKey:@(start)] setObject:lineSide forKey:key];
                    }
                    [[map objectForKey:key] addObject:@{@"start": @(start), @"end": @(stop > start ? stop : -1)}];
                }
            }
        }
        if (stripped.length || !line.length) [clean addObject:stripped];
    }
    if (map.count) LARemember(map, sides);
    return aligned || changed ? [clean componentsJoinedByString:@"\n"] : text;
}

static NSDictionary *LAFind(NSDictionary *map, NSString *key, NSInteger ms) {
    if (ms < 0) return nil;
    NSInteger best = 61;
    NSDictionary *match = nil;
    for (NSDictionary *row in [map objectForKey:key]) {
        NSInteger distance = labs([[row objectForKey:@"start"] integerValue] - ms);
        if (distance < best) { match = row; best = distance; }
    }
    return match;
}

static NSString *LAAttribute(NSString *open, NSRegularExpression *re) {
    NSTextCheckingResult *m = [re firstMatchInString:open options:0 range:LAFull(open)];
    return m ? [open substringWithRange:[m rangeAtIndex:1]] : nil;
}

static NSString *LAFormat(NSInteger ms, NSString *like) {
    if ([like hasSuffix:@"ms"]) return [NSString stringWithFormat:@"%ldms", (long)ms];
    NSInteger minutes = ms / 60000;
    long seconds = (ms / 1000) % 60, fraction = ms % 1000;
    if ([like componentsSeparatedByString:@":"].count > 2)
        return [NSString stringWithFormat:@"%02ld:%02ld:%02ld.%03ld",
                (long)minutes / 60, (long)minutes % 60, seconds, fraction];
    if ([like containsString:@":"])
        return [NSString stringWithFormat:@"%02ld:%02ld.%03ld", (long)minutes, seconds, fraction];
    return [NSString stringWithFormat:@"%ld.%03ld%@", (long)ms / 1000, fraction, [like hasSuffix:@"s"] ? @"s" : @""];
}

static NSString *LASetEnd(NSString *open, NSInteger ms) {
    NSTextCheckingResult *m = [endTime firstMatchInString:open options:0 range:LAFull(open)];
    if (m) {
        NSRange r = [m rangeAtIndex:1];
        return [open stringByReplacingCharactersInRange:r withString:LAFormat(ms, [open substringWithRange:r])];
    }
    NSString *value = LAFormat(ms, LAAttribute(open, begin));
    return [open stringByReplacingCharactersInRange:NSMakeRange(open.length - 1, 0)
                                         withString:[NSString stringWithFormat:@" end=\"%@\"", value]];
}

// MusicLRC can stretch both the last sung span and its paragraph to the next line.
// Some conversions also leave an empty span for the terminal timestamp.
static NSString *LAEndBody(NSString *body, NSInteger stop) {
    if (![body containsString:@"<span"]) return body;
    NSMutableString *out = [body mutableCopy];
    NSArray *matches = [span matchesInString:body options:0 range:LAFull(body)];
    for (NSTextCheckingResult *m in matches.reverseObjectEnumerator) {
        NSRange r = [m rangeAtIndex:1];
        NSString *open = [body substringWithRange:r];
        NSInteger start = LAMillis(LAAttribute(open, begin));
        if (!LAKey([body substringWithRange:[m rangeAtIndex:2]]).length) {
            if (start >= stop) [out deleteCharactersInRange:m.range];
            continue;
        }
        if (start < 0 || start >= stop) return nil;
        [out replaceCharactersInRange:r withString:LASetEnd(open, stop)];
        return out;
    }
    return nil;
}

NSData *LAApply(NSData *data) {
    if (![data isKindOfClass:NSData.class]) return data;
    LAInit();
    NSArray *maps;
    @synchronized (LAMaps) { maps = [LAMaps copy]; }
    if (!maps.count) return data;
    NSString *xml = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!xml || ![xml containsString:@"<tt"]) return data;

    NSArray<NSTextCheckingResult *> *paras = [para matchesInString:xml options:0 range:LAFull(xml)];
    if (!paras.count) return data;
    NSMutableArray<NSNumber *> *times = [NSMutableArray array];
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    NSUInteger timedLyrics = 0;
    for (NSTextCheckingResult *p in paras) {
        NSString *open = [xml substringWithRange:[p rangeAtIndex:1]];
        [times addObject:@(LAMillis(LAAttribute(open, begin)))];
        [keys addObject:LAXMLKey([xml substringWithRange:[p rangeAtIndex:2]])];
        // Instrumental gaps may have their own empty paragraph in the TTML.
        if (times.lastObject.integerValue >= 0 && keys.lastObject.length) timedLyrics++;
    }
    if (!timedLyrics) return data;

    // Keep exact text + time matching for eLRC. For alignment, fall back to
    // the 1.1.0 timestamp rule if punctuation or a changed line breaks that
    // threshold. Require a shared lyric to avoid matching unrelated songs.
    NSDictionary *best = nil, *sides = nil;
    NSUInteger bestHits = 0, bestSideHits = 0;
    for (NSDictionary *song in maps) {
        NSDictionary *timings = [song objectForKey:@"timings"];
        NSDictionary *candidate = [song objectForKey:@"sides"];
        NSUInteger hits = 0;
        for (NSUInteger i = 0; i < times.count; i++)
            if (LAFind(timings, [keys objectAtIndex:i], [times objectAtIndex:i].integerValue)) hits++;
        if (hits && hits >= bestHits && hits * 10 >= timedLyrics * 8) {
            best = timings;
            sides = candidate;
            bestHits = hits;
        } else if (!best && hits && candidate.count) {
            NSUInteger sideHits = 0;
            for (NSUInteger i = 0; i < times.count; i++)
                if (LASideAt(candidate, [keys objectAtIndex:i], [times objectAtIndex:i].integerValue)) sideHits++;
            if (sideHits >= bestSideHits && sideHits * 10 >= timedLyrics * 8) {
                sides = candidate;
                bestSideHits = sideHits;
            }
        }
    }
    if (!best && !sides.count) return data;

    BOOL official = [xml containsString:@"itunes:key="] || [xml containsString:@"iTunesMetadata"];
    BOOL aligned = NO;
    NSMutableString *s = [xml mutableCopy];
    for (NSInteger i = (NSInteger)paras.count - 1; i >= 0; i--) {
        NSInteger start = [times objectAtIndex:i].integerValue;
        NSString *key = [keys objectAtIndex:i];
        if (start < 0 || !key.length) continue;
        NSDictionary *row = LAFind(best, key, start);
        NSString *side = LASideAt(sides, key, row ? [[row objectForKey:@"start"] integerValue] : start);
        if (!row && !side) continue;
        NSRange r = [[paras objectAtIndex:i] rangeAtIndex:1];
        NSString *open = [xml substringWithRange:r];
        NSInteger stop = [[row objectForKey:@"end"] integerValue];
        if (!official && stop > start) {
            NSRange bodyRange = [[paras objectAtIndex:i] rangeAtIndex:2];
            NSString *body = LAEndBody([xml substringWithRange:bodyRange], stop);
            if (body) {
                [s replaceCharactersInRange:bodyRange withString:body];
                open = LASetEnd(open, stop);
            }
        }
        if (side.length) {
            aligned = YES;
            open = LAStrip(open, agent);
            open = [NSString stringWithFormat:@"<p ttm:agent=\"%@\" %@", side, [open substringFromIndex:3]];
        }
        [s replaceCharactersInRange:r withString:open];
    }
    if (!aligned) return [s isEqualToString:xml] ? data : [s dataUsingEncoding:NSUTF8StringEncoding];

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
