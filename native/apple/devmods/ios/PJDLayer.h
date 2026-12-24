#import <Foundation/Foundation.h>

/* The layers Mods/current names, each checked file by file. Keys are the ones current uses: layer (songs),
 * scenes, costumes, resources. A kind it does not name has no entry.
 * When any of them fails, returns nil and sets reason. */
NSDictionary<NSString *, NSString *> *pjd_device_layers(NSString *mods, NSString *base, NSString **reason);
