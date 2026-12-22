#import "PackArchive.h"
#include <zlib.h>
#include <sys/stat.h>
#include <math.h>

static BOOL invalid(NSError **error, NSString *why) {
    if (error) *error = [NSError errorWithDomain:@"CaptionletArchive" code:1 userInfo:@{NSLocalizedDescriptionKey:why}];
    return NO;
}
static uint16_t u16(const uint8_t *p) { return p[0] | ((uint16_t)p[1] << 8); }
static uint32_t u32(const uint8_t *p) { return u16(p) | ((uint32_t)u16(p+2) << 16); }
static BOOL bounds(NSUInteger off, NSUInteger count, NSUInteger size) { return off <= size && count <= size-off; }

BOOL CaptionletExtractPack(NSURL *zipURL, NSURL *stage, NSString *expectedRoot, NSError **error) {
    NSData *archive = [NSData dataWithContentsOfURL:zipURL options:NSDataReadingMappedIfSafe error:error];
    if (!archive) return NO;
    NSUInteger n = archive.length;
    const uint8_t *p = archive.bytes;
    if (n < 22 || n > 100*1024*1024) return invalid(error, @"Unexpected archive size.");
    NSUInteger floor = n > 65557 ? n-65557 : 0;
    NSUInteger eocd = NSNotFound;
    for (NSUInteger i=n-22;;i--) {
        if (u32(p+i)==0x06054b50 && i+22+u16(p+i+20)==n) { eocd=i; break; }
        if (i==floor) break;
    }
    if (eocd==NSNotFound || u16(p+eocd+4) || u16(p+eocd+6)) return invalid(error, @"Unsupported ZIP layout.");
    NSUInteger total=u16(p+eocd+10), offset=u32(p+eocd+16), centralSize=u32(p+eocd+12);
    if (!total || total>4096 || u16(p+eocd+8)!=total || !bounds(offset,centralSize,eocd) || offset+centralSize!=eocd)
        return invalid(error, @"Unsupported ZIP directory.");
    NSUInteger centralStart=offset, expanded=0;
    NSMutableSet<NSString *> *seen=[NSMutableSet set];
    NSFileManager *fm=NSFileManager.defaultManager;
    for (NSUInteger i=0;i<total;i++) {
        if (!bounds(offset,46,eocd) || u32(p+offset)!=0x02014b50) return invalid(error, @"Invalid ZIP entry.");
        const uint8_t *h=p+offset;
        uint16_t flags=u16(h+8), method=u16(h+10), nameLen=u16(h+28), extra=u16(h+30), comment=u16(h+32);
        uint32_t crc=u32(h+16), compressed=u32(h+20), plain=u32(h+24), external=u32(h+38), local=u32(h+42);
        if (!nameLen || nameLen>1024 || (flags&0x2041) || (method!=0&&method!=8) || u16(h+34) ||
            !bounds(offset+46,(NSUInteger)nameLen+extra+comment,eocd) || plain>160*1024*1024 ||
            plain>256*1024*1024-expanded) return invalid(error, @"Unsafe or oversized ZIP entry.");
        NSData *nameData=[NSData dataWithBytes:h+46 length:nameLen];
        NSString *name=[[NSString alloc] initWithData:nameData encoding:NSUTF8StringEncoding];
        offset+=46+(NSUInteger)nameLen+extra+comment;
        if (!name.length || [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound ||
            [name containsString:@"\\"] || [name containsString:@":"] || [name hasPrefix:@"/"])
            return invalid(error, @"Unsafe ZIP path.");
        BOOL directory=[name hasSuffix:@"/"];
        if (directory) name=[name substringToIndex:name.length-1];
        NSArray *parts=[name componentsSeparatedByString:@"/"];
        if (![parts.firstObject isEqual:expectedRoot]) return invalid(error, @"Unexpected model folder.");
        for (NSString *part in parts) if (!part.length || [part isEqual:@"."] || [part isEqual:@".."])
            return invalid(error, @"Unsafe ZIP path component.");
        uint32_t mode=(external>>16)&S_IFMT;
        if ((mode && mode!=(directory?S_IFDIR:S_IFREG)) || (directory&&plain) || [seen containsObject:name.lowercaseString])
            return invalid(error, @"Unsafe or duplicate ZIP entry.");
        [seen addObject:name.lowercaseString];
        if (!bounds(local,30,centralStart) || u32(p+local)!=0x04034b50) return invalid(error, @"Malformed ZIP local header.");
        const uint8_t *l=p+local;
        uint16_t localName=u16(l+26), localExtra=u16(l+28);
        NSUInteger payload=(NSUInteger)local+30+localName+localExtra;
        if (u16(l+6)!=flags || u16(l+8)!=method || localName!=nameLen ||
            !bounds(local+30,localName,centralStart) || memcmp(l+30,nameData.bytes,nameLen) ||
            !bounds(payload,compressed,centralStart)) return invalid(error, @"ZIP header mismatch.");
        NSURL *dest=stage;
        for (NSString *part in parts) dest=[dest URLByAppendingPathComponent:part];
        if (directory) {
            if (![fm createDirectoryAtURL:dest withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:error]) return NO;
            continue;
        }
        expanded+=plain;
        if (![fm createDirectoryAtURL:dest.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:error]) return NO;
        NSMutableData *data=[NSMutableData dataWithLength:plain];
        if (method==0) {
            if (plain!=compressed) return invalid(error, @"ZIP size mismatch.");
            if (plain) memcpy(data.mutableBytes,p+payload,plain);
        } else {
            // Use one extra temporary output byte for valid zero-byte deflate streams.
            uint8_t dummy=0;
            z_stream stream={0};
            stream.next_in=(Bytef *)(p+payload); stream.avail_in=compressed;
            stream.next_out=plain?data.mutableBytes:&dummy; stream.avail_out=plain?plain:1;
            if (inflateInit2(&stream,-MAX_WBITS)!=Z_OK) return invalid(error, @"Unable to decompress pack.");
            int code=inflate(&stream,Z_FINISH);
            BOOL okay=(code==Z_STREAM_END && stream.total_out==plain && stream.total_in==compressed);
            inflateEnd(&stream);
            if (!okay) return invalid(error, @"Incomplete or oversized ZIP stream.");
        }
        if (crc32(0,data.bytes,(uInt)plain)!=crc) return invalid(error, @"ZIP integrity check failed.");
        if (![data writeToURL:dest options:NSDataWritingWithoutOverwriting error:error]) return NO;
    }
    if (offset!=eocd) return invalid(error, @"ZIP directory length mismatch.");
    return YES;
}
