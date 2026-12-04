//
//  test_core.c — tests of MRPICore on synthetic images (runs on any platform):
//      cc -O2 -std=c11 -I Sources Tests/test_core.c Sources/MRPICore.c -lm -o test_core && ./test_core
//

#include "MRPICore.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures = 0;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL: "); printf(__VA_ARGS__); printf("\n"); } \
                              else { printf("ok:   "); printf(__VA_ARGS__); printf("\n"); } } while (0)

static double gauss(void)
{
    double u = (rand() + 1.0) / (RAND_MAX + 2.0), v = (rand() + 1.0) / (RAND_MAX + 2.0);
    return sqrt(-2 * log(u)) * cos(2 * M_PI * v);
}

static void testOutline(void)
{
    long w = 60, h = 50;
    unsigned char *m = calloc(w * h, 1);
    long cnt = 0;
    for (long y = 0; y < h; y++)
        for (long x = 0; x < w; x++)
            if (hypot(x + 0.5 - 30, (y + 0.5 - 25) * 1.3) < 18) { m[y * w + x] = 1; cnt++; }
    MRPt *pts;
    int n = MRTraceOutline(m, w, h, &pts);
    double a = MRPolygonArea(pts, n);
    CHECK(fabs(a - cnt) < 1e-9, "outline area %.1f equals pixel count %ld (%d corners)", a, cnt, n);
    int k = MRSimplifyClosed(pts, n, 0.6);
    double b = MRPolygonArea(pts, k);
    CHECK(fabs(b - cnt) / cnt < 0.03, "simplified outline (%d points) area %.1f within 3%% of %ld", k, b, cnt);
    free(pts);

    // L-shape with a diagonal-only neighbour: the neighbour is not part of the 4-connected outline.
    memset(m, 0, w * h);
    for (int y = 5; y < 15; y++) for (int x = 5; x < 10; x++) m[y * w + x] = 1;
    for (int y = 10; y < 15; y++) for (int x = 10; x < 20; x++) m[y * w + x] = 1;
    m[15 * w + 20] = 1;
    n = MRTraceOutline(m, w, h, &pts);
    a = MRPolygonArea(pts, n);
    CHECK(fabs(a - 100) < 1e-9, "L-shape outline area %.0f = 100, diagonal pixel excluded", a);
    free(pts);
    free(m);
}

// A left–right symmetric "head" in its own frame (x' left–right).
static double headValue(double x, double y, double z)
{
    double v = 0;
    double r = (x * x) / (70.0 * 70) + (y * y) / (90.0 * 90) + (z * z) / (75.0 * 75);
    if (r < 1) v += 300;
    if (r < 0.85) v += 300;
    struct { double x, y, z, s, a; } blobs[] = {
        {0, -40, 20, 12, 400}, {0, 30, -10, 9, -350}, {25, 10, 15, 10, 300}, {-25, 10, 15, 10, 300},
        {30, -30, -25, 8, -250}, {-30, -30, -25, 8, -250}, {0, 0, -40, 10, 250}, {15, 50, 30, 7, 300}, {-15, 50, 30, 7, 300}};
    for (unsigned i = 0; i < sizeof blobs / sizeof blobs[0]; i++) {
        double dx = x - blobs[i].x, dy = y - blobs[i].y, dz = z - blobs[i].z;
        v += blobs[i].a * exp(-(dx * dx + dy * dy + dz * dz) / (2 * blobs[i].s * blobs[i].s));
    }
    return v;
}

