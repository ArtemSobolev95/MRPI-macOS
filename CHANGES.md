# Changes

## 2.1 (26 December 2026)
- Kipps scale: reference images for the **frontal** grades (superomedial/dorsolateral and orbital
  cortex, 0–4) and the **posterior temporal** grades (0–4), next to the anterior temporal ones. A
  switch chooses the region; each has its own slice, grades and sources. All six scores stay visible.
- The frontal images were rated with the related scale of Davies et al. The posterior temporal images
  are examples with the same MTA grade, because Kipps' own are not openly licensed.

## 2.0 (18 December 2026)
- Renamed **Neurodegeneration** (was MRPI). The installers remove the old MRPI plugin. The panel
  has three tabs: *MRPI (PSP)* (unchanged), *Huntington* and *Dementia scales*. One report-language
  choice for all tabs.
- Huntington tab: frontal horn width (FH), intercaudate distance (CC) and inner table width (IT)
  drawn on one axial image, with the Radiopaedia diagram (F. Gaillard) and line colours matching it (the next tool is selected for you; FH and CC can snap to the ventricle
  walls), FH/CC and CC/IT with the normal ranges of Ho et al. 1995, report sentence.
- Dementia scales tab: MTA (Scheltens), ERICA (Enkirch), posterior atrophy (Koedam), GCA
  (Pasquier) and Kipps lobar atrophy, each with reference images from open-access papers (click to
  enlarge), grades, cut-offs, scores per side (MTA cut-off from the patient's age) and a report
  sentence. Reference images are the full-resolution originals from the articles' PDFs (sharp on
  Retina screens) and can be replaced by your own in
  `~/Library/Application Support/Neurodegeneration/References/`.

## 1.1 (4 December 2026)
- Floor of the fourth ventricle fitted to the straight middle of the pons' posterior edge (30–85 %
  of its height, outliers dropped): the curve towards the superior medullary velum no longer tilts
  its top backwards.
- New toolbar icon (a hummingbird).
- Two lines are enough: the top of the midbrain is now an optional third line, for when the
  midbrain grows up into the diencephalon (the CSF usually stops it).
- Brush next to the Eraser: adds pixels to the pons or the midbrain (the region next to where the
  stroke starts), never into the other region or across a line. "Undo Stroke" undoes either.
- Fixed: the lines limited growing as if infinite, so the midbrain–pons line, extended past the
  superior pontine notch, cut off the front of the pons. They now limit alongside themselves and
  3 mm past their ends.

## 1.0 (2 December 2026)
- First version: midline by symmetry, sagittal / oblique coronal (SCP) / axial (AC–PC)
  reformats, pons and midbrain grown as brush ROIs from two seeds, limited by three user-drawn lines, with a threshold slider (re-grown when a line, seed or the threshold changes), built-in eraser with undo, no labels on the step-2 ROIs, floor of the fourth ventricle,
  edge-snapping calipers with automatic sides, MRPI, MRPI 2.0, M/P, report in Russian or
  English, JSON record per study.
- Tool buttons stay blue while their tool is active; the sagittal images replace the series
  in its own window.
- Fixed: closing a window the plugin had opened crashed IsiX (the viewer was released once
  too often).
