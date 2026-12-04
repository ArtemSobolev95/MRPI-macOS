//
//  MRPICore.h — image processing for the MRPI plugin (plain C, no viewer dependency).
//
//  Volume resampling, the midsagittal plane from left–right symmetry, the pons and midbrain
//  outlines on a midsagittal image from four landmarks, the floor of the fourth ventricle, and
//  edge snapping of caliper lines.
//
//  Conventions
//  - World coordinates are DICOM patient coordinates (LPS, mm): +x patient left, +y posterior,
//    +z superior.
//  - 2D points are viewer ROI coordinates: the centre of pixel (i, j) is at (i + 0.5, j + 0.5),
//    so pixel (i, j) covers [i, i+1] × [j, j+1].
//
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//

#ifndef MRPICORE_H
#define MRPICORE_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct { double x, y, z; } MRVec;
typedef struct { double x, y; } MRPt;

MRVec MRV(double x, double y, double z);
MRVec MRAdd(MRVec a, MRVec b);
MRVec MRSub(MRVec a, MRVec b);
MRVec MRScale(MRVec a, double s);
double MRDot(MRVec a, MRVec b);
MRVec MRCross(MRVec a, MRVec b);
double MRNorm(MRVec a);
MRVec MRUnit(MRVec a);

#pragma mark - Volume

/// A stack of parallel images. Voxel (i, j, k) — column i, row j, slice k — lies at
/// origin + i·ax + j·ay + k·az (the centre of the voxel). data holds nz slices of ny rows of nx.
typedef struct {
    const float *data;
    long nx, ny, nz;
    MRVec origin, ax, ay, az;
    double inv[9];          // world offset → index
} MRVolume;

/// 0 when the axes are degenerate.
int MRVolumeInit(MRVolume *v, const float *data, long nx, long ny, long nz,
                 MRVec origin, MRVec ax, MRVec ay, MRVec az);

/// Trilinear value at a world point. Outside the volume: `outside` is set to 1 (if given) and 0 is returned.
float MRVolumeSample(const MRVolume *v, MRVec p, int *outside);

/// World position of a voxel index (fractional allowed).
MRVec MRVolumeWorld(const MRVolume *v, double i, double j, double k);

/// Intensity-weighted centre of the voxels brighter than the volume mean (the head).
MRVec MRVolumeCentroid(const MRVolume *v);

/// One output image: pixel (i, j) centre at origin + i·sx·row + j·sy·col. row and col are unit vectors.
typedef struct {
    MRVec origin, row, col;
    double sx, sy;
    long w, h;
} MRPlane;

MRVec MRPlaneNormal(const MRPlane *p);   // row × col
/// Resamples the volume on the plane: w·h floats (0 outside the volume).
void MRResample(const MRVolume *v, const MRPlane *plane, float *out);

/// World point of an ROI-coordinate point on the plane, and back (with signed distance along the normal).
MRVec MRPlaneTo3D(const MRPlane *p, MRPt pt);
MRPt MRPlaneFrom3D(const MRPlane *p, MRVec v, double *distance);

/// A square plane of `fov` mm at `spacing` mm, centred on `centre`, with the given (unit) axes.
MRPlane MRPlaneCentred(MRVec centre, MRVec row, MRVec col, double fov, double spacing);

#pragma mark - Midsagittal plane

/// The plane n·p = d (n unit, pointing to the patient's left).
typedef struct { MRVec n; double d; double score; } MRMidPlane;

/// Searches the plane of best left–right mirror symmetry of the head around `centre`
/// (tilt up to ±15° in both directions, ±20 mm offset). Returns 1 on success.
int MRFindMidsagittal(const MRVolume *v, MRVec centre, MRMidPlane *out);

/// In-plane axes for sagittal images of a midsagittal plane: row towards posterior, col towards inferior.
void MRSagittalAxes(MRVec n, MRVec *row, MRVec *col);

#pragma mark - 2D images

typedef struct {
    const float *img;   // w·h floats, row-major
    long w, h;
    double sx, sy;      // mm per pixel
} MRImage;

float MRImageSample(const MRImage *im, MRPt p);   // bilinear at an ROI-coordinate point

typedef struct { MRPt a, b; } MRLine;

/// Grows the region connected to `seed` (ROI coordinates) over pixels brighter than
/// csf + level·(tissue − csf), where tissue is the median within 3 mm of the seed and csf the 5th
/// percentile within 30 mm. The region never crosses a limiting line: the seed's side is kept
/// where a pixel lies alongside the line, up to extendMM beyond either end; farther out the line
/// does not limit (CSF does). extendMM < 0: the lines are infinite. The region stays within 45 mm
/// of the seed, loses bridges thinner than about 2 mm and has its holes filled. mask: w·h bytes,
/// 1 inside. Returns the pixel count (0 and a message on failure).
long MRGrowLimited(const MRImage *im, MRPt seed, const MRLine *limits, int nLimits, double extendMM,
                   double level, unsigned char *mask, double *thresholdOut, char *message, int messageSize);

/// Side of a line (+1 or −1) a point is on, or 0 when it lies beyond the line's ends by more than
/// extendMM (extendMM < 0: never 0).
int MRSegmentSide(const MRImage *im, MRLine l, double extendMM, MRPt pt);

/// Where a seed lies: 1 between the upper (pons–midbrain) and lower (pons–medulla) lines,
/// 2 above the upper line (and below the top of the midbrain, if that line is given; top may be
/// NULL), 0 elsewhere.
int MRClassifySeed(const MRImage *im, MRPt seed, MRLine upper, MRLine lower, const MRLine *top);

/// Floor of the fourth ventricle: a line fitted to the most posterior pons pixels (20–80 % of
/// the way from the upper to the lower line), from the top line's level (or 10 mm above the upper
/// line when top is NULL) to the lower line's.
int MRFloorFromPons(const MRImage *im, const unsigned char *pons, MRLine upper, MRLine lower, const MRLine *top, MRLine *floorOut);

/// Moves each end of the line a–b to the strongest edge within ±windowMM along the line.
/// brightObject: the structure between the ends is brighter than its surroundings (peduncles);
/// 0 for a dark structure (ventricles). Returns the number of ends moved.
int MRSnapLine(const MRImage *im, MRPt *a, MRPt *b, int brightObject, double windowMM);

#pragma mark - Outlines

/// Outer outline of the 4-connected region of `mask` that contains no holes, as pixel corners
/// (ROI coordinates), clockwise on screen. Returns the number of points (malloc'ed in *out).
int MRTraceOutline(const unsigned char *mask, long w, long h, MRPt **out);
/// Douglas–Peucker simplification of a closed outline; returns the new count (in place).
int MRSimplifyClosed(MRPt *pts, int n, double tolerance);
/// Area of a closed polygon in pixel units.
double MRPolygonArea(const MRPt *pts, int n);

#pragma mark - Indices

typedef struct {
    double pons, midbrain;          // mm²
    double mcp, scp;                // mm (means of both sides)
    double v3, fh;                  // mm
} MRMeasures;

/// NAN when an input is missing or not positive.
double MRComputeMRPI(const MRMeasures *m);
double MRComputeMRPI2(const MRMeasures *m);
double MRComputeMP(const MRMeasures *m);   // midbrain / pons

#ifdef __cplusplus
}
#endif

#endif