static void testMidsagittal(void)
{
    double yaw = 6.0 * M_PI / 180, roll = -4.0 * M_PI / 180, shift = 3.0;
    // Head frame axes in world coordinates: rotate about z by yaw, then about y by roll.
    MRVec ex = MRUnit(MRV(cos(yaw) * cos(roll), sin(yaw) * cos(roll), sin(roll)));
    MRVec ey = MRUnit(MRSub(MRV(-sin(yaw), cos(yaw), 0), MRScale(ex, MRDot(ex, MRV(-sin(yaw), cos(yaw), 0)))));
    MRVec ez = MRCross(ex, ey);
    MRVec centre = MRV(shift, -2, 4);
    long nx = 96, ny = 110, nz = 90;
    double sp = 2.0;
    float *vol = malloc(sizeof(float) * nx * ny * nz);
    MRVec origin = MRV(-(nx - 1) * sp / 2, -(ny - 1) * sp / 2, -(nz - 1) * sp / 2);
    for (long k = 0; k < nz; k++)
        for (long j = 0; j < ny; j++)
            for (long i = 0; i < nx; i++) {
                MRVec p = MRSub(MRAdd(origin, MRV(i * sp, j * sp, k * sp)), centre);
                vol[(k * ny + j) * nx + i] = (float)(headValue(MRDot(p, ex), MRDot(p, ey), MRDot(p, ez)) + 10 * gauss());
            }
    MRVolume v;
    MRVolumeInit(&v, vol, nx, ny, nz, origin, MRV(sp, 0, 0), MRV(0, sp, 0), MRV(0, 0, sp));
    MRVec c = MRVolumeCentroid(&v);
    MRMidPlane mp;
    int ok = MRFindMidsagittal(&v, c, &mp);
    double angle = acos(fmin(1, fabs(MRDot(mp.n, ex)))) * 180 / M_PI;
    double offset = MRDot(mp.n, centre) - mp.d;
    CHECK(ok && angle < 1.0, "midsagittal normal within 1° (%.2f°, score %.3f)", angle, mp.score);
    CHECK(ok && fabs(offset) < 1.0, "midsagittal plane within 1 mm (%.2f mm)", offset);

    // Resampling: the mid-plane image equals the head function on its midline.
    MRVec row, col;
    MRSagittalAxes(mp.n, &row, &col);
    CHECK(row.y > 0.9 && col.z < -0.9, "sagittal axes: row posterior (%.2f), col inferior (%.2f)", row.y, col.z);
    MRPlane pl = MRPlaneCentred(MRSub(c, MRScale(mp.n, MRDot(mp.n, c) - mp.d)), row, col, 160, 1.0);
    float *img = malloc(sizeof(float) * pl.w * pl.h);
    MRResample(&v, &pl, img);
    MRPt q = {pl.w / 2.0 + 0.3, pl.h / 2.0 - 7.2};
    MRVec w = MRPlaneTo3D(&pl, q);
    double dist;
    MRPt back = MRPlaneFrom3D(&pl, w, &dist);
    CHECK(fabs(back.x - q.x) < 1e-9 && fabs(back.y - q.y) < 1e-9 && fabs(dist) < 1e-9, "plane ROI point ↔ world round trip");
    free(img);
    free(vol);
}

// Midsagittal phantom, coordinates in mm (x posterior, y inferior).
static int gStalk = 0;
static int gLeaky = 0;   // tissue bridges across the aqueduct and to a mammillary body   // above the tegmentum: 1 = a 4 mm stalk instead of the wide diencephalon

static int inside(double x, double y)
{
    double ex = (x - 75) / 14, ey = (y - 100) / 13;
    if (ex * ex + ey * ey <= 1) return 1;                         // pons
    if (x >= 68 && x <= 84 && y >= 74 && y <= 87) return 1;       // tegmentum, 13 mm high
    if (!gStalk && x >= 55 && x <= 95 && y >= 50 && y < 74) return 1;   // diencephalon, wider, above it
    if (gStalk && x >= 72 && x <= 76 && y >= 50 && y < 74) return 1;    // or a thin stalk
    if (x >= 87 && x <= 93 && y >= 75 && y <= 87) return 1;       // tectum, behind a 3 mm aqueduct
    if (gLeaky && x >= 84 && x <= 87 && y >= 78 && y <= 81) return 1;   // aqueduct bridged (partial volume)
    if (gLeaky) { double ex = (x - 62) / 3.5, ey = (y - 76) / 3.5; if (ex * ex + ey * ey <= 1) return 1; }   // mammillary body
    if (gLeaky && x >= 64 && x <= 68 && y >= 75 && y <= 78) return 1;   // its neck to the tegmentum
    if (x >= 70 && x <= 82 && y >= 113 && y <= 140) return 1;     // medulla
    double cx = (x - 112) / 18, cy = (y - 105) / 22;
    if (cx * cx + cy * cy <= 1) return 1;                         // cerebellum, 3 mm behind the pons
    if (y >= 92 && y <= 92.8 && x >= 88 && x <= 95) return 1;     // 0.8 mm bridge (velum-like)
    return 0;
}

static double gAngle = 0;   // phantom rotation (radians) about (110, 110) mm

