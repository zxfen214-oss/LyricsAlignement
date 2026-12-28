#import "../LyricsTransform.h"
#import <assert.h>

static NSString *convert(NSString *source, NSString *paragraphs) {
    LAStripTags(source);
    NSString *xml = [NSString stringWithFormat:@"<tt><body><div>%@</div></body></tt>", paragraphs];
    NSData *result = LAApply([xml dataUsingEncoding:NSUTF8StringEncoding]);
    // The document must remain well formed, including after another parser pass.
    assert([[[NSXMLParser alloc] initWithData:result] parse]);
    assert([result isEqualToData:LAApply(result)]);
    return [[NSString alloc] initWithData:result encoding:NSUTF8StringEncoding];
}

int main(void) {
    @autoreleasepool {
        NSString *first = @"<p begin=\"00:00:00.010\" end=\"00:00:04.000\">"
                          @"<span begin=\"00:00:00.010\" end=\"00:00:00.070\">Love</span> "
                          @"<span begin=\"00:00:00.070\" end=\"00:00:04.000\">Me</span></p>";
        NSString *next = @"<p begin=\"00:00:04.000\" end=\"00:00:07.000\">Next</p>";
        NSString *ttml = [first stringByAppendingString:next];
        NSString *fixed = [first stringByReplacingOccurrencesOfString:@"04.000" withString:@"00.800"];
        NSString *source = @"[00:00.01]Love <00:00.07> Me<00:00.80>\n[00:04.00]Next";
        assert([LAStripTags(source) isEqualToString:source]);
        NSString *xml = convert(source, ttml);
        assert([xml containsString:fixed] && [xml containsString:next]);
        assert(![xml containsString:@"ttm:agent"]);

        NSString *tagged = @"<right>\n[00:00.01]Love <00:00.07> Me<00:00.80\n<left>\n[00:04.00]Next";
        assert([LAStripTags(tagged) isEqualToString:source]);
        xml = convert(tagged, ttml);
        assert([xml containsString:@"<p ttm:agent=\"v2\" begin=\"00:00:00.010\" end=\"00:00:00.800\""]);
        assert([xml containsString:@"<span begin=\"00:00:00.070\" end=\"00:00:00.800\">Me</span>"]);
        assert([xml containsString:@"<p ttm:agent=\"v1\" begin=\"00:00:04.000\""]);

        // Same words and starts, but this version has no terminal time. Don't reuse the old end.
        xml = convert(@"[00:00.01]Love <00:00.07> Me\n[00:04.00]Next", ttml);
        assert([xml containsString:ttml]);
        xml = convert(@"[00:00.01]Love <00:00.07> Me<00:00.05>\n[00:04.00]Next", ttml);
        assert([xml containsString:ttml]);
        xml = convert(source, [ttml stringByReplacingOccurrencesOfString:@"Me" withString:@"Else"]);
        assert(![xml containsString:@"00.800"]);

        // Explicit long holds, millisecond offsets, single quotes, missing end and an empty marker span.
        xml = convert(@"[01:02.345]A & B<01:06.007>  ",
                      @"<p begin='62.345s' end='70s'>\n<span begin='62345ms'>A &amp; B</span>"
                      @"<span begin='66007ms' end='70000ms'> </span></p>");
        assert([xml containsString:@"end='66.007s'"]);
        assert([xml containsString:@"end=\"66007ms\">A &amp; B</span></p>"]);

        // Repeated words at nearby starts must get their own endpoints.
        xml = convert(@"[00:01.00]Yo<00:01.03>\n[00:01.05]Yo<00:01.40>",
                      @"<p begin='1.00' end='1.05'>Yo</p><p begin='1.05' end='3.0'>Yo</p>");
        assert([xml containsString:@"end='1.030'"] && [xml containsString:@"end='1.400'"]);

        // A time-only line marks a gap, not a second sung line.
        NSString *gap = @"<p begin='00:04.000' end='00:07.000'> </p>";
        xml = convert(@"[00:00.01]Love <00:00.07> Me<00:00.80>\r\n[00:04.00]",
                      [first stringByAppendingString:gap]);
        assert([xml containsString:fixed] && [xml containsString:gap]);

        // A marker must never put the span's end before its actual TTML start.
        NSString *late = @"<p begin='0.01' end='4'><span begin='0.9' end='4'>Me</span></p>";
        xml = convert(@"[00:00.01]Me<00:00.80>", late);
        assert([xml containsString:late]);
        assert([LAStripTags(@"<right>\r\n[00:01.00]Hello\r\n[00:02.00]There")
                isEqualToString:@"[00:01.00]Hello\n[00:02.00]There"]);

        NSString *official = @"<p begin='0.01' end='4.0' xmlns:itunes='urn:test' itunes:key='L1'>Love Me</p>";
        xml = convert(@"[00:00.01]Love Me<00:00.80>", official);
        assert([xml containsString:official]);
        // Music can read the already-cleaned text again before its TTML is parsed.
        // A second read must not replace the first line's v2 with an empty side.
        NSString *cleaned = LAStripTags(tagged);
        xml = convert(cleaned, ttml);
        assert([xml containsString:@"<p ttm:agent=\"v2\" begin=\"00:00:00.010\" end=\"00:00:00.800\""]);
        assert([xml containsString:@"<p ttm:agent=\"v1\" begin=\"00:00:04.000\""]);
        assert(LAApply(nil) == nil && LAStripTags(nil) == nil);
        NSLog(@"LyricsAlign eLRC and alignment tests passed");
    }
    return 0;
}
