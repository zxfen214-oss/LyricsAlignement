#import <Foundation/Foundation.h>

// Capture eLRC metadata before conversion, then apply it to the matching TTML.
NSString *LAStripTags(NSString *text);
NSData *LAApply(NSData *data);
