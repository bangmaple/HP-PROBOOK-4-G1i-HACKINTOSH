// SPDX-License-Identifier: MIT
// venc_e2e --list [--lib L] | venc_e2e [--lib libintelxevenc.dylib] [--codec h264|hevc] [--size WxH] [--frames N] [--bitrate B] [--realtime] out.mov
// End-to-end check of a HARDWARE-REQUIRED VideoToolbox encode, the way vtcheck2 fails today (-12908):
//   1. (--lib) dlopen the encoder library and call IntelXeVEnc_Register (stand-in for the installed auto-registration);
//   2. VTCompressionSession with RequireHardwareAcceleratedVideoEncoder, N frames of a deterministic moving pattern;
//   3. the sample buffers go into a QuickTime movie (AVAssetWriter passthrough);
//   4. the movie is read back with AVAssetReader (decoded by VideoToolbox), every frame compared with its source (PSNR-Y).
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <CoreVideo/CoreVideo.h>
#include <dlfcn.h>
#include <unistd.h>
#include <math.h>

static int W = 1920, H = 1080, N = 120;
static NSMutableArray *g_samples;
static int g_errors;

static uint8_t pix_y(int t, int x, int y) {
	int bx = (t * 9) % (W - 128), by = (t * 5) % (H - 128);
	if (x >= bx && x < bx + 128 && y >= by && y < by + 128) return ((x / 16 + y / 16) & 1) ? 220 : 30;
	return (uint8_t)(16 + ((x + 3 * t) * 200 / W + (y * 19 / H) * 0) % 220 + ((x ^ y) & 7));
}
static void fill(CVPixelBufferRef pb, int t) {
	CVPixelBufferLockBaseAddress(pb, 0);
	uint8_t *Y = CVPixelBufferGetBaseAddressOfPlane(pb, 0); size_t ys = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
	uint8_t *C = CVPixelBufferGetBaseAddressOfPlane(pb, 1); size_t cs = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
	for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) Y[y * ys + x] = pix_y(t, x, y);
	for (int y = 0; y < H / 2; y++) for (int x = 0; x < W / 2; x++) { C[y * cs + 2 * x] = 128 + (x * 64 / W); C[y * cs + 2 * x + 1] = 128 - (y * 64 / H); }
	CVPixelBufferUnlockBaseAddress(pb, 0);
}
static void cb(void *r, void *s, OSStatus st, VTEncodeInfoFlags f, CMSampleBufferRef sb) {
	if (st || !sb) { g_errors++; return; }
	@synchronized (g_samples) { [g_samples addObject:(__bridge id)sb]; }
}

