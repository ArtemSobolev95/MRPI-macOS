//
//  NDGController.h — Neurodegeneration plugin for IsiX DICOM Viewer and Horos (formerly MRPI)
//
//  Three tabs: MRPI (described below); Huntington's disease caudate head indices (FH/CC and CC/IT
//  from 3 lines on one axial image); dementia visual rating scales with reference images
//  (NDGDementiaPane).
//
//  Guided, semi-automatic measurement of the Magnetic Resonance Parkinsonism Index (MRPI) and
//  MRPI 2.0 on a 3D T1-weighted series:
//    1. the plugin finds the midsagittal plane (left–right symmetry) and opens sagittal images
//       aligned to it;
//    2. you draw 3 limiting lines on the midsagittal image (midbrain–pons, pons–medulla, top of
//       the midbrain) and click a seed in each region; the pons and the midbrain tegmentum grow
//       as brush ROIs that never cross the lines, again whenever a line, a seed or the threshold
//       changes, and the plugin proposes the floor of the fourth ventricle;
//    3. you draw the middle cerebellar peduncles on parasagittal images and the superior
//       cerebellar peduncles on oblique coronal images the plugin builds parallel to the floor of
//       the fourth ventricle;
//    4. for MRPI 2.0, you draw the AC–PC line; the plugin builds axial images parallel to it for
//       the third ventricle and the frontal horns.
//  Lines snap to the nearest edges, sides are assigned automatically, and the indices update
//  as any outline or line is changed. The report sentence is copied to the clipboard.
//
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//

#import <Cocoa/Cocoa.h>

@class ViewerController;

@interface NDGController : NSObject <NSWindowDelegate>

+ (NDGController *)sharedController;
- (void)showForViewer:(ViewerController *)viewer;

@end
