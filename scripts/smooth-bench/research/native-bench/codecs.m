#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
int main(int argc, char **argv) { @autoreleasepool {
    printf("HW decode: h264=%d hevc=%d vp9(before reg)=%d av1=%d\n", VTIsHardwareDecodeSupported(kCMVideoCodecType_H264), VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC), VTIsHardwareDecodeSupported(kCMVideoCodecType_VP9), VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1));
    VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9);
    VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_AV1);
    printf("HW decode after supplemental registration: vp9=%d av1=%d\n", VTIsHardwareDecodeSupported(kCMVideoCodecType_VP9), VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1));
    NSArray *types = [AVURLAsset audiovisualTypes];
    printf("AVURLAsset types include webm: %d (video/webm MIME: %d)\n", [types containsObject:@"org.webmproject.webm"], [AVURLAsset isPlayableExtendedMIMEType:@"video/webm; codecs=\"vp9\""]);
    printf("isPlayableExtendedMIMEType mp4 vp09: %d, mp4 av01: %d\n", [AVURLAsset isPlayableExtendedMIMEType:@"video/mp4; codecs=\"vp09.00.10.08\""], [AVURLAsset isPlayableExtendedMIMEType:@"video/mp4; codecs=\"av01.0.08M.08\""]);
    for (NSString *name in @[@"vp9.webm", @"vp9.mp4", @"av1.mp4"]) {
        AVURLAsset *a = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:name] options:nil];
        dispatch_semaphore_t s = dispatch_semaphore_create(0);
        [a loadValuesAsynchronouslyForKeys:@[@"playable", @"tracks"] completionHandler:^{ dispatch_semaphore_signal(s); }];
        dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
        NSError *e = nil; AVKeyValueStatus st = [a statusOfValueForKey:@"tracks" error:&e];
        NSArray *vt = [a tracksWithMediaType:AVMediaTypeVideo];
        // try decoding the first frames with AVAssetReader
        int frames = -1; NSString *err = @"";
        if (vt.count) {
            AVAssetReader *r = [AVAssetReader assetReaderWithAsset:a error:&e];
            AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:vt[0] outputSettings:@{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)}];
            if ([r canAddOutput:o]) [r addOutput:o];
            if ([r startReading]) { frames = 0; CMSampleBufferRef sb; while ((sb = [o copyNextSampleBuffer])) { frames++; CFRelease(sb); } if (r.status == AVAssetReaderStatusFailed) err = r.error.localizedDescription; }
            else err = r.error.description;
        }
        printf("%s: tracksStatus=%ld playable=%d videoTracks=%lu decodedFrames=%d %s\n", name.UTF8String, (long)st, a.playable, (unsigned long)vt.count, frames, err.UTF8String);
    }
} return 0; }
