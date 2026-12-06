// vtprobe: can VideoToolbox interpolate frames here, how big, how fast.
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <CoreVideo/CoreVideo.h>

static CVPixelBufferRef makeBuffer(NSDictionary *attrs, int w, int h, int shift) {
    OSType fmt = [attrs[(id)kCVPixelBufferPixelFormatTypeKey] isKindOfClass:[NSArray class]]
        ? [[(NSArray *)attrs[(id)kCVPixelBufferPixelFormatTypeKey] firstObject] unsignedIntValue]
        : [attrs[(id)kCVPixelBufferPixelFormatTypeKey] unsignedIntValue];
    NSMutableDictionary *a = [attrs mutableCopy];
    a[(id)kCVPixelBufferPixelFormatTypeKey] = @(fmt);
    a[(id)kCVPixelBufferWidthKey] = @(w);
    a[(id)kCVPixelBufferHeightKey] = @(h);
    if (!a[(id)kCVPixelBufferIOSurfacePropertiesKey]) a[(id)kCVPixelBufferIOSurfacePropertiesKey] = @{};
    CVPixelBufferRef pb = NULL;
    CVReturn r = CVPixelBufferCreate(NULL, w, h, fmt, (__bridge CFDictionaryRef)a, &pb);
    if (r != kCVReturnSuccess) { printf("  CVPixelBufferCreate failed %d fmt %.4s\n", r, (char *)&fmt); return NULL; }
    CVPixelBufferLockBaseAddress(pb, 0);
    size_t planes = CVPixelBufferGetPlaneCount(pb);
    for (size_t p = 0; p < (planes ? planes : 1); p++) {
        uint8_t *base = planes ? CVPixelBufferGetBaseAddressOfPlane(pb, p) : CVPixelBufferGetBaseAddress(pb);
        size_t bpr = planes ? CVPixelBufferGetBytesPerRowOfPlane(pb, p) : CVPixelBufferGetBytesPerRow(pb);
        size_t ph = planes ? CVPixelBufferGetHeightOfPlane(pb, p) : CVPixelBufferGetHeight(pb);
        for (size_t y = 0; y < ph; y++) for (size_t x = 0; x < bpr; x++) base[y * bpr + x] = (uint8_t)(((x + shift) / 8 + y / 8) % 2 ? 200 : 40);
    }
    CVPixelBufferUnlockBaseAddress(pb, 0);
    return pb;
}

static void lowLatency(int w, int h, int k) {
    VTLowLatencyFrameInterpolationConfiguration *cfg = [[VTLowLatencyFrameInterpolationConfiguration alloc] initWithFrameWidth:w frameHeight:h numberOfInterpolatedFrames:k];
    if (!cfg) { printf("LL %dx%d: config nil\n", w, h); return; }
    VTFrameProcessor *proc = [VTFrameProcessor new];
    NSError *err = nil;
    if (![proc startSessionWithConfiguration:cfg error:&err]) { printf("LL %dx%d: start failed %s\n", w, h, err.description.UTF8String); return; }
    NSDictionary *src = cfg.sourcePixelBufferAttributes, *dst = cfg.destinationPixelBufferAttributes;
    CVPixelBufferRef a = makeBuffer(src, w, h, 0), b = makeBuffer(src, w, h, 12), d = makeBuffer(dst, w, h, 0);
    if (!a || !b || !d) return;
    VTFrameProcessorFrame *fa = [[VTFrameProcessorFrame alloc] initWithBuffer:a presentationTimeStamp:CMTimeMake(0, 24)];
    VTFrameProcessorFrame *fb = [[VTFrameProcessorFrame alloc] initWithBuffer:b presentationTimeStamp:CMTimeMake(1, 24)];
    VTFrameProcessorFrame *fd = [[VTFrameProcessorFrame alloc] initWithBuffer:d presentationTimeStamp:CMTimeMake(1, 48)];
    double best = 1e9, sum = 0; int n = 0;
    for (int i = 0; i < 25; i++) {
        VTLowLatencyFrameInterpolationParameters *par = [[VTLowLatencyFrameInterpolationParameters alloc] initWithSourceFrame:(i % 2 ? fa : fb) previousFrame:(i % 2 ? fb : fa) interpolationPhase:@[@0.5] destinationFrames:@[fd]];
        if (!par) { printf("LL params nil\n"); return; }
        CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
        if (![proc processWithParameters:par error:&err]) { printf("LL %dx%d: process failed %s\n", w, h, err.description.UTF8String); return; }
        double ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000;
        if (i >= 5) { best = MIN(best, ms); sum += ms; n++; }
    }
    printf("LL %dx%d k=%d: one in-between frame %.2f ms avg, %.2f best (src fmt %s)\n", w, h, k, sum / n, best, [[src[(id)kCVPixelBufferPixelFormatTypeKey] description] UTF8String]);
    [proc endSession];
}

