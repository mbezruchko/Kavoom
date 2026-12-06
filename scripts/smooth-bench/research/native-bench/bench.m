#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <CoreVideo/CoreVideo.h>
#include <mach/mach_time.h>

static double nowMs(void) { static mach_timebase_info_data_t tb; if (!tb.denom) mach_timebase_info(&tb); return (double)mach_absolute_time() * tb.numer / tb.denom / 1e6; }

static CVPixelBufferRef makeBuf(int w, int h, OSType fmt, int shift) {
    NSDictionary *a = @{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES };
    CVPixelBufferRef pb = NULL;
    CVReturn r = CVPixelBufferCreate(NULL, w, h, fmt, (__bridge CFDictionaryRef)a, &pb);
    if (r != kCVReturnSuccess) { printf("  CVPixelBufferCreate fmt %.4s failed %d\n", (char*)&fmt, r); return NULL; }
    CVPixelBufferLockBaseAddress(pb, 0);
    size_t planes = CVPixelBufferGetPlaneCount(pb); if (planes == 0) planes = 1;
    for (size_t p = 0; p < planes; p++) {
        uint8_t *base = CVPixelBufferIsPlanar(pb) ? CVPixelBufferGetBaseAddressOfPlane(pb, p) : CVPixelBufferGetBaseAddress(pb);
        size_t bpr = CVPixelBufferIsPlanar(pb) ? CVPixelBufferGetBytesPerRowOfPlane(pb, p) : CVPixelBufferGetBytesPerRow(pb);
        size_t hh = CVPixelBufferIsPlanar(pb) ? CVPixelBufferGetHeightOfPlane(pb, p) : CVPixelBufferGetHeight(pb);
        for (size_t y = 0; y < hh; y++) for (size_t x = 0; x < bpr; x++) {
            size_t xs = x + shift; base[y*bpr + x] = (uint8_t)(((xs*7) ^ (y*13) ^ ((xs/16+y/16)*29)) & 0xff);
        }
    }
    CVPixelBufferUnlockBaseAddress(pb, 0);
    return pb;
}

static void benchFRC(int w, int h, int nphase, VTFrameRateConversionConfigurationQualityPrioritization q) {
    VTFrameRateConversionConfiguration *cfg = [[VTFrameRateConversionConfiguration alloc] initWithFrameWidth:w frameHeight:h usePrecomputedFlow:NO qualityPrioritization:q revision:VTFrameRateConversionConfiguration.defaultRevision];
    if (!cfg) { printf("FRC %dx%d: config nil\n", w, h); return; }
    OSType fmt = (OSType)[cfg.frameSupportedPixelFormats.firstObject unsignedIntValue];
    VTFrameProcessor *proc = [VTFrameProcessor new]; NSError *err = nil;
    double t0 = nowMs();
    if (![proc startSessionWithConfiguration:cfg error:&err]) { printf("FRC start failed %s\n", err.description.UTF8String); return; }
    double tStart = nowMs() - t0;
    NSMutableArray *phases = [NSMutableArray array]; NSMutableArray *dst = [NSMutableArray array];
    for (int i = 1; i <= nphase; i++) { [phases addObject:@((float)i/(nphase+1))]; CVPixelBufferRef d = makeBuf(w,h,fmt,0); [dst addObject:[[VTFrameProcessorFrame alloc] initWithBuffer:d presentationTimeStamp:CMTimeMake(i, 120)]]; CVPixelBufferRelease(d); }
    CVPixelBufferRef bufs[6]; for (int i = 0; i < 6; i++) bufs[i] = makeBuf(w,h,fmt,i*8);
    int N = 24; double total = 0, worst = 0; int counted = 0;
    for (int i = 0; i < N; i++) {
        VTFrameProcessorFrame *s = [[VTFrameProcessorFrame alloc] initWithBuffer:bufs[i%6] presentationTimeStamp:CMTimeMake(i, 24)];
        VTFrameProcessorFrame *n = [[VTFrameProcessorFrame alloc] initWithBuffer:bufs[(i+1)%6] presentationTimeStamp:CMTimeMake(i+1, 24)];
        VTFrameRateConversionParameters *p = [[VTFrameRateConversionParameters alloc] initWithSourceFrame:s nextFrame:n opticalFlow:nil interpolationPhase:phases submissionMode:(i==0?VTFrameRateConversionParametersSubmissionModeRandom:VTFrameRateConversionParametersSubmissionModeSequential) destinationFrames:dst];
        double a = nowMs();
        if (![proc processWithParameters:p error:&err]) { printf("FRC process failed %s\n", err.description.UTF8String); break; }
        double d = nowMs() - a; if (i >= 4) { total += d; counted++; if (d > worst) worst = d; }
    }
    printf("FRC %dx%d q=%ld phases=%d fmt=%.4s: start %.0f ms, process avg %.1f ms, worst %.1f ms (per source frame)\n", w, h, (long)q, nphase, (char*)&fmt, tStart, counted? total/counted:0, worst);
    [proc endSession]; for (int i = 0; i < 6; i++) CVPixelBufferRelease(bufs[i]);
}