static void rot(double x, double y, double *rx, double *ry)
{
    double c = cos(gAngle), s = sin(gAngle);
    *rx = 110 + c * (x - 110) - s * (y - 110);
    *ry = 110 + s * (x - 110) + c * (y - 110);
}

static void testBrainstem(double angleDeg)
{
    gAngle = angleDeg * M_PI / 180;
    printf("-- brainstem phantom rotated %.0f°\n", angleDeg);
    double sp = 0.8;
    long w = 220, h = 220;
    float *img = malloc(sizeof(float) * w * h);
    for (long y = 0; y < h; y++)
        for (long x = 0; x < w; x++) {
            // 3×3 supersampling for partial volume at the borders.
            double f = 0;
            for (int a = 0; a < 3; a++) for (int b = 0; b < 3; b++)
                { double qx, qy; gAngle = -gAngle; rot((x + (a + 0.5) / 3) * sp, (y + (b + 0.5) / 3) * sp, &qx, &qy); gAngle = -gAngle;
                  f += inside(qx, qy); }
            img[y * w + x] = (float)(100 + 500 * f / 9 + 15 * gauss());
        }
    MRImage im = {img, w, h, sp, sp};
    // The three lines and two seeds the user places (mm → ROI coordinates = mm / spacing).
    double src[8][2] = {{64, 87}, {94, 87}, {64, 113}, {90, 113}, {60, 74}, {96, 74}, {74, 100}, {76, 81}};
    MRPt P[8];
    for (int i = 0; i < 8; i++) { double qx, qy; rot(src[i][0], src[i][1], &qx, &qy); P[i].x = qx / sp; P[i].y = qy / sp; }
    MRLine upper = {P[1], P[0]}, lower = {P[2], P[3]}, top = {P[4], P[5]};
    MRPt ponsSeed = P[6], midSeed = P[7];
    CHECK(MRClassifySeed(&im, ponsSeed, upper, lower, &top) == 1 && MRClassifySeed(&im, midSeed, upper, lower, &top) == 2 && MRClassifySeed(&im, midSeed, upper, lower, NULL) == 2,
          "seeds classified as pons and midbrain");
    MRPt outside = {P[0].x, P[0].y - 30 / sp};
    CHECK(MRClassifySeed(&im, outside, upper, lower, &top) == 0, "a seed above the top line belongs to neither");

    unsigned char *mask = malloc(w * h);
    MRLine limits[3] = {upper, lower, top};
    char msg[200];
    double thr;
    long n = MRGrowLimited(&im, ponsSeed, limits, 3, -1, 0.5, mask, &thr, msg, sizeof msg);
    double ponsArea = n * sp * sp, ponsTrue = M_PI * 14 * 13;
    CHECK(fabs(ponsArea - ponsTrue) / ponsTrue < 0.05, "pons grown between the lines: %.0f mm² ≈ %.0f (cerebellum and velum excluded)", ponsArea, ponsTrue);
    MRLine fl;
    int ok = MRFloorFromPons(&im, mask, upper, lower, &top, &fl);
    double fdx = (fl.b.x - fl.a.x) * sp, fdy = (fl.b.y - fl.a.y) * sp;
    double fang = fabs(atan2(fdx, fdy) * 180 / M_PI + angleDeg);
    if (fang > 90) fang = fabs(180 - fang);
    double fax, fay; gAngle = -gAngle; rot(fl.a.x * sp, fl.a.y * sp, &fax, &fay); gAngle = -gAngle;
    CHECK(ok && fang < 25 && fax > 80, "fourth-ventricle floor fitted behind the pons (tilt %.1f°, x %.1f mm)", fang, fax);
    MRPt *pts;
    int np = MRTraceOutline(mask, w, h, &pts);
    CHECK(fabs(MRPolygonArea(pts, np) - n) < 1e-6, "mask outline matches its pixel count");
    free(pts);

    n = MRGrowLimited(&im, midSeed, limits, 3, -1, 0.5, mask, &thr, msg, sizeof msg);
    double midArea = n * sp * sp, midTrue = 16.0 * 13;
    if (!gLeaky) CHECK(fabs(midArea - midTrue) / midTrue < 0.10, "midbrain grown below the top line: %.0f mm² ≈ %.0f (tectum excluded)", midArea, midTrue);

    // Without the top line the midbrain leaks into the diencephalon: the lines do the limiting.
    n = MRGrowLimited(&im, midSeed, limits, 2, -1, 0.5, mask, &thr, msg, sizeof msg);
    CHECK(n * sp * sp > 1.5 * midTrue, "without the top line the midbrain would leak (%.0f mm²)", n * sp * sp);

    // A higher threshold shrinks the region (partial-volume border pixels drop out).
    long nLow = MRGrowLimited(&im, ponsSeed, limits, 3, -1, 0.3, mask, &thr, msg, sizeof msg);
    long nHigh = MRGrowLimited(&im, ponsSeed, limits, 3, -1, 0.8, mask, &thr, msg, sizeof msg);
    CHECK(nHigh < nLow, "threshold slider: %ld px at 30 %% > %ld px at 80 %%", nLow, nHigh);

    // Finite lines (3 mm past their ends) give the same regions here: CSF separates them beyond.
    n = MRGrowLimited(&im, ponsSeed, limits, 3, 3.0, 0.5, mask, &thr, msg, sizeof msg);
    CHECK(fabs(n * sp * sp - ponsTrue) / ponsTrue < 0.05, "pons with finite lines: %.0f mm²", n * sp * sp);
    n = MRGrowLimited(&im, midSeed, limits, 3, 3.0, 0.5, mask, &thr, msg, sizeof msg);
    if (!gLeaky) CHECK(fabs(n * sp * sp - midTrue) / midTrue < 0.10, "midbrain with finite lines: %.0f mm²", n * sp * sp);

    // A seed in CSF is refused.
    MRPt csfSeed = {P[0].x - 6 / sp, P[0].y + 6 / sp};
    n = MRGrowLimited(&im, csfSeed, limits, 3, -1, 0.5, mask, &thr, msg, sizeof msg);
    CHECK(n == 0 && strlen(msg) > 0, "seed in CSF refused: %s", msg);
    free(mask);
    free(img);
}

