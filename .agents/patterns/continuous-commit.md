# Continuous commit

The generic value coordinator is `HassDesign/ContinuousCommit.swift`; `UKServerUIContinuousCommit.swift` owns its single UIKit timer and event dispatch. The reducer is Foundation-only, and `HassUI` maps the authored policy into it. Local writes are immediate; calls share a single in-flight unit and latest-wins queue. A final changed value is always attempted on release; cancel never emits release.

Linked controls use `ContinuousFollow.swift` to map parent movement to each child's own commit lane. The surface-scoped `UKServerUIContinuousLinks.swift` registry owns registration, drag arbitration and held aggregate refresh; it never dispatches a parent's action while following. A child keeps its displayed value across the commit echo hold, and a detached child is cancelled instead of being left in drag.

## Owned files

- `apple/Sources/HassDesign/ContinuousCommit.swift`: pure reducer, state, effects and wake deadlines.
- `apple/Sources/HassDesign/ContinuousFollow.swift`: pure follow range, affine mapping and child-lane reducer.
- `apple/Sources/HassCore/ServerUIComposition/ServerUIContinuousFollow.swift`: closed follow shape and surface reference rules.
- `apple/Sources/HassUI/UIKitPort/ServerUI/UKServerUIContinuousLinks.swift`: per-surface lane registration and follow dispatch.
- `apple/Sources/HassCore/ServerUIComposition/ServerUIContinuousCommit.swift`: policy and event action models.
- `apple/Sources/HassCore/ServerUIComposition/ServerUIContinuousCommitShape.swift`: closed policy and event shapes.
- `apple/Sources/HassCore/ServerUIComposition/ServerUIContinuousCommitCompiler.swift`: event and local reference validation.
- `apple/Sources/HassUI/UIKitPort/ServerUI/UKServerUIContinuousCommit.swift`: timer and renderer event adapter.
- `apple/Sources/HassUI/UIKitPort/ServerUI/UKServerUITileSwipe.swift`: tile binding.
- `apple/Sources/HassUI/UIKitPort/ServerUI/UKServerUIDialControl.swift`: generic dial lanes and binding.
- `apple/Sources/HassUI/UIKitPort/Design/UKValueSliderRow.swift`: generic authored slider.
- `apple/Sources/HassUI/UIKitPort/Design/UKDialControlView.swift`: dial gestures.
- `apple/Sources/HassUI/UIKitPort/ServerUI/UKServerUIShellPrimitives.swift`: bound and local control hosting.
- `apple/Sources/HassUI/UIKitPort/ServerUI/UKServerUIControlBinding.swift`: bound control event routing.
- `apple/Sources/HassUI/UIKitPort/ServerUI/UKServerUICallRunner.swift`: call completion and optimistic clearing.
- `apple/Sources/HassUI/UIKitPort/ServerUI/UKServerUIRenderer.swift`: call dispatch.
- `apple/Sources/HassUI/UIKitPort/ServerUI/UKServerUIDataParts.swift`: dial call and event dispatch.
- `apple/Sources/HassUI/UIKitPort/ServerUI/UKServerUIPage+Rules.swift`: bound slider dispatch.
- `apple/Sources/HassDesign/ThermostatDial/DialControlMath.swift`: generic dial edit and drag preview.
- `apple/Tests/HassDesignTests/ContinuousCommitTests.swift`: reducer vectors and direct invariants.
- `apple/Tests/HassDesignTests/ContinuousFollowTests.swift`: shared affine, aggregation, session and commit vectors.
- `apple/Tests/HassCoreTests/ServerUIContinuousCommitShapeTests.swift`: closed shape and semantics.
- `apple/Tests/HassCoreTests/ServerUIContinuousFollowCompilerTests.swift`: surface and component-reference validation.
- `apple/Apps/iOSTests/UKHostedContinuousFollowTests.swift`: UIKit arbitration, hold and generic tile/slider interoperability.
- `apple/Tests/HassTestSupport/DelayedMockServiceCaller.swift`: deterministic service completion.

## Guards

- `continuous-commit/no-domain-drag-engine`: the reducer contains no domain-specific drag rules.
- `continuous-commit/no-domain-drag-runtime`: the runtime contains no domain-specific drag rules.
- `continuous-commit/no-domain-drag-swipe`: swipe binding contains no domain-specific drag rules.
- `continuous-commit/no-domain-drag-dial`: dial binding contains no domain-specific drag rules.
- `continuous-commit/no-domain-drag-slider`: the slider contains no domain-specific drag rules.
- `continuous-commit/no-domain-drag-dial-view`: the dial view contains no domain-specific drag rules.