static void benchLLFI(int w, int h, int ninterp, int nphase) {
    VTLowLatencyFrameInterpolationConfiguration *cfg = [[VTLowLatencyFrameInterpolationConfiguration alloc] initWithFrameWidth:w frameHeight:h numberOfInterpolatedFrames:ninterp];
    if (!cfg) { printf("LLFI %dx%d: config nil\n", w, h); return; }
    OSType fmt = (OSType)[cfg.frameSupportedPixelFormats.firstObject unsignedIntValue];
    VTFrameProcessor *proc = [VTFrameProcessor new]; NSError *err = nil;
    double t0 = nowMs();
    if (![proc startSessionWithConfiguration:cfg error:&err]) { printf("LLFI %dx%d start failed %s\n", w, h, err.description.UTF8String); return; }
    double tStart = nowMs() - t0;
    NSMutableArray *phases = [NSMutableArray array]; NSMutableArray *dst = [NSMutableArray array];
    int avail = (1<<ninterp) - 1;
    for (int i = 1; i <= nphase; i++) { [phases addObject:@((float)i/(avail+1))]; CVPixelBufferRef d = makeBuf(w,h,fmt,0); [dst addObject:[[VTFrameProcessorFrame alloc] initWithBuffer:d presentationTimeStamp:CMTimeMake(i, 120)]]; CVPixelBufferRelease(d); }
    CVPixelBufferRef bufs[6]; for (int i = 0; i < 6; i++) bufs[i] = makeBuf(w,h,fmt,i*8);
    int N = 24; double total = 0, worst = 0; int counted = 0;
    for (int i = 0; i < N; i++) {
        VTFrameProcessorFrame *prev = [[VTFrameProcessorFrame alloc] initWithBuffer:bufs[i%6] presentationTimeStamp:CMTimeMake(i, 24)];
        VTFrameProcessorFrame *src = [[VTFrameProcessorFrame alloc] initWithBuffer:bufs[(i+1)%6] presentationTimeStamp:CMTimeMake(i+1, 24)];
        VTLowLatencyFrameInterpolationParameters *p = [[VTLowLatencyFrameInterpolationParameters alloc] initWithSourceFrame:src previousFrame:prev interpolationPhase:phases destinationFrames:dst];
        double a = nowMs();
        if (![proc processWithParameters:p error:&err]) { printf("LLFI %dx%d process failed %s\n", w, h, err.description.UTF8String); break; }
        double d = nowMs() - a; if (i >= 4) { total += d; counted++; if (d > worst) worst = d; }
    }
    printf("LLFI %dx%d interp=%d phases=%d fmt=%.4s: start %.0f ms, process avg %.1f ms, worst %.1f ms\n", w, h, ninterp, nphase, (char*)&fmt, tStart, counted? total/counted:0, worst);
    [proc endSession]; for (int i = 0; i < 6; i++) CVPixelBufferRelease(bufs[i]);
}