// A line drawn across part of a block: as an infinite line it cuts off what lies beyond its end
// (the front of the pons beyond the superior pontine notch, in the real case); as a finite line it
// does not.
static void testFiniteLines(void)
{
    long w = 120, h = 120;
    double sp = 0.5;
    float *img = malloc(sizeof(float) * w * h);
    for (long y = 0; y < h; y++)
        for (long x = 0; x < w; x++) {
            double xm = (x + 0.5) * sp, ym = (y + 0.5) * sp;
            // Tissue: a 30 × 30 mm block, with a CSF notch from the left edge to x = 12 mm along y = 15 mm.
            int in = xm >= 10 && xm <= 40 && ym >= 10 && ym <= 40 && !(xm < 22 && fabs(ym - 15) < 1.0);
            img[y * w + x] = (float)(in ? 600 : 100) + 8 * gauss();
        }
    MRImage im = {img, w, h, sp, sp};
    // A tilted line from the end of the notch (22, 15) to (40, 5): extended to the left, it falls
    // through the tissue below the notch.
    MRLine line = {{22 / sp, 15 / sp}, {40 / sp, 5 / sp}};
    MRPt seed = {30 / sp, 30 / sp};
    unsigned char *mask = malloc(w * h);
    char msg[200]; double thr;
    long inf = MRGrowLimited(&im, seed, &line, 1, -1, 0.5, mask, &thr, msg, sizeof msg);
    long fin = MRGrowLimited(&im, seed, &line, 1, 3.0, 0.5, mask, &thr, msg, sizeof msg);
    // Tissue below the notch and the line: x 10–40, y from the notch/line down to 40.
    CHECK((fin - inf) * sp * sp > 25, "finite line keeps tissue beyond its end: %.0f mm² vs %.0f mm² as an infinite line", fin * sp * sp, inf * sp * sp);
    MRPt above = {35 / sp, 6 / sp};
    CHECK(MRSegmentSide(&im, line, 3.0, above) == -MRSegmentSide(&im, line, 3.0, seed), "points across the line are on opposite sides");
    MRPt beyond = {12 / sp, 18 / sp};
    CHECK(MRSegmentSide(&im, line, 3.0, beyond) == 0, "a point 10 mm beyond the line's end is not limited");
    free(mask); free(img);
}

