#import <Foundation/Foundation.h>
__attribute__((constructor))
static void BGQuietEntry(void) {
    // no UI, no timer, no il2cpp
}
