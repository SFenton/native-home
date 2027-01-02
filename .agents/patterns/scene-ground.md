# Scene ground

`UKSceneGroundView` mounts behind sheet content. `SceneClock` owns 244-second wrap and 0.8-second fades; `ScenePalette` owns sRGB stops and Increase Contrast; `SceneShaderSource` embeds the shared corpus shader. The gradient is visible immediately. Metal falls back only on absent or failed compilation. Covered, hidden, offscreen and inactive scenes stop their display link; Reduce Motion draws one still frame.

Owned files: `SceneClock.swift`, `ScenePalette.swift`, `SceneShaderSource.swift`, `UKSceneShaderCache.swift`, `UKSceneGroundView.swift`.
