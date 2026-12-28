#import "LyricsTransform.h"

@interface MPModelLyrics : NSObject
- (NSString *)text;
@end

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