int main(int argc, char **argv) { @autoreleasepool {
	const char *lib = NULL, *codec = "h264", *out = NULL; long bitrate = 6000000; int realtime = 0, listonly = 0;
	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "--lib")) lib = argv[++i];
		else if (!strcmp(argv[i], "--list")) listonly = 1;
		else if (!strcmp(argv[i], "--codec")) codec = argv[++i];
		else if (!strcmp(argv[i], "--size")) sscanf(argv[++i], "%dx%d", &W, &H);
		else if (!strcmp(argv[i], "--frames")) N = atoi(argv[++i]);
		else if (!strcmp(argv[i], "--bitrate")) bitrate = atol(argv[++i]);
		else if (!strcmp(argv[i], "--realtime")) realtime = 1;
		else out = argv[i];
	}
	if (!out && !listonly) { fprintf(stderr, "usage: see source\n"); return 2; }
	// Bring the Metal device (XeMTLDriver + system ANV) up first and let it settle, and never exit while
	// VideoToolbox/XeMTL threads may still be initializing: the 12-15 04:51 panic (idr_remove in
	// drm_syncobj_destroy_ioctl) hit a run of this tool that returned right after VTCompressionSessionCreate failed.
	{ void *m = dlopen("/System/Library/Frameworks/Metal.framework/Metal", RTLD_NOW);
	  void *(*mk)(void) = m ? dlsym(m, "MTLCreateSystemDefaultDevice") : NULL;
	  if (mk) (void)mk();
	  sleep(3); }
	if (lib) {
		void *h = dlopen(lib, RTLD_NOW | RTLD_LOCAL);
		int (*reg)(void) = h ? dlsym(h, "IntelXeVEnc_Register") : NULL;
		printf("register: %d\n", reg ? reg() : -1);
	}
	if (listonly) {   // VideoToolbox's encoder list as this process sees it (after the Metal device and the settle above)
		CFArrayRef l = NULL; VTCopyVideoEncoderList(NULL, &l);
		for (CFIndex i = 0; l && i < CFArrayGetCount(l); i++) {
			NSDictionary *e = (__bridge NSDictionary *)CFArrayGetValueAtIndex(l, i);
			uint32_t t = [e[(id)kVTVideoEncoderList_CodecType] unsignedIntValue];
			printf("%c%c%c%c  %-52s hw=%d\n", t >> 24, t >> 16, t >> 8, t, [e[(id)kVTVideoEncoderList_EncoderID] UTF8String],
			       [e[(id)kVTVideoEncoderList_IsHardwareAccelerated] boolValue]);
		}
		if (l) CFRelease(l);
		sleep(2);
		return 0;
	}
	CMVideoCodecType ct = !strcmp(codec, "hevc") ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264;
	g_samples = [NSMutableArray array];
	NSDictionary *spec = @{ (id)kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: @YES };
	VTCompressionSessionRef cs = NULL;
	OSStatus st = VTCompressionSessionCreate(NULL, W, H, ct, (__bridge CFDictionaryRef)spec, NULL, NULL, cb, NULL, &cs);
	printf("%s %dx%d HW-required session: %d\n", codec, W, H, (int)st);
	if (st) { sleep(2); return 1; }
	CFStringRef eid = NULL; CFBooleanRef hw = NULL;
	VTSessionCopyProperty(cs, kVTCompressionPropertyKey_EncoderID, NULL, &eid);
	VTSessionCopyProperty(cs, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder, NULL, &hw);
	printf("encoder: %s hw=%d\n", eid ? CFStringGetCStringPtr(eid, kCFStringEncodingUTF8) : "?", hw == kCFBooleanTrue);
	VTSessionSetProperty(cs, kVTCompressionPropertyKey_AverageBitRate, (__bridge CFNumberRef)@(bitrate));
	VTSessionSetProperty(cs, kVTCompressionPropertyKey_ExpectedFrameRate, (__bridge CFNumberRef)@30);
	VTSessionSetProperty(cs, kVTCompressionPropertyKey_MaxKeyFrameInterval, (__bridge CFNumberRef)@60);
	if (realtime) { VTSessionSetProperty(cs, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue);
	                VTSessionSetProperty(cs, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse); }
	NSDictionary *pba = @{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{} };
	for (int t = 0; t < N; t++) {
		CVPixelBufferRef pb = NULL;
		CVPixelBufferCreate(NULL, W, H, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, (__bridge CFDictionaryRef)pba, &pb);
		fill(pb, t);
		st = VTCompressionSessionEncodeFrame(cs, pb, CMTimeMake(t, 30), CMTimeMake(1, 30), NULL, NULL, NULL);
		if (st) g_errors++;
		CVPixelBufferRelease(pb);
	}
	VTCompressionSessionCompleteFrames(cs, kCMTimeInvalid);
	VTCompressionSessionInvalidate(cs); CFRelease(cs);
	size_t bytes = 0;
	for (id s in g_samples) bytes += CMSampleBufferGetTotalSampleSize((__bridge CMSampleBufferRef)s);
	printf("encoded: %lu samples, %zu bytes (%.0f kbit/s), %d errors\n", (unsigned long)g_samples.count, bytes,
	       bytes * 8.0 * 30 / (g_samples.count ? g_samples.count : 1) / 1000, g_errors);
	if (!g_samples.count) return 1;

	// write the movie
	NSURL *url = [NSURL fileURLWithPath:@(out)];
	[[NSFileManager defaultManager] removeItemAtURL:url error:nil];
	NSError *err = nil;
	AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeQuickTimeMovie error:&err];
	CMFormatDescriptionRef fd = CMSampleBufferGetFormatDescription((__bridge CMSampleBufferRef)g_samples[0]);
	AVAssetWriterInput *in = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:nil sourceFormatHint:fd];
	[w addInput:in];
	[w startWriting]; [w startSessionAtSourceTime:kCMTimeZero];
	for (id s in g_samples) { while (!in.readyForMoreMediaData) usleep(1000); if (![in appendSampleBuffer:(__bridge CMSampleBufferRef)s]) g_errors++; }
	[in markAsFinished];
	dispatch_semaphore_t sem = dispatch_semaphore_create(0);
	[w finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(sem); }];
	dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
	printf("movie: %s status %ld %s\n", out, (long)w.status, w.error ? w.error.localizedDescription.UTF8String : "");

	// read it back, decoded, and compare
	AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
	AVAssetReader *r = [AVAssetReader assetReaderWithAsset:asset error:&err];
	AVAssetTrack *trk = [[asset tracksWithMediaType:AVMediaTypeVideo] firstObject];
	AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:trk
		outputSettings:@{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) }];
	[r addOutput:o]; [r startReading];
	int got = 0; double sum_mse = 0, worst = 1e9;
	CMSampleBufferRef sb;
	while ((sb = [o copyNextSampleBuffer])) {
		CVPixelBufferRef pb = CMSampleBufferGetImageBuffer(sb);
		int t = (int)llround(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sb)) * 30);
		if (pb) {
			CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
			const uint8_t *Y = CVPixelBufferGetBaseAddressOfPlane(pb, 0); size_t ys = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
			double se = 0;
			for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) { int d = Y[y * ys + x] - pix_y(t, x, y); se += d * d; }
			CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
			double mse = se / (W * H), psnr = mse > 0 ? 10 * log10(255.0 * 255.0 / mse) : 99;
			sum_mse += mse; if (psnr < worst) worst = psnr; got++;
		}
		CFRelease(sb);
	}
	double avg = got ? 10 * log10(255.0 * 255.0 / (sum_mse / got > 0 ? sum_mse / got : 1e-9)) : 0;
	printf("readback: %d/%d frames decoded (reader status %ld), PSNR-Y avg %.2f dB, worst %.2f dB\n", got, N, (long)r.status, avg, worst);
	int ok = got == N && !g_errors && worst > 30 && hw == kCFBooleanTrue;
	printf("RESULT %s\n", ok ? "PASS" : "FAIL");
	sleep(2);
	return ok ? 0 : 1;
} }
