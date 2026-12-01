//
//  MRPIFilter.m — MRPI plugin for IsiX DICOM Viewer and Horos
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//

#import "MRPIFilter.h"
#import "MRPIController.h"

@implementation MRPIFilter

- (void) initPlugin
{
    [MRPIController sharedController];
}

- (long) filterImage:(NSString*) menuName
{
    [[MRPIController sharedController] showForViewer:viewerController];
    return 0;
}

@end
