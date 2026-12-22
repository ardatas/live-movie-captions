#import <Foundation/Foundation.h>
// Extract one known-version, ordinary ZIP into a new private staging directory.
// Reject unsafe names, symlinks, encrypted/Zip64 entries, duplicates, size bombs,
// unsupported compression, header inconsistencies and CRC mismatches.
BOOL CaptionletExtractPack(NSURL *zipURL, NSURL *stage, NSString *expectedRoot, NSError **error);
