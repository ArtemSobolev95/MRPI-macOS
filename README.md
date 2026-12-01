# MRPI for IsiX and Horos (macOS)

Guided, semi-automatic measurement of the **Magnetic Resonance Parkinsonism Index (MRPI)** and
**MRPI 2.0** on a 3D T1-weighted series, for the **IsiX DICOM Viewer** and **Horos**.

The plugin sets up the measurement planes, outlines the pons and midbrain, snaps your calipers to
the edges, assigns sides and calculates the indices. You place the anatomical landmarks and check
every outline and line.

    MRPI     = (pons area / midbrain area) × (MCP width / SCP width)          Quattrone 2008
    MRPI 2.0 = MRPI × (third ventricle width / frontal horn width)              Quattrone 2018

> A measurement aid, not a diagnosis. MRPI values depend on the method, the scanner and the
> cohort. Published cut-offs come from manual measurements in selected cohorts. Check every
> outline and line before you report a value.

## Download

Version **1.0** has not been released yet. Build it from source (below). Packages will appear
here after testing.

The App Store version of IsiX loads no plugins; use the
[GitHub build of IsiX](https://github.com/ThalesMMS/IsiX-DICOM-Viewer-macOS/releases).

## What it does, step by step

Open a **3D T1-weighted series** (MPRAGE, BRAVO, TFE…, slices ≤ 1.5 mm, any acquisition
plane), then *Plugins › ROI Tools › MRPI (Parkinsonism Index)*. A panel opens.

1. **Planes: click "Start: Sagittal Images".** The plugin finds the midsagittal plane from the
   head's left–right symmetry (tilts up to ±15°). It then opens a new series of 61 sagittal images
   aligned to that plane, 1 mm apart, on its middle image. If the head is straight in a sagittal
   acquisition, you can choose *Midline: the current sagittal image* instead.
2. **Pons and midbrain: draw two lines.** On the midsagittal image, draw two lines across the
   brainstem (the line tool is already selected):
   1. between **midbrain and pons**: superior pontine notch to the inferior edge of the
      quadrigeminal plate;
   2. between **pons and medulla**: through the inferior pontine notch (by the method, parallel to
      the first).

   That's all. The plugin places the seeds itself and grows the **pons** (red) between the lines,
   and the **midbrain tegmentum** (orange) above the first line, tectum excluded. It grows tissue
   brighter than the halfway level between CSF and brainstem, and cuts bridges thinner than about
   2 mm (the superior medullary velum, for example). The **top of the midbrain** (dashed yellow)
   is found automatically: it is where the tissue band above the tegmentum stops at CSF, narrows
   to a stalk, or widens into the diencephalon (6–22 mm above the first line).
   **Move any of the three lines and both regions grow again** as soon as you release the mouse.
   Once you move the top line, it stays where you put it. Drag outline points for small
   corrections; **Grow Again** redoes the outlines from the lines. The plugin also proposes the
   **floor of the fourth ventricle** (blue line), which sets the plane of the SCP images. Drag
   it if needed.
3. **Cerebellar peduncles.**
   - **Draw MCP**: the viewer moves 16 mm off the midline. Scroll to the parasagittal image that
     best shows the MCP. Draw a line from its upper to its lower border, then do the other side.
   - **Draw SCP**: the plugin opens oblique coronal images parallel to the floor of the fourth
     ventricle (0.4 mm pixels, 1 mm apart). Go backwards to the first image where the inferior
     colliculi and the SCPs separate. Measure each SCP from its medial to its lateral border, at
     the middle of the peduncle, on 3 consecutive images per side. The plugin averages them.
4. **MRPI 2.0 (optional).** Draw the **AC–PC** line on the midsagittal image. The plugin opens
   axial images parallel to it, starting at the AC–PC level.
   - **3rd Ventricle**: draw 3 left-to-right lines at the AC–PC level (front, middle, back). They
     are averaged.
   - **Frontal Horns**: draw a line at their largest left-to-right width, higher up. The largest
     line counts.

**Sides** come from each line's position relative to the midsagittal plane. A line drawn on the
midline is rejected. With *Snap lines to the nearest edges* on, each end of a line moves to the
strongest edge within ±2 mm along it. For peduncles, that's where tissue meets CSF or a
darker border; for ventricles, where CSF meets tissue. Turn snapping off to keep your lines
exactly as drawn.

The **Results** box updates as you edit any outline or line. It shows the areas, each side's
mean width (with the number of lines), M/P, MRPI and MRPI 2.0, flagged against the cut-offs.
**Copy Report** puts a sentence on the clipboard, in Russian (decimal comma) or English.
Each copy is also recorded in `~/Library/Application Support/MRPI/<StudyInstanceUID>.json`.

You can draw the outlines yourself instead. Use the closed polygon tool on the midsagittal image
and name the outlines `MRPI Pons` and `MRPI Midbrain`. They are then used like the plugin's own.

### Cut-offs (editable in the panel)

| Index | Default | Meaning | Source |
|---|---|---|---|
| MRPI | ≥ 13.55 | PSP vs Parkinson's disease | Quattrone et al., Radiology 2008 |
| MRPI 2.0 | ≥ 2.18 | PSP-parkinsonism vs Parkinson's disease / controls | Quattrone et al., Parkinsonism Relat Disord 2018 |

Other published values include MRPI ≥ 12.85 (PSP vs MSA-P, Quattrone 2008) and MRPI 2.0 ≥ 2.50
(PSP-Richardson syndrome, Quattrone 2018). Automated methods have their own cut-offs, for
example MRPI 13.88 and MRPI 2.0 2.70 (Quattrone et al., Mov Disord 2022). Specificity falls
over about 80 years of age, and in normal-pressure hydrocephalus MRPI 2.0 overlaps with PSP.

### Notes and limits

- The generated sagittal, oblique coronal and axial images are **in-memory series**: they are
  not saved in the database. Closing them loses the ROIs drawn on them, but the last copied
  result stays in the JSON record. For the SCP or axial images to be rebuilt (after you move the
  floor line, for example), close their window and click the button again.
- Reformatted images are interpolated (trilinear) from the original voxels; they are as sharp as
  the acquisition allows.
- The outlines use simple thresholding and region growing, not a trained model. Expect to touch
  them up, for example where the basilar artery is bright after contrast, or when the aqueduct
  isn't visible.
- The midline search assumes a roughly symmetric head. With large lesions or a strong
  asymmetry, use *the current sagittal image*.

## Build from source

Needs the Xcode command line tools (full Xcode for `ibtool`).

    ./build.sh install                 # IsiX build, installed in ~/Library/Application Support/IsiX/Plugins
    TARGET=horos ./build.sh install    # Horos build
    TARGET=isix ./package.sh; TARGET=horos ./package.sh   # → dist/*.zip

Or double-click **Build and install for IsiX.command**.

The image processing (`Sources/MRPICore.c`) is plain C, with tests on synthetic phantoms. They
cover the midline search, the outlines of a tilted brainstem phantom, edge snapping and the
indices. Run them on any machine with:

    cc -O2 -I Sources Tests/test_core.c Sources/MRPICore.c -lm -o test_core && ./test_core

## Licence

MRPI: BSD 3-Clause, © 2026 Artem Sobolev (see [LICENSE](LICENSE)).
`third_party/` holds viewer headers under the LGPL v3 (see `third_party/COPYING.LESSER`).
