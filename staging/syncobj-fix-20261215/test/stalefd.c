/* stalefd: the libdrm stand-in bug without Vulkan. A syncobj sync_file export leaves a table entry {stand-in fd,
 * DRM fd number, syncobj handle}. After the app closes the stand-in and the DRM fd, a new DRM open often gets the same
 * fd number. The next export/lookup drops the stale entry and libdrm 536e644b destroys the old handle on the NEW file:
 * either "not allocated" (EINVAL, kernel idr_remove guard) or, worse, a live syncobj of the new file.
 * Usage: stalefd [iterations]  (exit 0 = no wrong-file destroy seen) */
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <xf86drm.h>

static int alive(int fd, uint32_t h)
{
    return drmSyncobjWait(fd, &h, 1, 0, DRM_SYNCOBJ_WAIT_FLAGS_WAIT_ALL, NULL) == 0;
}

int main(int argc, char **argv)
{
    int iters = argc > 1 ? atoi(argv[1]) : 20, lost = 0, reused = 0, i;
    const char *node = "/dev/dri/renderD128";

    for (i = 0; i < iters; i++) {
        uint32_t a1, b1, b2, b3;
        int sfd = -1, sfd2 = -1, A, B;

        A = open(node, O_RDWR | O_CLOEXEC);
        if (A < 0) { perror("open A"); return 2; }
        if (drmSyncobjCreate(A, DRM_SYNCOBJ_CREATE_SIGNALED, &a1)) { perror("create a1"); return 2; }
        if (drmSyncobjExportSyncFile(A, a1, &sfd)) { perror("export A"); return 2; }  /* libdrm makes handle 2 on A */
        close(sfd);
        close(A);                                     /* device destroyed: A's syncobjs are gone with the file */
        B = open(node, O_RDWR | O_CLOEXEC);           /* new device: same fd number as A in practice */
        if (B < 0) { perror("open B"); return 2; }
        if (B == A) reused++;
        /* even iterations: the new file has live handles 1..3 (silent wrong destroy); odd: only handle 1 (EINVAL) */
        drmSyncobjCreate(B, DRM_SYNCOBJ_CREATE_SIGNALED, &b1);
        if ((i & 1) == 0) {
            drmSyncobjCreate(B, DRM_SYNCOBJ_CREATE_SIGNALED, &b2);
            drmSyncobjCreate(B, DRM_SYNCOBJ_CREATE_SIGNALED, &b3);
        }
        if (drmSyncobjExportSyncFile(B, b1, &sfd2)) { perror("export B"); return 2; }  /* scans and drops stale entries */
        if ((i & 1) == 0) {
            if (!alive(B, b1) || !alive(B, b2) || !alive(B, b3)) {
                lost++;
                fprintf(stderr, "iter %d: a live syncobj of the NEW DRM file was destroyed (b1 %d b2 %d b3 %d)\n",
                        i, alive(B, b1), alive(B, b2), alive(B, b3));
            }
        }
        close(sfd2);
        close(B);
    }
    /* regression: while the DRM file is still open, a closed stand-in's syncobj must still be destroyed (no leak) */
    {
        uint32_t c1, h;
        int C = open(node, O_RDWR | O_CLOEXEC), s1, s2, kept;
        drmSyncobjCreate(C, DRM_SYNCOBJ_CREATE_SIGNALED, &c1);
        drmSyncobjExportSyncFile(C, c1, &s1);          /* libdrm makes handle c1+1 on C for the stand-in */
        h = c1 + 1;
        kept = alive(C, h);
        close(s1);
        drmSyncobjExportSyncFile(C, c1, &s2);          /* drops the closed stand-in: must destroy handle h on C */
        if (!kept || alive(C, h)) {
            lost++;
            fprintf(stderr, "same-open: stand-in syncobj %u %s\n", h, kept ? "leaked (not destroyed)" : "missing");
        } else
            printf("same-open: closed stand-in's syncobj destroyed on its own DRM file (no leak)\n");
        close(s2);
        close(C);
    }
    printf("stalefd: %d iterations, DRM fd number reused %d times, live syncobjs lost on the new file: %d\n",
           iters, reused, lost);
    return lost ? 1 : 0;
}
