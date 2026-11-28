# Tonight or All Nights? (modal)
> **What:** the native confirmation on the Bed dial asking whether the new target should also become the schedule stage’s recurring level. **Read when:** you change the scope prompt or its target commit flow.
- Mockup: [bed-temperature-scope-sheet.html](bed-temperature-scope-sheet.html)
- Source: `UKServerUIBedroomControl.showScope`, `ServerUIBedroomControl.Scope`, `BedSideController.ScopeRequest`
- States: Asleep, Bedtime, Dawn, AX5; dark and light
- Devices: iPhone, Duo and iPad. UIKit anchors the popover and repositions it when the window changes. On iOS 26+ at accessibility text sizes, it uses a source-free action sheet with scrollable copy and choices, not a second page sheet.
- Cancel or an outside tap keeps the new target for tonight. Only All Nights writes the recurring level.