static void rateConversion(int w, int h, VTFrameRateConversionConfigurationQualityPrioritization q) {
    VTFrameRateConversionConfiguration *cfg = [[VTFrameRateConversionConfiguration alloc] initWithFrameWidth:w frameHeight:h usePrecomputedFlow:NO qualityPrioritization:q revision:VTFrameRateConversionConfiguration.defaultRevision];
    if (!cfg) { printf("FRC %dx%d: config nil\n", w, h); return; }
    VTFrameProcessor *proc = [VTFrameProcessor new];
    NSError *err = nil;
    if (![proc startSessionWithConfiguration:cfg error:&err]) { printf("FRC %dx%d: start failed %s\n", w, h, err.description.UTF8String); return; }
    NSDictionary *src = cfg.sourcePixelBufferAttributes, *dst = cfg.destinationPixelBufferAttributes;
    CVPixelBufferRef a = makeBuffer(src, w, h, 0), b = makeBuffer(src, w, h, 12), d = makeBuffer(dst, w, h, 0);
    if (!a || !b || !d) return;
    VTFrameProcessorFrame *fa = [[VTFrameProcessorFrame alloc] initWithBuffer:a presentationTimeStamp:CMTimeMake(0, 24)];
    VTFrameProcessorFrame *fb = [[VTFrameProcessorFrame alloc] initWithBuffer:b presentationTimeStamp:CMTimeMake(1, 24)];
    VTFrameProcessorFrame *fd = [[VTFrameProcessorFrame alloc] initWithBuffer:d presentationTimeStamp:CMTimeMake(1, 48)];
    double best = 1e9, sum = 0; int n = 0;
    for (int i = 0; i < 15; i++) {
        VTFrameRateConversionParameters *par = [[VTFrameRateConversionParameters alloc] initWithSourceFrame:(i % 2 ? fb : fa) nextFrame:(i % 2 ? fa : fb) opticalFlow:nil interpolationPhase:@[@0.5] submissionMode:VTFrameRateConversionParametersSubmissionModeSequential destinationFrames:@[fd]];
        if (!par) { printf("FRC params nil\n"); return; }
        CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
        if (![proc processWithParameters:par error:&err]) { printf("FRC %dx%d: process failed %s\n", w, h, err.description.UTF8String); return; }
        double ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000;
        if (i >= 3) { best = MIN(best, ms); sum += ms; n++; }
    }
    printf("FRC(q=%ld) %dx%d: one in-between frame %.2f ms avg, %.2f best\n", (long)q, w, h, sum / n, best);
    [proc endSession];
}

static void flow(int w, int h) {
    VTOpticalFlowConfiguration *cfg = [[VTOpticalFlowConfiguration alloc] initWithFrameWidth:w frameHeight:h qualityPrioritization:VTOpticalFlowConfigurationQualityPrioritizationNormal revision:VTOpticalFlowConfigurationRevision1];
    if (!cfg) { printf("FLOW %dx%d: config nil\n", w, h); return; }
    VTFrameProcessor *proc = [VTFrameProcessor new];
    NSError *err = nil;
    if (![proc startSessionWithConfiguration:cfg error:&err]) { printf("FLOW %dx%d: start failed %s\n", w, h, err.description.UTF8String); return; }
    NSDictionary *src = cfg.sourcePixelBufferAttributes, *dst = cfg.destinationPixelBufferAttributes;
    CVPixelBufferRef a = makeBuffer(src, w, h, 0), b = makeBuffer(src, w, h, 12);
    NSMutableDictionary *dd = [dst mutableCopy];
    CVPixelBufferRef f1 = makeBuffer(dd, w, h, 0), f2 = makeBuffer(dd, w, h, 0);
    if (!a || !b || !f1 || !f2) return;
    VTFrameProcessorFrame *fa = [[VTFrameProcessorFrame alloc] initWithBuffer:a presentationTimeStamp:CMTimeMake(0, 24)];
    VTFrameProcessorFrame *fb = [[VTFrameProcessorFrame alloc] initWithBuffer:b presentationTimeStamp:CMTimeMake(1, 24)];
    VTFrameProcessorOpticalFlow *of = [[VTFrameProcessorOpticalFlow alloc] initWithForwardFlow:f1 backwardFlow:f2];
    double best = 1e9, sum = 0; int n = 0;
    for (int i = 0; i < 15; i++) {
        VTOpticalFlowParameters *par = [[VTOpticalFlowParameters alloc] initWithSourceFrame:(i % 2 ? fb : fa) nextFrame:(i % 2 ? fa : fb) submissionMode:VTOpticalFlowParametersSubmissionModeSequential destinationOpticalFlow:of];
        CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
        if (![proc processWithParameters:par error:&err]) { printf("FLOW %dx%d: process failed %s\n", w, h, err.description.UTF8String); return; }
        double ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000;
        if (i >= 3) { best = MIN(best, ms); sum += ms; n++; }
    }
    printf("FLOW %dx%d: forward+backward flow %.2f ms avg, %.2f best (flow %zux%zu)\n", w, h, sum / n, best, CVPixelBufferGetWidth(f1), CVPixelBufferGetHeight(f1));
    [proc endSession];
}

int main(void) {
    @autoreleasepool {
        printf("LowLatencyFrameInterpolation supported: %d\n", VTLowLatencyFrameInterpolationConfiguration.isSupported);
        if (@available(macOS 27.0, *)) {
            printf("  max dimension (scale 1): %ld, max pixels: %ld\n", (long)[VTLowLatencyFrameInterpolationConfiguration maximumDimensionForSpatialScaleFactor:1], (long)[VTLowLatencyFrameInterpolationConfiguration maximumPixelCountForSpatialScaleFactor:1]);
            printf("  max dimension (scale 2): %ld, max pixels: %ld\n", (long)[VTLowLatencyFrameInterpolationConfiguration maximumDimensionForSpatialScaleFactor:2], (long)[VTLowLatencyFrameInterpolationConfiguration maximumPixelCountForSpatialScaleFactor:2]);
        }
        printf("FrameRateConversion supported: %d\n", VTFrameRateConversionConfiguration.isSupported);
        lowLatency(1280, 720, 1);
        lowLatency(1600, 900, 1);
        lowLatency(1920, 1080, 1);
        lowLatency(1920, 1080, 3);
        flow(960, 540);
        flow(1280, 720);
        flow(1920, 1080);
    }
    return 0;
}