static void benchME(int w, int h) {
    VTMotionEstimationSessionRef s = NULL;
    OSStatus st = VTMotionEstimationSessionCreate(NULL, NULL, w, h, &s);
    if (st != noErr || !s) { printf("ME %dx%d create failed %d\n", w, h, (int)st); return; }
    CFDictionaryRef attrs = NULL; VTMotionEstimationSessionCopySourcePixelBufferAttributes(s, &attrs);
    OSType fmt = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    id pf = attrs ? ((__bridge NSDictionary*)attrs)[(id)kCVPixelBufferPixelFormatTypeKey] : nil;
    if ([pf isKindOfClass:NSNumber.class]) fmt = [pf unsignedIntValue]; else if ([pf isKindOfClass:NSArray.class]) fmt = [[pf firstObject] unsignedIntValue];
    CVPixelBufferRef bufs[6]; for (int i = 0; i < 6; i++) bufs[i] = makeBuf(w,h,fmt,i*8);
    int N = 24; double total = 0, worst = 0; int counted = 0; __block size_t mvw = 0, mvh = 0; __block OSType mvf = 0;
    for (int i = 0; i < N; i++) {
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        double a = nowMs();
        st = VTMotionEstimationSessionEstimateMotionVectors(s, bufs[i%6], bufs[(i+1)%6], 0, NULL, ^(OSStatus status, VTMotionEstimationInfoFlags f, CFDictionaryRef info, CVPixelBufferRef mv) { if (mv) { mvw = CVPixelBufferGetWidth(mv); mvh = CVPixelBufferGetHeight(mv); mvf = CVPixelBufferGetPixelFormatType(mv);} dispatch_semaphore_signal(sem); });
        if (st != noErr) { printf("ME estimate failed %d\n", (int)st); break; }
        dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
        double d = nowMs() - a; if (i >= 4) { total += d; counted++; if (d > worst) worst = d; }
    }
    printf("ME %dx%d fmt=%.4s: avg %.2f ms, worst %.2f ms, vectors %zux%zu fmt=%.4s\n", w, h, (char*)&fmt, counted?total/counted:0, worst, mvw, mvh, (char*)&mvf);
    VTMotionEstimationSessionInvalidate(s); CFRelease(s); if (attrs) CFRelease(attrs);
    for (int i = 0; i < 6; i++) CVPixelBufferRelease(bufs[i]);
}

int main(int argc, char **argv) { @autoreleasepool {
    printf("LLFI supported=%d maxDim(1)=%ld maxPix(1)=%ld maxDim(2)=%ld maxPix(2)=%ld\n", VTLowLatencyFrameInterpolationConfiguration.isSupported,
        (long)[VTLowLatencyFrameInterpolationConfiguration maximumDimensionForSpatialScaleFactor:1], (long)[VTLowLatencyFrameInterpolationConfiguration maximumPixelCountForSpatialScaleFactor:1],
        (long)[VTLowLatencyFrameInterpolationConfiguration maximumDimensionForSpatialScaleFactor:2], (long)[VTLowLatencyFrameInterpolationConfiguration maximumPixelCountForSpatialScaleFactor:2]);
    printf("FRC supported=%d\n", VTFrameRateConversionConfiguration.isSupported);
    NSString *mode = argc > 1 ? @(argv[1]) : @"all";
    if ([mode isEqual:@"all"] || [mode isEqual:@"me"]) { benchME(1920,1080); benchME(3840,2160); benchME(1280,720); }
    if ([mode isEqual:@"all"] || [mode isEqual:@"llfi"]) { benchLLFI(1280,720,1,1); benchLLFI(1280,720,2,3); benchLLFI(1920,1080,1,1); }
    if ([mode isEqual:@"all"] || [mode isEqual:@"frc"]) { benchFRC(1920,1080,1,VTFrameRateConversionConfigurationQualityPrioritizationNormal); benchFRC(1920,1080,4,VTFrameRateConversionConfigurationQualityPrioritizationNormal); benchFRC(3840,2160,1,VTFrameRateConversionConfigurationQualityPrioritizationNormal); }
} return 0; }
