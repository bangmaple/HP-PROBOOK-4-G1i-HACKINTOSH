// camfmt: list the capture formats each camera advertises (no session, no frames)
#import <AVFoundation/AVFoundation.h>
int main(void) { @autoreleasepool {
  AVCaptureDeviceDiscoverySession *s = [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:@[AVCaptureDeviceTypeBuiltInWideAngleCamera, AVCaptureDeviceTypeExternal] mediaType:AVMediaTypeVideo position:AVCaptureDevicePositionUnspecified];
  for (AVCaptureDevice *d in s.devices) { printf("%s\n", d.localizedName.UTF8String);
    for (AVCaptureDeviceFormat *f in d.formats) { CMFormatDescriptionRef fd = f.formatDescription; FourCharCode t = CMFormatDescriptionGetMediaSubType(fd); CMVideoDimensions dm = CMVideoFormatDescriptionGetDimensions(fd);
      double mx = 0; for (AVFrameRateRange *r in f.videoSupportedFrameRateRanges) if (r.maxFrameRate > mx) mx = r.maxFrameRate;
      printf("  %c%c%c%c %dx%d %.0ffps\n", t>>24, t>>16, t>>8, t, dm.width, dm.height, mx); } }
}}
