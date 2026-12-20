#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <dispatch/dispatch.h>
static UIWindow *gTestWindow;
__attribute__((constructor))
static void BGTestEntry(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIWindowScene *scene = nil;
            for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
                if ([s isKindOfClass:[UIWindowScene class]] && s.activationState == UISceneActivationStateForegroundActive) {
                    scene = (UIWindowScene *)s;
                    break;
                }
            }
            UIWindow *w = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
            w.frame = UIScreen.mainScreen.bounds;
            w.windowLevel = UIWindowLevelAlert + 100;
            w.backgroundColor = [UIColor clearColor];
            w.userInteractionEnabled = NO;
            UIViewController *vc = [[UIViewController alloc] init];
            vc.view.backgroundColor = [UIColor clearColor];
            UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(40, 120, 320, 70)];
            l.text = @"BG TEST OK";
            l.textColor = [UIColor redColor];
            l.font = [UIFont boldSystemFontOfSize:28];
            l.backgroundColor = [UIColor blackColor];
            l.textAlignment = NSTextAlignmentCenter;
            [vc.view addSubview:l];
            w.rootViewController = vc;
            w.hidden = NO;
            gTestWindow = w;
        });
    });
}
