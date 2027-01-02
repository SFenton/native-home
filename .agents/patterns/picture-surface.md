# Picture surface

`picture-surface` is a generic Studio-authored image and vector surface. It owns
regions with even-odd holes, paths, pins, list-backed zone editing and corner
controls. Geometry is normalized and orientation applies quarter turns followed
by screen-space flips. Pan and zoom preserve at least 25% visible; screen-space
marks and handles remain upright. Stale surfaces fade at 0.72 with a neutral
scrim above marks and below controls. No state is written while dragging.

Core: `ServerUIPictureSurface*.swift`, `MapControlFit.swift`, `MapOrientation.swift`.
UIKit: `UKServerUIPictureSurfaceView.swift`, `UKSurfaceDragRecognizer.swift`.
Tests: `PictureSurfaceGeometryTests`, `ServerUIPictureSurfaceTests`,
`PictureSurfacePerformanceTests` and hosted `UKHostedPictureSurface*`.
