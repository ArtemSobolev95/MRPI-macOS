//
//  MRPICore.c — image processing for the MRPI plugin (see MRPICore.h).
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//

#include "MRPICore.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

#pragma mark - Vectors

MRVec MRV(double x, double y, double z) { MRVec v = {x, y, z}; return v; }
MRVec MRAdd(MRVec a, MRVec b) { return MRV(a.x + b.x, a.y + b.y, a.z + b.z); }
MRVec MRSub(MRVec a, MRVec b) { return MRV(a.x - b.x, a.y - b.y, a.z - b.z); }
MRVec MRScale(MRVec a, double s) { return MRV(a.x * s, a.y * s, a.z * s); }
double MRDot(MRVec a, MRVec b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
MRVec MRCross(MRVec a, MRVec b) { return MRV(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x); }
double MRNorm(MRVec a) { return sqrt(MRDot(a, a)); }
MRVec MRUnit(MRVec a) { double n = MRNorm(a); return n > 0 ? MRScale(a, 1.0 / n) : a; }

static MRPt MRP(double x, double y) { MRPt p = {x, y}; return p; }

#pragma mark - Volume

int MRVolumeInit(MRVolume *v, const float *data, long nx, long ny, long nz,
                 MRVec origin, MRVec ax, MRVec ay, MRVec az)
{
    memset(v, 0, sizeof(*v));
    v->data = data; v->nx = nx; v->ny = ny; v->nz = nz;
    v->origin = origin; v->ax = ax; v->ay = ay; v->az = az;
    // A single slice: give it a nominal thickness along the normal.
    if (nz < 2 || MRNorm(az) == 0) v->az = MRScale(MRUnit(MRCross(ax, ay)), 1.0);
    double m[9] = {v->ax.x, v->ay.x, v->az.x,
                   v->ax.y, v->ay.y, v->az.y,
                   v->ax.z, v->ay.z, v->az.z};
    double det = m[0] * (m[4] * m[8] - m[5] * m[7]) - m[1] * (m[3] * m[8] - m[5] * m[6]) + m[2] * (m[3] * m[7] - m[4] * m[6]);
    if (fabs(det) < 1e-12 || nx < 1 || ny < 1 || nz < 1 || !data) return 0;
    double id = 1.0 / det;
    v->inv[0] = (m[4] * m[8] - m[5] * m[7]) * id;
    v->inv[1] = (m[2] * m[7] - m[1] * m[8]) * id;
    v->inv[2] = (m[1] * m[5] - m[2] * m[4]) * id;
    v->inv[3] = (m[5] * m[6] - m[3] * m[8]) * id;
    v->inv[4] = (m[0] * m[8] - m[2] * m[6]) * id;
    v->inv[5] = (m[2] * m[3] - m[0] * m[5]) * id;
    v->inv[6] = (m[3] * m[7] - m[4] * m[6]) * id;
    v->inv[7] = (m[1] * m[6] - m[0] * m[7]) * id;
    v->inv[8] = (m[0] * m[4] - m[1] * m[3]) * id;
    return 1;
}

MRVec MRVolumeWorld(const MRVolume *v, double i, double j, double k)
{
    return MRAdd(v->origin, MRAdd(MRScale(v->ax, i), MRAdd(MRScale(v->ay, j), MRScale(v->az, k))));
}

static inline float MRVoxel(const MRVolume *v, long i, long j, long k)
{
    return v->data[(k * v->ny + j) * v->nx + i];
}

float MRVolumeSample(const MRVolume *v, MRVec p, int *outside)
{
    MRVec d = MRSub(p, v->origin);
    double fi = v->inv[0] * d.x + v->inv[1] * d.y + v->inv[2] * d.z;
    double fj = v->inv[3] * d.x + v->inv[4] * d.y + v->inv[5] * d.z;
    double fk = v->inv[6] * d.x + v->inv[7] * d.y + v->inv[8] * d.z;
    if (v->nz == 1) {
        if (fabs(fk) > 0.5) { if (outside) *outside = 1; return 0; }
        fk = 0;
    }
    if (fi < -0.5 || fj < -0.5 || fk < -0.5 || fi > v->nx - 0.5 || fj > v->ny - 0.5 || fk > v->nz - 0.5) {
        if (outside) *outside = 1;
        return 0;
    }
    if (fi < 0) fi = 0;
    if (fj < 0) fj = 0;
    if (fk < 0) fk = 0;
    if (fi > v->nx - 1) fi = v->nx - 1;
    if (fj > v->ny - 1) fj = v->ny - 1;
    if (fk > v->nz - 1) fk = v->nz - 1;
    long i0 = (long)fi, j0 = (long)fj, k0 = (long)fk;
    long i1 = i0 + 1 < v->nx ? i0 + 1 : i0, j1 = j0 + 1 < v->ny ? j0 + 1 : j0, k1 = k0 + 1 < v->nz ? k0 + 1 : k0;
    double a = fi - i0, b = fj - j0, c = fk - k0;
    double c00 = MRVoxel(v, i0, j0, k0) * (1 - a) + MRVoxel(v, i1, j0, k0) * a;
    double c10 = MRVoxel(v, i0, j1, k0) * (1 - a) + MRVoxel(v, i1, j1, k0) * a;
    double c01 = MRVoxel(v, i0, j0, k1) * (1 - a) + MRVoxel(v, i1, j0, k1) * a;
    double c11 = MRVoxel(v, i0, j1, k1) * (1 - a) + MRVoxel(v, i1, j1, k1) * a;
    double c0 = c00 * (1 - b) + c10 * b, c1 = c01 * (1 - b) + c11 * b;
    if (outside) *outside = 0;
    float r = (float)(c0 * (1 - c) + c1 * c);
    return isfinite(r) ? r : 0;
}

MRVec MRVolumeCentroid(const MRVolume *v)
{
    long step = 2;
    double sum = 0; long n = 0;
    for (long k = 0; k < v->nz; k += step)
        for (long j = 0; j < v->ny; j += step)
            for (long i = 0; i < v->nx; i += step) {
                float x = MRVoxel(v, i, j, k);
                if (isfinite(x)) { sum += x; n++; }
            }
    double mean = n ? sum / n : 0;
    double wsum = 0, ci = 0, cj = 0, ck = 0;
    for (long k = 0; k < v->nz; k += step)
        for (long j = 0; j < v->ny; j += step)
            for (long i = 0; i < v->nx; i += step) {
                float x = MRVoxel(v, i, j, k);
                if (isfinite(x) && x > mean) { wsum += x; ci += x * i; cj += x * j; ck += x * k; }
            }
    if (wsum <= 0) return MRVolumeWorld(v, (v->nx - 1) / 2.0, (v->ny - 1) / 2.0, (v->nz - 1) / 2.0);
    return MRVolumeWorld(v, ci / wsum, cj / wsum, ck / wsum);
}

MRVec MRPlaneNormal(const MRPlane *p) { return MRUnit(MRCross(p->row, p->col)); }

void MRResample(const MRVolume *v, const MRPlane *plane, float *out)
{
    for (long j = 0; j < plane->h; j++) {
        MRVec rowStart = MRAdd(plane->origin, MRScale(plane->col, j * plane->sy));
        for (long i = 0; i < plane->w; i++)
            out[j * plane->w + i] = MRVolumeSample(v, MRAdd(rowStart, MRScale(plane->row, i * plane->sx)), NULL);
    }
}

MRVec MRPlaneTo3D(const MRPlane *p, MRPt pt)
{
    return MRAdd(p->origin, MRAdd(MRScale(p->row, (pt.x - 0.5) * p->sx), MRScale(p->col, (pt.y - 0.5) * p->sy)));
}

MRPt MRPlaneFrom3D(const MRPlane *p, MRVec v, double *distance)
{
    MRVec d = MRSub(v, p->origin);
    if (distance) *distance = MRDot(d, MRPlaneNormal(p));
    return MRP(MRDot(d, p->row) / p->sx + 0.5, MRDot(d, p->col) / p->sy + 0.5);
}

MRPlane MRPlaneCentred(MRVec centre, MRVec row, MRVec col, double fov, double spacing)
{
    MRPlane p;
    p.row = MRUnit(row); p.col = MRUnit(col);
    p.sx = p.sy = spacing;
    p.w = p.h = (long)ceil(fov / spacing);
    if (p.w < 16) p.w = p.h = 16;
    double half = (p.w - 1) * spacing / 2.0;
    p.origin = MRSub(centre, MRAdd(MRScale(p.row, half), MRScale(p.col, half)));
    return p;
}

#pragma mark - Midsagittal plane

void MRSagittalAxes(MRVec n, MRVec *row, MRVec *col)
{
    // row: posterior (+y) made perpendicular to n; col: inferior (−z) perpendicular to both.
    MRVec post = MRV(0, 1, 0);
    MRVec r = MRSub(post, MRScale(n, MRDot(post, n)));
    if (MRNorm(r) < 0.3) r = MRSub(MRV(0, 0, -1), MRScale(n, -n.z));
    r = MRUnit(r);
    MRVec c = MRUnit(MRCross(n, r));          // n × posterior
    if (c.z > 0) c = MRScale(c, -1);           // towards inferior
    *row = r; *col = c;
}

typedef struct { MRVec *pts; long n; } MRSampleSet;

static MRVec MRNormalFromAngles(double yawDeg, double rollDeg)
{
    return MRUnit(MRV(1.0, tan(yawDeg * M_PI / 180.0), tan(rollDeg * M_PI / 180.0)));
}

// Pearson correlation between the samples and their mirror images in the plane n·p = d.
static double MRSymmetryScore(const MRVolume *v, const MRSampleSet *s, MRVec n, double d)
{
    double sa = 0, sb = 0, saa = 0, sbb = 0, sab = 0;
    long cnt = 0;
    for (long i = 0; i < s->n; i++) {
        MRVec p = s->pts[i];
        double dist = MRDot(n, p) - d;
        if (dist < 2.0) continue;                        // one side only, away from the plane
        MRVec q = MRSub(p, MRScale(n, 2.0 * dist));
        int o1 = 0, o2 = 0;
        float a = MRVolumeSample(v, p, &o1);
        float b = MRVolumeSample(v, q, &o2);
        if (o1 || o2) continue;
        sa += a; sb += b; saa += (double)a * a; sbb += (double)b * b; sab += (double)a * b; cnt++;
    }
    if (cnt < 200) return -2;
    double ma = sa / cnt, mb = sb / cnt;
    double va = saa / cnt - ma * ma, vb = sbb / cnt - mb * mb;
    if (va <= 0 || vb <= 0) return -2;
    return (sab / cnt - ma * mb) / sqrt(va * vb);
}

int MRFindMidsagittal(const MRVolume *v, MRVec centre, MRMidPlane *out)
{
    // Sample points on both sides of the centre: a 5 mm grid within 65 mm (y, z) and 4–56 mm (x).
    MRSampleSet s;
    long cap = 27 * 27 * 28;
    s.pts = (MRVec *)malloc(sizeof(MRVec) * (size_t)cap);
    s.n = 0;
    for (int a = -13; a <= 13; a++)
        for (int b = -13; b <= 13; b++)
            for (int t = -14; t <= 14; t++) {
                if (t == 0) continue;
                if (s.n < cap) s.pts[s.n++] = MRAdd(centre, MRV(t * 4.0, a * 5.0, b * 5.0));
            }

    double bestYaw = 0, bestRoll = 0, bestOff = 0, best = -3;
    struct { double angleRange, angleStep, offRange, offStep; } passes[3] = {
        {15.0, 3.0, 20.0, 2.0}, {3.0, 1.0, 3.0, 1.0}, {1.0, 0.25, 1.0, 0.25}};
    for (int pass = 0; pass < 3; pass++) {
        double cy = bestYaw, cr = bestRoll, co = bestOff;
        double ar = passes[pass].angleRange, as = passes[pass].angleStep;
        double orr = passes[pass].offRange, os = passes[pass].offStep;
        for (double yaw = cy - ar; yaw <= cy + ar + 1e-9; yaw += as)
            for (double roll = cr - ar; roll <= cr + ar + 1e-9; roll += as) {
                MRVec n = MRNormalFromAngles(yaw, roll);
                for (double off = co - orr; off <= co + orr + 1e-9; off += os) {
                    double score = MRSymmetryScore(v, &s, n, MRDot(n, centre) + off);
                    if (score > best) { best = score; bestYaw = yaw; bestRoll = roll; bestOff = off; }
                }
            }
    }
    free(s.pts);
    if (best < -1) return 0;
    out->n = MRNormalFromAngles(bestYaw, bestRoll);
    out->d = MRDot(out->n, centre) + bestOff;
    out->score = best;
    return 1;
}

#pragma mark - 2D images

float MRImageSample(const MRImage *im, MRPt p)
{
    double fx = p.x - 0.5, fy = p.y - 0.5;
    if (fx < 0) fx = 0;
    if (fy < 0) fy = 0;
    if (fx > im->w - 1) fx = im->w - 1;
    if (fy > im->h - 1) fy = im->h - 1;
    long x0 = (long)fx, y0 = (long)fy;
    long x1 = x0 + 1 < im->w ? x0 + 1 : x0, y1 = y0 + 1 < im->h ? y0 + 1 : y0;
    double a = fx - x0, b = fy - y0;
    const float *I = im->img;
    double top = I[y0 * im->w + x0] * (1 - a) + I[y0 * im->w + x1] * a;
    double bot = I[y1 * im->w + x0] * (1 - a) + I[y1 * im->w + x1] * a;
    return (float)(top * (1 - b) + bot * b);
}

static int MRCompareFloat(const void *a, const void *b)
{
    float x = *(const float *)a, y = *(const float *)b;
    return (x > y) - (x < y);
}

static float MRPercentile(float *v, long n, double q)
{
    if (n <= 0) return NAN;
    qsort(v, (size_t)n, sizeof(float), MRCompareFloat);
    long i = (long)floor(q * (n - 1) + 0.5);
    if (i < 0) i = 0;
    if (i >= n) i = n - 1;
    return v[i];
}

#pragma mark - Outlines

int MRTraceOutline(const unsigned char *mask, long w, long h, MRPt **out)
{
    *out = NULL;
    long sx = -1, sy = -1;
    for (long y = 0; y < h && sx < 0; y++)
        for (long x = 0; x < w; x++)
            if (mask[y * w + x]) { sx = x; sy = y; break; }
    if (sx < 0) return 0;
#define MRIN(px, py) ((px) >= 0 && (py) >= 0 && (px) < w && (py) < h && mask[(py) * w + (px)])
    // Walk along pixel edges with the region on the right (screen coordinates, y down).
    static const int dx[4] = {1, 0, -1, 0}, dy[4] = {0, 1, 0, -1};   // right, down, left, up
    long cx = sx, cy = sy;
    int dir = 0;
    long cap = 1024, n = 0;
    MRPt *pts = (MRPt *)malloc(sizeof(MRPt) * (size_t)cap);
    long guard = 4 * (w + 1) * (h + 1) + 8;
    do {
        if (n == cap) { cap *= 2; pts = (MRPt *)realloc(pts, sizeof(MRPt) * (size_t)cap); }
        pts[n++] = MRP((double)cx, (double)cy);
        cx += dx[dir]; cy += dy[dir];
        // Pixels ahead of the corner: right-ahead and left-ahead of the direction of travel.
        int r = (dir + 1) & 3, l = (dir + 3) & 3;
        // Pixel whose centre is corner + 0.5·d + 0.5·side has its top-left corner at:
        long rax = cx + (dx[dir] + dx[r] - 1) / 2, ray = cy + (dy[dir] + dy[r] - 1) / 2;
        long lax = cx + (dx[dir] + dx[l] - 1) / 2, lay = cy + (dy[dir] + dy[l] - 1) / 2;
        int rightIn = MRIN(rax, ray), leftIn = MRIN(lax, lay);
        if (!rightIn) dir = r;
        else if (leftIn) dir = l;
    } while ((cx != sx || cy != sy || dir != 0) && --guard > 0);
#undef MRIN
    // Drop the collinear corners.
    long m = 0;
    for (long i = 0; i < n; i++) {
        MRPt a = pts[(i + n - 1) % n], b = pts[i], c = pts[(i + 1) % n];
        if ((b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) != 0) pts[m++] = b;
    }
    *out = pts;
    return (int)m;
}

double MRPolygonArea(const MRPt *p, int n)
{
    double a = 0;
    for (int i = 0; i < n; i++) {
        const MRPt *q = &p[i], *r = &p[(i + 1) % n];
        a += q->x * r->y - r->x * q->y;
    }
    return fabs(a) / 2.0;
}

static double MRSegDist(MRPt p, MRPt a, MRPt b)
{
    double vx = b.x - a.x, vy = b.y - a.y, len2 = vx * vx + vy * vy;
    double t = len2 > 0 ? ((p.x - a.x) * vx + (p.y - a.y) * vy) / len2 : 0;
    if (t < 0) t = 0;
    if (t > 1) t = 1;
    double ex = a.x + t * vx - p.x, ey = a.y + t * vy - p.y;
    return sqrt(ex * ex + ey * ey);
}

static void MRDPMark(const MRPt *p, int i, int j, double tol, unsigned char *keep)
{
    if (j <= i + 1) return;
    double dmax = -1; int k = -1;
    for (int m = i + 1; m < j; m++) {
        double d = MRSegDist(p[m], p[i], p[j]);
        if (d > dmax) { dmax = d; k = m; }
    }
    if (dmax > tol) {
        keep[k] = 1;
        MRDPMark(p, i, k, tol, keep);
        MRDPMark(p, k, j, tol, keep);
    }
}

int MRSimplifyClosed(MRPt *p, int n, double tol)
{
    if (n < 4) return n;
    // Split at the point farthest from the first one.
    int far = 0; double dmax = -1;
    for (int i = 1; i < n; i++) {
        double d = hypot(p[i].x - p[0].x, p[i].y - p[0].y);
        if (d > dmax) { dmax = d; far = i; }
    }
    MRPt *ring = (MRPt *)malloc(sizeof(MRPt) * (size_t)(n + 1));
    memcpy(ring, p, sizeof(MRPt) * (size_t)n);
    ring[n] = p[0];
    unsigned char *keep = (unsigned char *)calloc((size_t)n + 1, 1);
    keep[0] = keep[far] = keep[n] = 1;
    MRDPMark(ring, 0, far, tol, keep);
    MRDPMark(ring, far, n, tol, keep);
    int m = 0;
    for (int i = 0; i < n; i++) if (keep[i]) p[m++] = ring[i];
    free(ring); free(keep);
    return m;
}

#pragma mark - Pons and midbrain

// Region inside the band, connected to the seed after an opening of radius r (bridges up to
// 2r pixels wide are cut), with its holes filled. Returns the pixel count.
static long MRGrowRegion(const unsigned char *allowed, long w, long h, long seedX, long seedY, int r,
                         unsigned char *region)
{
    long n = w * h;
    unsigned char *eroded = (unsigned char *)calloc((size_t)n, 1);
    for (long y = 0; y < h; y++)
        for (long x = 0; x < w; x++) {
            if (!allowed[y * w + x]) continue;
            int ok = 1;
            for (int j = -r; j <= r && ok; j++)
                for (int i = -r; i <= r; i++) {
                    long xx = x + i, yy = y + j;
                    if (xx < 0 || yy < 0 || xx >= w || yy >= h || !allowed[yy * w + xx]) { ok = 0; break; }
                }
            eroded[y * w + x] = (unsigned char)ok;
        }
    // The seed, or the nearest eroded pixel within 3r + 3 pixels.
    long sx = -1, sy = -1, best = -1;
    int R = 3 * r + 3;
    for (int j = -R; j <= R; j++)
        for (int i = -R; i <= R; i++) {
            long xx = seedX + i, yy = seedY + j;
            if (xx < 0 || yy < 0 || xx >= w || yy >= h || !eroded[yy * w + xx]) continue;
            long d = (long)i * i + (long)j * j;
            if (best < 0 || d < best) { best = d; sx = xx; sy = yy; }
        }
    memset(region, 0, (size_t)n);
    if (sx < 0) { free(eroded); return 0; }
    long *stack = (long *)malloc(sizeof(long) * (size_t)n);
    long top = 0;
    stack[top++] = sy * w + sx;
    region[sy * w + sx] = 1;
    while (top) {
        long p = stack[--top], x = p % w, y = p / w;
        long nb[4] = {x > 0 ? p - 1 : -1, x < w - 1 ? p + 1 : -1, y > 0 ? p - w : -1, y < h - 1 ? p + w : -1};
        for (int k = 0; k < 4; k++)
            if (nb[k] >= 0 && eroded[nb[k]] && !region[nb[k]]) { region[nb[k]] = 1; stack[top++] = nb[k]; }
    }
    // Dilate back by r within the allowed pixels (geodesic, so the cut bridges stay cut).
    unsigned char *tmp = (unsigned char *)malloc((size_t)n);
    for (int it = 0; it < r; it++) {
        memcpy(tmp, region, (size_t)n);
        for (long y = 0; y < h; y++)
            for (long x = 0; x < w; x++) {
                long p = y * w + x;
                if (tmp[p] || !allowed[p]) continue;
                for (int j = -1; j <= 1; j++)
                    for (int i = -1; i <= 1; i++) {
                        long xx = x + i, yy = y + j;
                        if (xx >= 0 && yy >= 0 && xx < w && yy < h && tmp[yy * w + xx]) { region[p] = 1; j = 2; break; }
                    }
            }
    }
    // Fill holes: background not reachable from the image border.
    memset(tmp, 0, (size_t)n);
    top = 0;
    for (long x = 0; x < w; x++) {
        long a = x, b = (h - 1) * w + x;
        if (!region[a] && !tmp[a]) { tmp[a] = 1; stack[top++] = a; }
        if (!region[b] && !tmp[b]) { tmp[b] = 1; stack[top++] = b; }
    }
    for (long y = 0; y < h; y++) {
        long a = y * w, b = y * w + w - 1;
        if (!region[a] && !tmp[a]) { tmp[a] = 1; stack[top++] = a; }
        if (!region[b] && !tmp[b]) { tmp[b] = 1; stack[top++] = b; }
    }
    while (top) {
        long p = stack[--top], x = p % w, y = p / w;
        long nb[4] = {x > 0 ? p - 1 : -1, x < w - 1 ? p + 1 : -1, y > 0 ? p - w : -1, y < h - 1 ? p + w : -1};
        for (int k = 0; k < 4; k++)
            if (nb[k] >= 0 && !region[nb[k]] && !tmp[nb[k]]) { tmp[nb[k]] = 1; stack[top++] = nb[k]; }
    }
    long count = 0;
    for (long p = 0; p < n; p++) { if (!tmp[p]) region[p] = 1; count += region[p]; }
    free(stack); free(tmp); free(eroded);
    return count;
}

typedef struct { double x, y; } MRMM;   // millimetres in the image plane: (x·sx, y·sy) of an ROI point

static MRMM MRToMM(const MRImage *im, MRPt p) { MRMM q = {p.x * im->sx, p.y * im->sy}; return q; }
static MRPt MRFromMM(const MRImage *im, double x, double y) { return MRP(x / im->sx, y / im->sy); }


static double MRSide(MRLine l, MRMM p, const MRImage *im)
{
    MRMM a = MRToMM(im, l.a), b = MRToMM(im, l.b);
    return (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x);
}

int MRSegmentSide(const MRImage *im, MRLine l, double extendMM, MRPt pt)
{
    MRMM a = MRToMM(im, l.a), b = MRToMM(im, l.b), p = MRToMM(im, pt);
    double dx = b.x - a.x, dy = b.y - a.y, len = hypot(dx, dy);
    if (len <= 0) return 0;
    if (extendMM >= 0) {
        double t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / len;
        if (t < -extendMM || t > len + extendMM) return 0;
    }
    double c = dx * (p.y - a.y) - dy * (p.x - a.x);
    return c >= 0 ? 1 : -1;
}

long MRGrowLimited(const MRImage *im, MRPt seed, const MRLine *limits, int nLimits, double extendMM,
                   double level, unsigned char *mask, double *thresholdOut, char *message, int messageSize)
{
    long w = im->w, h = im->h, n = w * h;
    if (message && messageSize > 0) message[0] = 0;
    memset(mask, 0, (size_t)n);
    MRMM sd = MRToMM(im, seed);
    if (seed.x < 0 || seed.y < 0 || seed.x >= w || seed.y >= h) {
        if (message) snprintf(message, (size_t)messageSize, "The seed is outside the image.");
        return 0;
    }
    // Which side of each line the seed is on; pixels must stay on that side.
    double side[8];
    if (nLimits > 8) nLimits = 8;
    for (int k = 0; k < nLimits; k++) {
        side[k] = MRSide(limits[k], sd, im) >= 0 ? 1.0 : -1.0;
        MRMM a = MRToMM(im, limits[k].a), b = MRToMM(im, limits[k].b);
        double len = hypot(b.x - a.x, b.y - a.y);
        if (len < 1.0) { if (message) snprintf(message, (size_t)messageSize, "A limiting line is too short."); return 0; }
    }
    // Levels: brainstem tissue = median within 3 mm of the seed; CSF = 5th percentile within 30 mm.
    float *near = (float *)malloc(sizeof(float) * (size_t)n), *wide = (float *)malloc(sizeof(float) * (size_t)n);
    long nn = 0, nw = 0;
    long r30x = (long)ceil(30.0 / im->sx), r30y = (long)ceil(30.0 / im->sy);
    long cx = (long)seed.x, cy = (long)seed.y;
    for (long y = cy - r30y; y <= cy + r30y; y++)
        for (long x = cx - r30x; x <= cx + r30x; x++) {
            if (x < 0 || y < 0 || x >= w || y >= h) continue;
            double d = hypot((x + 0.5) * im->sx - sd.x, (y + 0.5) * im->sy - sd.y);
            float v = im->img[y * w + x];
            if (d <= 30.0) wide[nw++] = v;
            if (d <= 3.0) near[nn++] = v;
        }
    float tissue = MRPercentile(near, nn, 0.5), csf = MRPercentile(wide, nw, 0.05), bright = MRPercentile(wide, nw, 0.95);
    free(near); free(wide);
    if (!(tissue > csf) || tissue - csf < 0.3 * (bright - csf)) {
        if (message) snprintf(message, (size_t)messageSize, "The seed is not on brainstem tissue: click inside the pons or midbrain.");
        return 0;
    }
    if (level < 0.05) level = 0.05;
    if (level > 0.95) level = 0.95;
    float thr = (float)(csf + level * (tissue - csf));
    if (thresholdOut) *thresholdOut = thr;

    unsigned char *allowed = (unsigned char *)calloc((size_t)n, 1);
    for (long p = 0; p < n; p++) {
        MRMM q = {(p % w + 0.5) * im->sx, (p / w + 0.5) * im->sy};
        if (im->img[p] < thr || hypot(q.x - sd.x, q.y - sd.y) > 45.0) continue;
        int ok = 1;
        MRPt pt = {p % w + 0.5, p / w + 0.5};
        for (int k = 0; k < nLimits && ok; k++) {
            int sd2 = extendMM >= 0 ? MRSegmentSide(im, limits[k], extendMM, pt) : (MRSide(limits[k], q, im) >= 0 ? 1 : -1);
            if (sd2 != 0 && sd2 != (int)side[k]) ok = 0;   // beyond the ends of a line: no limit there
        }
        allowed[p] = (unsigned char)ok;
    }
    double sp = im->sx < im->sy ? im->sx : im->sy;
    int r = (int)floor(1.0 / sp + 0.5);
    if (r < 1) r = 1;
    if (r > 4) r = 4;
    long cnt = MRGrowRegion(allowed, w, h, cx, cy, r, mask);
    free(allowed);
    if (cnt == 0 && message) snprintf(message, (size_t)messageSize, "Nothing grew from the seed: click on brighter brainstem tissue, or lower the threshold.");
    return cnt;
}

int MRFloorFromPons(const MRImage *im, const unsigned char *pons, MRLine upper, MRLine lower, const MRLine *top, MRLine *floorOut)
{
    long w = im->w, h = im->h;
    MRMM p1 = MRToMM(im, upper.a), p2 = MRToMM(im, upper.b);
    if (p2.x < p1.x) { MRMM t = p1; p1 = p2; p2 = t; }
    double ux = p2.x - p1.x, uy = p2.y - p1.y, len = hypot(ux, uy);
    if (len < 1.0) return 0;
    ux /= len; uy /= len;
    MRMM la = MRToMM(im, lower.a), lb = MRToMM(im, lower.b);
    MRMM ta = top ? MRToMM(im, top->a) : p1, tb = top ? MRToMM(im, top->b) : p2;
    MRMM lm = {(la.x + lb.x) / 2, (la.y + lb.y) / 2}, tm = {(ta.x + tb.x) / 2, (ta.y + tb.y) / 2};
    double mx = -uy, my = ux;
    if ((lm.x - p1.x) * mx + (lm.y - p1.y) * my < 0) { mx = -mx; my = -my; }
    double h3 = (lm.x - p1.x) * mx + (lm.y - p1.y) * my;
    double hTop = top ? (tm.x - p1.x) * mx + (tm.y - p1.y) * my : 0;   // no top line: 10 mm above
    if (h3 < 4.0) return 0;
    // The most posterior pons pixel of each image row (+x is posterior in the plugin's sagittal
    // images), in the straight middle stretch of the floor: 30–85 % of the way from the upper to
    // the lower line. Higher up, the edge curves back towards the superior medullary velum.
    double *px = (double *)malloc(sizeof(double) * (size_t)h), *py = (double *)malloc(sizeof(double) * (size_t)h);
    int k = 0;
    for (long y = 0; y < h; y++) {
        long best = -1;
        for (long x = w - 1; x >= 0; x--) {
            if (!pons[y * w + x]) continue;
            double X = (x + 0.5) * im->sx - p1.x, Y = (y + 0.5) * im->sy - p1.y;
            double S = X * mx + Y * my;
            if (S >= 0.3 * h3 && S <= 0.85 * h3) best = x;
            break;                                    // only the row's most posterior pixel counts
        }
        if (best >= 0) { px[k] = (best + 1.0) * im->sx; py[k] = (y + 0.5) * im->sy; k++; }   // its posterior edge
    }
    // Robust straight fit x = a + b·y: points more than 1 mm off the line are dropped, twice.
    unsigned char *use = (unsigned char *)malloc((size_t)(k > 0 ? k : 1));
    memset(use, 1, (size_t)(k > 0 ? k : 1));
    double fa = 0, fb = 0;
    int ok = 0, used = k;
    for (int pass = 0; pass < 3 && used >= 5; pass++) {
        double sy = 0, sx = 0, syy = 0, sxy = 0; int m = 0;
        for (int i = 0; i < k; i++) if (use[i]) { sy += py[i]; sx += px[i]; syy += py[i] * py[i]; sxy += px[i] * py[i]; m++; }
        double den = m * syy - sy * sy;
        if (m < 5 || fabs(den) < 1e-9) break;
        fb = (m * sxy - sy * sx) / den;
        fa = (sx - fb * sy) / m;
        ok = 1;
        if (pass == 2) break;
        used = 0;
        for (int i = 0; i < k; i++) { use[i] = fabs(px[i] - (fa + fb * py[i])) <= 1.0; used += use[i]; }
    }
    if (ok) {
        double fx = fb, fy = 1.0, fl = hypot(fx, fy);
        fx /= fl; fy /= fl;
        double fs = fx * mx + fy * my;
        double cym = 0; int m = 0;
        for (int i = 0; i < k; i++) if (use[i]) { cym += py[i]; m++; }
        cym = m ? cym / m : py[0];
        double cxm = fa + fb * cym;
        ok = 0;
        if (fabs(fs) > 0.5) {
            if (fs < 0) { fx = -fx; fy = -fy; fs = -fs; }
            double sc = (cxm - p1.x) * mx + (cym - p1.y) * my;
            double from = hTop < -2.0 ? hTop : -10.0;
            double ka = (from - sc) / fs, kb = (h3 - sc) / fs;
            floorOut->a = MRFromMM(im, cxm + fx * ka, cym + fy * ka);
            floorOut->b = MRFromMM(im, cxm + fx * kb, cym + fy * kb);
            ok = 1;
        }
    }
    free(px); free(py); free(use);
    return ok;
}

int MRClassifySeed(const MRImage *im, MRPt seed, MRLine upper, MRLine lower, const MRLine *top)
{
    MRMM q = MRToMM(im, seed);
    // The lower line's midpoint tells which side of the upper line the pons is on.
    MRMM lm = {(lower.a.x + lower.b.x) / 2 * im->sx, (lower.a.y + lower.b.y) / 2 * im->sy};
    MRMM um = {(upper.a.x + upper.b.x) / 2 * im->sx, (upper.a.y + upper.b.y) / 2 * im->sy};
    double su = MRSide(upper, q, im), sl = MRSide(upper, lm, im);
    if (su * sl > 0) return MRSide(lower, q, im) * MRSide(lower, um, im) > 0 ? 1 : 0;   // pons, or below it
    if (top && MRSide(*top, q, im) * MRSide(*top, um, im) <= 0) return 0;               // above the top line
    return 2;                                                                            // midbrain
}

#pragma mark - Snapping

// Directional derivative (per mm) of the image along e at distance s from p.
static double MRDeriv(const MRImage *im, MRMM p, double ex, double ey, double s, double delta)
{
    MRPt a = MRFromMM(im, p.x + ex * (s + delta), p.y + ey * (s + delta));
    MRPt b = MRFromMM(im, p.x + ex * (s - delta), p.y + ey * (s - delta));
    return (MRImageSample(im, a) - MRImageSample(im, b)) / (2 * delta);
}

// Position (mm along e from p, within ±window) of the strongest rise along e, or NAN.
static double MRBestEdge(const MRImage *im, MRMM p, double ex, double ey, double window, double sign, double limitTowards)
{
    double sp = im->sx < im->sy ? im->sx : im->sy;
    double delta = sp * 0.5, best = 0, bestS = NAN;
    double maxAbs = 0;
    for (double s = -window; s <= window + 1e-9; s += 0.1) {
        if (s > limitTowards) break;
        double g = sign * MRDeriv(im, p, ex, ey, s, delta);
        if (fabs(g) > maxAbs) maxAbs = fabs(g);
        if (g > best) { best = g; bestS = s; }
    }
    if (!(best > 0) || best < 0.25 * maxAbs) return NAN;
    return bestS;
}

int MRSnapLine(const MRImage *im, MRPt *a, MRPt *b, int brightObject, double windowMM)
{
    MRMM A = MRToMM(im, *a), B = MRToMM(im, *b);
    double ex = B.x - A.x, ey = B.y - A.y, len = hypot(ex, ey);
    if (len < 0.5) return 0;
    ex /= len; ey /= len;
    double half = len / 2 - 0.3;      // an end never passes the middle of the line
    double sign = brightObject ? 1.0 : -1.0;
    int moved = 0;
    // At a, going towards b, the image rises into a bright structure (falls into a dark one).
    double sa = MRBestEdge(im, A, ex, ey, windowMM, sign, half);
    // At b, going away from a, it falls: the rise along −e.
    double sb = MRBestEdge(im, B, -ex, -ey, windowMM, sign, half);
    if (isfinite(sa)) { *a = MRFromMM(im, A.x + ex * sa, A.y + ey * sa); moved++; }
    if (isfinite(sb)) { *b = MRFromMM(im, B.x - ex * sb, B.y - ey * sb); moved++; }
    return moved;
}

#pragma mark - Indices

static int MRPos(double x) { return isfinite(x) && x > 0; }

double MRComputeMRPI(const MRMeasures *m)
{
    if (!MRPos(m->pons) || !MRPos(m->midbrain) || !MRPos(m->mcp) || !MRPos(m->scp)) return NAN;
    return (m->pons / m->midbrain) * (m->mcp / m->scp);
}

double MRComputeMRPI2(const MRMeasures *m)
{
    double mrpi = MRComputeMRPI(m);
    if (!isfinite(mrpi) || !MRPos(m->v3) || !MRPos(m->fh)) return NAN;
    return mrpi * m->v3 / m->fh;
}

double MRComputeMP(const MRMeasures *m)
{
    if (!MRPos(m->pons) || !MRPos(m->midbrain)) return NAN;
    return m->midbrain / m->pons;
}