// A pons whose floor (posterior border) is straight and tilted 11.3° (x = 86 + 0.2·(y − 100) mm),
// with the edge bulging 4 mm backwards in its top part, as towards the superior medullary velum.
static void testFloor(void)
{
    long w = 200, h = 200;
    double sp = 0.8;
    unsigned char *mask = calloc(w * h, 1);
    float *img = calloc(w * h, sizeof(float));
    for (long y = 0; y < h; y++)
        for (long x = 0; x < w; x++) {
            double xm = (x + 0.5) * sp, ym = (y + 0.5) * sp;
            double ex = (xm - 75) / 16, ey = (ym - 100) / 13;
            double floorX = 86 + 0.2 * (ym - 100) + (ym < 93 ? 4 : 0);
            if (ex * ex + ey * ey <= 1 && xm <= floorX) mask[y * w + x] = 1;
        }
    MRImage im = {img, w, h, sp, sp};
    MRLine upper = {{62 / sp, 87 / sp}, {92 / sp, 87 / sp}}, lower = {{62 / sp, 113 / sp}, {90 / sp, 113 / sp}};
    MRLine fl;
    int ok = MRFloorFromPons(&im, mask, upper, lower, NULL, &fl);
    double dx = (fl.b.x - fl.a.x) * sp, dy = (fl.b.y - fl.a.y) * sp;
    double slope = dx / dy;                                         // mm posterior per mm down
    double xAt100 = fl.a.x * sp + slope * (100 - fl.a.y * sp);
    CHECK(ok && fabs(atan(slope) - atan(0.2)) * 180 / M_PI < 2.0, "floor tilt %.1f° (true 11.3°), top bulge ignored", atan(slope) * 180 / M_PI);
    CHECK(ok && fabs(xAt100 - 86.0) < 1.0, "floor position at mid-pons %.1f mm (true 86.0)", xAt100);
    free(mask); free(img);
}

static void testSnap(void)
{
    long w = 100, h = 40;
    double sp = 0.5;
    float *img = malloc(sizeof(float) * w * h);
    for (long y = 0; y < h; y++)
        for (long x = 0; x < w; x++) {
            double xm = (x + 0.5) * sp;
            double f = (xm >= 20 && xm <= 24) ? 1 : 0;    // a 4 mm bright band (peduncle)
            img[y * w + x] = (float)(150 + 450 * f + 8 * gauss());
        }
    MRImage im = {img, w, h, sp, sp};
    MRPt a = {19.0 / sp, 10}, b = {25.3 / sp, 10};
    int moved = MRSnapLine(&im, &a, &b, 1, 2.0);
    double len = (b.x - a.x) * sp;
    CHECK(moved == 2 && fabs(len - 4.0) < 0.5, "bright band snapped: width %.2f mm (true 4.0)", len);

    for (long y = 0; y < h; y++)
        for (long x = 0; x < w; x++) {
            double xm = (x + 0.5) * sp;
            double f = (xm >= 15 && xm <= 22) ? 0 : 1;    // a 7 mm dark band (third ventricle)
            img[y * w + x] = (float)(120 + 400 * f + 8 * gauss());
        }
    a.x = 16.2 / sp; b.x = 23.5 / sp;
    moved = MRSnapLine(&im, &a, &b, 0, 2.0);
    len = (b.x - a.x) * sp;
    CHECK(moved == 2 && fabs(len - 7.0) < 0.5, "dark band snapped: width %.2f mm (true 7.0)", len);
    free(img);
}

static void testIndices(void)
{
    MRMeasures m = {520, 95, 9.5, 3.4, 6.5, 38.0};
    double mrpi = MRComputeMRPI(&m), mrpi2 = MRComputeMRPI2(&m);
    CHECK(fabs(mrpi - (520.0 / 95) * (9.5 / 3.4)) < 1e-9, "MRPI = %.2f", mrpi);
    CHECK(fabs(mrpi2 - mrpi * 6.5 / 38) < 1e-9, "MRPI 2.0 = %.2f", mrpi2);
    m.scp = NAN;
    CHECK(isnan(MRComputeMRPI(&m)), "MRPI missing without SCP");
}

int main(void)
{
    srand(7);
    testOutline();
    testIndices();
    testSnap();
    testBrainstem(0);
    testBrainstem(20);
    testBrainstem(-15);
    testFiniteLines();
    testFloor();
    testMidsagittal();
    printf("\n%s (%d failure%s)\n", failures ? "FAILED" : "ALL PASSED", failures, failures == 1 ? "" : "s");
    return failures ? 1 : 0;
}
