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

// Along a scan line (mm samples), the run above the threshold whose middle is nearest to
// `target` (mm along the line) among runs at least minLength long. Returns the middle, or NAN.
static double MRPickRun(const float *vals, int n, double step, double start, float thr, double minLength, double target,
                        double *runStart, double *runEnd)
{
    double bestMid = NAN, bestDist = 1e30;
    int i = 0;
    while (i < n) {
        if (vals[i] < thr) { i++; continue; }
        int j = i;
        while (j < n && vals[j] >= thr) j++;
        double a = start + i * step, b = start + (j - 1) * step;
        if (b - a >= minLength) {
            double mid = (a + b) / 2, d = fabs(mid - target);
            if (target >= a && target <= b) d = 0;
            if (d < bestDist) { bestDist = d; bestMid = mid; if (runStart) *runStart = a; if (runEnd) *runEnd = b; }
        }
        i = j;
    }
    return bestMid;
}

typedef struct { double x, y; } MRMM;   // millimetres in the image plane: (x·sx, y·sy) of an ROI point

static MRMM MRToMM(const MRImage *im, MRPt p) { MRMM q = {p.x * im->sx, p.y * im->sy}; return q; }
static MRPt MRFromMM(const MRImage *im, double x, double y) { return MRP(x / im->sx, y / im->sy); }

static int MROutlineFromMask(const unsigned char *mask, long w, long h, MRPt **pts)
{
    int n = MRTraceOutline(mask, w, h, pts);
    if (n > 0) n = MRSimplifyClosed(*pts, n, 0.6);
    return n;
}

// Along the row at distance s above/below the upper border (s < 0: above), the run of tissue
// nearest to t = centre (mm along the border). Returns its length (0: none) and its middle.
static double MRRowRun(const MRImage *im, MRMM p1, double ux, double uy, double mx, double my, double s,
                       double centre, float thr, double *mid)
{
    double step = 0.25, a = centre - 25.0;
    int n = (int)(50.0 / step) + 1;
    float vals[256];
    if (n > 256) n = 256;
    for (int i = 0; i < n; i++) {
        double t = a + i * step;
        vals[i] = MRImageSample(im, MRFromMM(im, p1.x + ux * t + mx * s, p1.y + uy * t + my * s));
    }
    double ra = 0, rb = 0;
    double m = MRPickRun(vals, n, step, a, thr, 1.0, centre, &ra, &rb);
    if (!isfinite(m)) return 0;
    if (mid) *mid = m;
    return rb - ra + step;
}

