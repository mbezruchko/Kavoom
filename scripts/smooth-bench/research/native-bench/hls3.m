#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <mach/mach_time.h>
int main(int argc, char **argv) { @autoreleasepool {
    VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9);
    NSString *u = [[NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:nil] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:[NSURL URLWithString:u]];
    item.preferredMaximumResolution = CGSizeMake(3840, 2160);
    item.preferredPeakBitRate = 0;
    item.preferredForwardBufferDuration = 5;
    AVPlayerItemVideoOutput *out = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), (id)kCVPixelBufferIOSurfacePropertiesKey: @{}}];
    [item addOutput:out];
    AVPlayer *p = [AVPlayer playerWithPlayerItem:item];
    p.muted = YES; 
    double t0 = CACurrentMediaTime(); double firstFrame = 0; int frames = 0; CMTime last = kCMTimeInvalid; size_t w = 0, h = 0; double maxGap = 0, lastWall = 0, leadSum = 0, leadMin = 9; int leadN = 0, ptsSkips = 0;
    [p play];
    while (CACurrentMediaTime() - t0 < 14) {
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.004]];
        CMTime it = [out itemTimeForHostTime:CACurrentMediaTime() + atof(argv[2])];
        if ([out hasNewPixelBufferForItemTime:it]) {
            CMTime disp; CVPixelBufferRef pb = [out copyPixelBufferForItemTime:it itemTimeForDisplay:&disp];
            if (pb) { double now = CACurrentMediaTime(); if (!firstFrame) firstFrame = now - t0; else if (now - t0 > firstFrame + 2.0 && now - lastWall > maxGap) maxGap = now - lastWall; if (now - t0 > firstFrame + 2.0 && CMTIME_IS_VALID(last)) { double d = CMTimeGetSeconds(disp) - CMTimeGetSeconds(last); if (d > 0.025) ptsSkips++; } lastWall = now; frames++; w = CVPixelBufferGetWidth(pb); h = CVPixelBufferGetHeight(pb); CVPixelBufferRelease(pb); last = disp; double lead = CMTimeGetSeconds(disp) - CMTimeGetSeconds(item.currentTime); if (frames > 60) { leadSum += lead; leadN++; if (lead < leadMin) leadMin = lead; } }
        }
    }
    AVPlayerItemAccessLogEvent *ev = item.accessLog.events.lastObject;
    printf("status=%ld error=%s firstFrame=%.2fs frames=%d lastSize=%zux%zu presentationSize=%.0fx%.0f itemTime=%.2f indicatedBitrate=%.0f observedBitrate=%.0f droppedVideoFrames=%ld maxFrameGap(after first)=%.0fms\n", (long)item.status, item.error.localizedDescription.UTF8String ?: "-", firstFrame, frames, w, h, item.presentationSize.width, item.presentationSize.height, CMTimeGetSeconds(item.currentTime), ev.indicatedBitrate, ev.observedBitrate, (long)ev.numberOfDroppedVideoFrames, maxGap*1000);
    printf("after first 2 s: max wall gap %.0f ms, PTS steps > 25 ms: %d\n", maxGap*1000, ptsSkips); printf("lookahead asked %.0f ms: buffer PTS minus player currentTime avg %.1f ms, min %.1f ms (n=%d)\n", atof(argv[2])*1000, leadN ? leadSum/leadN*1000 : 0, leadMin*1000, leadN); for (AVPlayerItemTrack *t in item.tracks) { CMFormatDescriptionRef fd = (__bridge CMFormatDescriptionRef)t.assetTrack.formatDescriptions.firstObject; FourCharCode c = fd ? CMFormatDescriptionGetMediaSubType(fd) : 0; printf(" track %s codec=%.4s fps=%.1f\n", t.assetTrack.mediaType.UTF8String, (char*)&c, t.currentVideoFrameRate); }
    for (AVPlayerItemAccessLogEvent *e in item.accessLog.events) printf(" access: indicated=%.0f switchBitrate=%.0f\n", e.indicatedBitrate, e.switchBitrate);
} return 0; }
