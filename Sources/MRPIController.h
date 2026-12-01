//
//  MRPIController.h — MRPI plugin for IsiX DICOM Viewer and Horos
//
//  Guided, semi-automatic measurement of the Magnetic Resonance Parkinsonism Index (MRPI) and
//  MRPI 2.0 on a 3D T1-weighted series:
//    1. the plugin finds the midsagittal plane (left–right symmetry) and opens sagittal images
//       aligned to it;
//    2. you draw the pons–midbrain and pons–medulla borders on the midsagittal image; the plugin
//       grows the pons and the midbrain tegmentum from seeds it finds (finding the top of the
//       midbrain too), re-grows them whenever a line is moved, and proposes the floor of the
//       fourth ventricle;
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

@interface MRPIController : NSObject <NSWindowDelegate>

+ (MRPIController *)sharedController;
- (void)showForViewer:(ViewerController *)viewer;

@end