int MRSegmentFromBorders(const MRImage *im, const MRPt upper[2], const MRPt lower[2], const MRPt *top,
                         MRBrainstemResult *res)
{
    memset(res, 0, sizeof(*res));
    long w = im->w, h = im->h, n = w * h;
    double sp = im->sx < im->sy ? im->sx : im->sy;
    // The upper border, oriented anterior → posterior (+x in the plugin's sagittal images).
    MRMM p1 = MRToMM(im, upper[0]), p2 = MRToMM(im, upper[1]);
    if (p2.x < p1.x) { MRMM t = p1; p1 = p2; p2 = t; }
    double ux = p2.x - p1.x, uy = p2.y - p1.y, len12 = hypot(ux, uy);
    if (len12 < 8.0) { snprintf(res->message, sizeof res->message, "The pons–midbrain line is shorter than 8 mm: draw it across the whole brainstem."); return 0; }
    ux /= len12; uy /= len12;
    MRMM l1 = MRToMM(im, lower[0]), l2 = MRToMM(im, lower[1]);
    double lvx = l2.x - l1.x, lvy = l2.y - l1.y, llen = hypot(lvx, lvy);
    if (llen < 8.0) { snprintf(res->message, sizeof res->message, "The pons–medulla line is shorter than 8 mm: draw it across the whole brainstem."); return 0; }
    lvx /= llen; lvy /= llen;
    MRMM lm = {(l1.x + l2.x) / 2, (l1.y + l2.y) / 2};
    double mx = -uy, my = ux;                                    // across the upper border, towards the lower one
    if ((lm.x - p1.x) * mx + (lm.y - p1.y) * my < 0) { mx = -mx; my = -my; }
    double h3 = (lm.x - p1.x) * mx + (lm.y - p1.y) * my;
    if (h3 < 8.0) { snprintf(res->message, sizeof res->message, "The two lines are less than 8 mm apart: the first goes between midbrain and pons, the second between pons and medulla."); return 0; }
    if (fabs(lvx * ux + lvy * uy) < cos(40.0 * M_PI / 180)) { snprintf(res->message, sizeof res->message, "The two lines differ in direction by more than 40°: draw both across the brainstem, roughly parallel."); return 0; }
    double nlx = -lvy, nly = lvx;                                // across the lower border, away from the upper one
    if (nlx * mx + nly * my < 0) { nlx = -nlx; nly = -nly; }
    if ((p1.x - l1.x) * nlx + (p1.y - l1.y) * nly >= 0 || (p2.x - l1.x) * nlx + (p2.y - l1.y) * nly >= 0) {
        snprintf(res->message, sizeof res->message, "The lines cross: draw the pons–midbrain line above the pons–medulla line."); return 0;
    }
    double span = len12 < 35.0 ? len12 : 35.0;                   // the brainstem's depth, for the seeds

    // Band coordinates: T along the upper border from its anterior end, S across it (towards the
    // pons +), D beyond the lower border (+: medulla side).
    float *T = (float *)malloc(sizeof(float) * (size_t)n), *S = (float *)malloc(sizeof(float) * (size_t)n), *D = (float *)malloc(sizeof(float) * (size_t)n);
    for (long y = 0; y < h; y++)
        for (long x = 0; x < w; x++) {
            double X = (x + 0.5) * im->sx, Y = (y + 0.5) * im->sy;
            T[y * w + x] = (float)((X - p1.x) * ux + (Y - p1.y) * uy);
            S[y * w + x] = (float)((X - p1.x) * mx + (Y - p1.y) * my);
            D[y * w + x] = (float)((X - l1.x) * nlx + (Y - l1.y) * nly);
        }

    // CSF level: 5th percentile around the brainstem.
    float *buf = (float *)malloc(sizeof(float) * (size_t)n);
    long nb = 0;
    for (long p = 0; p < n; p++)
        if (S[p] >= -25 && S[p] <= h3 + 5 && T[p] >= -25 && T[p] <= len12 + 25) buf[nb++] = im->img[p];
    float csf = MRPercentile(buf, nb, 0.05);

    // Pons seed and tissue level: scan across the middle of the pons, anterior to posterior.
    double step = 0.25, start = -20.0, end = span + 15.0;
    int ns = (int)((end - start) / step) + 1;
    float *scan = (float *)malloc(sizeof(float) * (size_t)ns), *tmp = (float *)malloc(sizeof(float) * (size_t)ns);
    double sMid = h3 / 2;
    for (int i = 0; i < ns; i++) {
        double t = start + i * step;
        scan[i] = MRImageSample(im, MRFromMM(im, p1.x + ux * t + mx * sMid, p1.y + uy * t + my * sMid));
    }
    memcpy(tmp, scan, sizeof(float) * (size_t)ns);
    float tissue = MRPercentile(tmp, ns, 0.75);
    float thr = csf + 0.5f * (tissue - csf);
    double ra = 0, rb = 0;
    double ponsT = MRPickRun(scan, ns, step, start, thr, 6.0, 0.4 * span, &ra, &rb);
    if (isfinite(ponsT)) {
        int k = 0;
        for (int i = 0; i < ns; i++) { double t = start + i * step; if (t >= ra && t <= rb) tmp[k++] = scan[i]; }
        tissue = MRPercentile(tmp, k, 0.5);
        thr = csf + 0.5f * (tissue - csf);
        ponsT = MRPickRun(scan, ns, step, start, thr, 6.0, 0.4 * span, NULL, NULL);
    }
    res->threshold = thr;
    if (!isfinite(ponsT) || !(tissue > csf)) {
        snprintf(res->message, sizeof res->message, "No pons found between the lines: check them (and that this is a T1-weighted midsagittal image).");
        free(T); free(S); free(D); free(buf); free(scan); free(tmp);
        return 0;
    }
    // Midbrain seed: scan 3 mm above the upper border.
    double sMb = -3.0;
    for (int i = 0; i < ns; i++) {
        double t = start + i * step;
        scan[i] = MRImageSample(im, MRFromMM(im, p1.x + ux * t + mx * sMb, p1.y + uy * t + my * sMb));
    }
    double midT = MRPickRun(scan, ns, step, start, thr, 3.0, 0.35 * span, NULL, NULL);

    // Upper limit of the midbrain: the given line, else where the tegmentum ends going up — the
    // tissue band (followed row by row) stops at CSF, narrows to a stalk, or widens into the
    // diencephalon. Between 6 and 22 mm above the border.
    double tax = 0, tay = 0, tnx = 0, tny = 0, capS = -22.0;
    int givenTop = top != NULL;
    if (givenTop) {
        MRMM t1 = MRToMM(im, top[0]), t2 = MRToMM(im, top[1]);
        double tvx = t2.x - t1.x, tvy = t2.y - t1.y, tl = hypot(tvx, tvy);
        if (tl < 1.0) givenTop = 0;
        else {
            tax = t1.x; tay = t1.y;
            tnx = -tvy / tl; tny = tvx / tl;                     // towards the pons
            if (tnx * mx + tny * my < 0) { tnx = -tnx; tny = -tny; }
            capS = ((t1.x + t2.x) / 2 - p1.x) * mx + ((t1.y + t2.y) / 2 - p1.y) * my;
            if (capS > -2.0) { snprintf(res->message, sizeof res->message, "The midbrain top line must lie above the pons–midbrain line."); givenTop = 0; capS = -22.0; }
        }
    }
    if (!givenTop && isfinite(midT)) {
        double centre = midT, wmin = 1e30, w3 = 0;
        for (double s = -1.0; s >= -24.0; s -= 0.5) {
            double mid = centre;
            double width = MRRowRun(im, p1, ux, uy, mx, my, s, centre, thr, &mid);
            if (width <= 0) { capS = s + 0.5; break; }
            if (s >= -3.0) w3 = width > w3 ? width : w3;
            if (s <= -2.0 && width < wmin) wmin = width;
            if (s <= -6.0 && (width > 1.6 * wmin || (w3 > 0 && width < 0.35 * w3))) { capS = s + 0.5; break; }
            centre = mid;
        }
        if (capS > -6.0) capS = -6.0;
        if (capS < -22.0) capS = -22.0;
    }
    res->topAuto = !givenTop;

    // Lines for display: the borders as drawn, the midbrain top parallel to the upper border.
    res->upperA = upper[0]; res->upperB = upper[1];
    res->lowerA = lower[0]; res->lowerB = lower[1];
    if (givenTop) { res->topA = top[0]; res->topB = top[1]; }
    else {
        double a0 = -5.0, a1 = len12 + 5.0;
        res->topA = MRFromMM(im, p1.x + ux * a0 + mx * capS, p1.y + uy * a0 + my * capS);
        res->topB = MRFromMM(im, p1.x + ux * a1 + mx * capS, p1.y + uy * a1 + my * capS);
    }

    int r = (int)floor(1.0 / sp + 0.5);
    if (r < 1) r = 1;
    if (r > 4) r = 4;
    unsigned char *allowed = (unsigned char *)calloc((size_t)n, 1), *region = (unsigned char *)calloc((size_t)n, 1);
    int ok = 1;
    char warn[256] = "";

    // Pons: between the two borders.
    double seedX = (p1.x + ux * ponsT + mx * sMid) / im->sx, seedY = (p1.y + uy * ponsT + my * sMid) / im->sy;
    for (long p = 0; p < n; p++) {
        double dx = (p % w + 0.5) - seedX, dy = (p / w + 0.5) - seedY;
        allowed[p] = S[p] >= 0 && D[p] <= 0 && hypot(dx * im->sx, dy * im->sy) <= 45.0 && im->img[p] >= thr;
    }
    long cnt = MRGrowRegion(allowed, w, h, (long)seedX, (long)seedY, r, region);
    if (cnt > 0) {
        res->ponsAreaMM2 = cnt * im->sx * im->sy;
        res->nPons = MROutlineFromMask(region, w, h, &res->pons);
        // Floor of the fourth ventricle: the most posterior pons pixel at each level (20–80 % of the pons).
        int nbins = (int)ceil(h3) + 2;
        double *bt = (double *)malloc(sizeof(double) * (size_t)nbins);
        double *bx = (double *)malloc(sizeof(double) * (size_t)nbins), *by = (double *)malloc(sizeof(double) * (size_t)nbins);
        for (int b = 0; b < nbins; b++) bt[b] = -1e30;
        for (long p = 0; p < n; p++) {
            if (!region[p]) continue;
            int b = (int)floor(S[p]);
            if (b < 0 || b >= nbins || S[p] < 0.2 * h3 || S[p] > 0.8 * h3) continue;
            if (T[p] > bt[b]) { bt[b] = T[p]; bx[b] = (p % w + 0.5) * im->sx; by[b] = (p / w + 0.5) * im->sy; }
        }
        double cx = 0, cy = 0; int k = 0;
        for (int b = 0; b < nbins; b++) if (bt[b] > -1e29) { cx += bx[b]; cy += by[b]; k++; }
        if (k >= 4) {
            cx /= k; cy /= k;
            double sxx = 0, syy = 0, sxy = 0;
            for (int b = 0; b < nbins; b++) if (bt[b] > -1e29) {
                double ex = bx[b] - cx, ey = by[b] - cy;
                sxx += ex * ex; syy += ey * ey; sxy += ex * ey;
            }
            double ang = 0.5 * atan2(2 * sxy, sxx - syy);
            double fx = cos(ang), fy = sin(ang);
            double fs = fx * mx + fy * my;
            if (fabs(fs) > 0.5) {
                if (fs < 0) { fx = -fx; fy = -fy; fs = -fs; }
                double sc = (cx - p1.x) * mx + (cy - p1.y) * my;
                double ka = (capS - sc) / fs, kb = (h3 - sc) / fs;
                res->floorA = MRFromMM(im, cx + fx * ka, cy + fy * ka);
                res->floorB = MRFromMM(im, cx + fx * kb, cy + fy * kb);
                res->floorOK = 1;
            }
        }
        free(bt); free(bx); free(by);
        if (res->ponsAreaMM2 < 250 || res->ponsAreaMM2 > 1100)
            snprintf(warn, sizeof warn, "Pons area %.0f mm² is unusual: check its outline. ", res->ponsAreaMM2);
    } else {
        ok = 0;
        snprintf(res->message, sizeof res->message, "The pons could not be outlined: check the lines.");
    }

    // Midbrain tegmentum: above the upper border, below the top line.
    if (ok && isfinite(midT)) {
        seedX = (p1.x + ux * midT + mx * sMb) / im->sx; seedY = (p1.y + uy * midT + my * sMb) / im->sy;
        for (long p = 0; p < n; p++) {
            double X = (p % w + 0.5) * im->sx, Y = (p / w + 0.5) * im->sy;
            int belowTop = givenTop ? ((X - tax) * tnx + (Y - tay) * tny >= 0) : (S[p] >= capS);
            double dx = (p % w + 0.5) - seedX, dy = (p / w + 0.5) - seedY;
            allowed[p] = S[p] < 0 && belowTop && hypot(dx * im->sx, dy * im->sy) <= 35.0 && im->img[p] >= thr;
        }
        cnt = MRGrowRegion(allowed, w, h, (long)seedX, (long)seedY, r, region);
        if (cnt > 0) {
            res->midbrainAreaMM2 = cnt * im->sx * im->sy;
            res->nMidbrain = MROutlineFromMask(region, w, h, &res->midbrain);
            if (res->midbrainAreaMM2 < 40 || res->midbrainAreaMM2 > 300) {
                size_t l = strlen(warn);
                snprintf(warn + l, sizeof warn - l, "Midbrain area %.0f mm² is unusual: check its outline and the top line. ", res->midbrainAreaMM2);
            }
        } else ok = 0;
    } else if (ok) ok = 0;
    if (!ok && !res->message[0]) snprintf(res->message, sizeof res->message, "The midbrain could not be outlined: check the pons–midbrain line.");
    if (ok && warn[0]) snprintf(res->message, sizeof res->message, "%s", warn);

    free(T); free(S); free(D); free(buf); free(scan); free(tmp); free(allowed); free(region);
    return ok;
}

void MRBrainstemResultFree(MRBrainstemResult *res)
{
    free(res->pons); free(res->midbrain);
    res->pons = res->midbrain = NULL;
    res->nPons = res->nMidbrain = 0;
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
