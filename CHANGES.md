# Changes

## 1.1 (4 December 2026)
- Brush next to the Eraser: adds pixels to the pons or the midbrain (the region where the stroke
  starts), never past that region's lines. "Undo Stroke" undoes either.

## 1.0 (2 December 2026)
- First version: midline by symmetry, sagittal / oblique coronal (SCP) / axial (AC–PC)
  reformats, pons and midbrain grown as brush ROIs from two seeds, limited by three user-drawn lines, with a threshold slider (re-grown when a line, seed or the threshold changes), built-in eraser with undo, no labels on the step-2 ROIs, floor of the fourth ventricle,
  edge-snapping calipers with automatic sides, MRPI, MRPI 2.0, M/P, report in Russian or
  English, JSON record per study.
- Tool buttons stay blue while their tool is active; the sagittal images replace the series
  in its own window.
- Fixed: closing a window the plugin had opened crashed IsiX (the viewer was released once
  too often).
