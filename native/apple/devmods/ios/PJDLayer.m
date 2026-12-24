#import "PJDLayer.h"
#import <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <sys/stat.h>

static NSDictionary *readObject(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    id object = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [object isKindOfClass:NSDictionary.class] ? object : nil;
}

static NSString *fileHash(NSString *path) {
    NSInputStream *stream = [NSInputStream inputStreamWithFileAtPath:path];
    if (!stream) return nil;
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    uint8_t block[32768], hash[CC_SHA256_DIGEST_LENGTH];
    [stream open];
    NSInteger n;
    while ((n = [stream read:block maxLength:sizeof block]) > 0)
        CC_SHA256_Update(&ctx, block, (CC_LONG)n);
    [stream close];
    if (n < 0) return nil;
    CC_SHA256_Final(hash, &ctx);
    NSMutableString *result = [NSMutableString stringWithCapacity:sizeof(hash) * 2];
    for (size_t i = 0; i < sizeof hash; ++i) [result appendFormat:@"%02x", hash[i]];
    return result;
}

static NSString *checkFiles(NSString *root, NSDictionary *files) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableSet *remaining = [NSMutableSet setWithArray:files.allKeys];
    NSString *extra = nil;
    for (NSString *name in [fm enumeratorAtPath:root]) {
        if ([name isEqual:@"layer.json"]) continue;
        NSString *path = [root stringByAppendingPathComponent:name];
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        if ([attrs[NSFileType] isEqual:NSFileTypeDirectory]) continue;
        NSDictionary *record = files[name];
        if (!record) {
            if (!extra) extra = name;
            continue;
        }
        if (![record isKindOfClass:NSDictionary.class] ||
            ![attrs[NSFileType] isEqual:NSFileTypeRegular] ||
            ![attrs[NSFileSize] isEqual:record[@"bytes"]] ||
            ![fileHash(path) isEqual:record[@"sha256"]])
            return [NSString stringWithFormat:@"文件不符：%@", name];
        [remaining removeObject:name];
    }
    if (remaining.count) return [NSString stringWithFormat:@"文件不符：%@", remaining.anyObject];
    if (extra) return [NSString stringWithFormat:@"多余的文件：%@", extra];
    return nil;
}

static NSString *checkLayer(NSString *mods, NSString *base, NSDictionary *part, NSString **root) {
    if (![part isKindOfClass:NSDictionary.class]) return @"current 无法读取";
    NSString *layer = part[@"layer"];
    NSString *manifest = part[@"manifest"];
    if (![layer isKindOfClass:NSString.class] || ![manifest isKindOfClass:NSString.class])
        return @"current 无法读取";
    *root = [[mods stringByAppendingPathComponent:@"Layers"] stringByAppendingPathComponent:layer];
    NSString *file = [*root stringByAppendingPathComponent:@"layer.json"];
    if (![fileHash(file) isEqual:manifest]) return @"layer.json 与记录的摘要不符";
    NSDictionary *doc = readObject(file);
    NSDictionary *files = doc[@"files"];
    if (![doc[@"format"] isEqual:@"pjdios-device-layer/1"] || ![files isKindOfClass:NSDictionary.class])
        return @"设备层的格式不符";
    if (![doc[@"base"] isEqual:base]) return @"设备层与安装包不匹配";
    return checkFiles(*root, files);
}

NSDictionary<NSString *, NSString *> *pjd_device_layers(NSString *mods, NSString *base, NSString **reason) {
    *reason = nil;
    NSString *current = [mods stringByAppendingPathComponent:@"current"];
    struct stat info;
    if (lstat(current.fileSystemRepresentation, &info) && errno == ENOENT) return nil;
    NSDictionary *record = readObject(current);
    if (!record) {
        *reason = @"current 无法读取";
        return nil;
    }
    NSMutableDictionary *layers = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"layer", @"scenes", @"costumes", @"resources"]) {
        if (!record[key]) continue;
        NSDictionary *part = [key isEqual:@"layer"] ? record : record[key];
        NSString *root;
        NSString *error = checkLayer(mods, base, part, &root);
        if (error) {
            NSDictionary *prefix = @{@"layer": @"", @"scenes": @"场景层：",
                                     @"costumes": @"衣装层：", @"resources": @"资源层："};
            *reason = [prefix[key] stringByAppendingString:error];
            return nil;
        }
        layers[key] = root;
    }
    return layers;
}
