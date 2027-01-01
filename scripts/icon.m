// Draw an original pulse mark. This macOS build utility is not part of the iOS app.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>

static void DrawIcon(NSString *path, size_t side) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL,side,side,8,side*4,space,kCGImageAlphaNoneSkipLast);
    NSCAssert(c,@"bitmap allocation failed");
    CGContextScaleCTM(c,side/128.0,side/128.0);
    const CGFloat stops[] = {.035,.09,.16,1, .03,.225,.26,1};
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space,stops,NULL,2);
    CGContextDrawLinearGradient(c,gradient,CGPointMake(64,0),CGPointMake(64,128),0);
    CGGradientRelease(gradient);
    CGContextSetLineWidth(c,1);
    CGContextSetRGBStrokeColor(c,.50,.94,.85,.14);
    for (int i=16; i<=112; i+=16) {
        CGContextMoveToPoint(c,8,i); CGContextAddLineToPoint(c,120,i);
        CGContextMoveToPoint(c,i,8); CGContextAddLineToPoint(c,i,120);
    }
    CGContextStrokePath(c);
    CGContextSetLineJoin(c,kCGLineJoinRound); CGContextSetLineCap(c,kCGLineCapRound);
    const CGPoint line[] = {{14,60},{32,60},{45,96},{63,30},{78,80},{89,60},{108,60}};
    CGContextSetRGBStrokeColor(c,.27,1,.81,.14);
    CGContextSetLineWidth(c,15);
    CGContextAddLines(c,line,sizeof(line)/sizeof(*line)); CGContextStrokePath(c);
    CGContextSetRGBStrokeColor(c,.28,.96,.76,1);
    CGContextSetLineWidth(c,7);
    CGContextAddLines(c,line,sizeof(line)/sizeof(*line)); CGContextStrokePath(c);
    CGContextSetRGBFillColor(c,.92,1,.97,1);
    CGContextFillEllipseInRect(c,CGRectMake(102,54,12,12));
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],
                                      CFSTR("public.png"),1,NULL);
    NSCAssert(dest,@"cannot create PNG");
    CGImageDestinationAddImage(dest,image,NULL);
    NSCAssert(CGImageDestinationFinalize(dest),@"cannot finalize PNG");
    CFRelease(dest); CGImageRelease(image); CGContextRelease(c); CGColorSpaceRelease(space);
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return 2;
        NSString *dir = [NSString stringWithUTF8String:argv[1]];
        for (NSNumber *n in @[@29,@40,@60])
            for (int scale=2; scale<=3; scale++)
                DrawIcon([dir stringByAppendingPathComponent:[NSString stringWithFormat:@"Activity%@@%dx.png",n,scale]],
                         n.unsignedIntegerValue*scale);
        DrawIcon(@"build/Activity-Icon.png",1024);
    }
    return 0;
}
