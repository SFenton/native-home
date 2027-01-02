# Patterns

W06: state tiles use document-authored styles; artwork is a staged asset or a same-origin HA entity picture. Inline alerts are condition-driven generic surfaces, not climate-specific nodes.

> **What:** cross-screen behaviors with one canonical component each. **Read when:** touching any shared behavior.

**The registry is the index.** [`contracts/patterns.json`](../../contracts/patterns.json) holds one record per pattern (canonical components, owned files, keywords, related patterns, status, regex guards) and [`contracts/components.json`](../../contracts/components.json) maps every shared view and modifier to its pattern, tests and system-API note. Ask it, do not scan this table: `python3 tools/pattern_guard.py which <path>…` (who owns a file), `index` (the compact index), `changed --base origin/main` (patterns your diff touches, and whether their docs moved) and no argument (validate the registry and run the guards, which `pr-checks` runs, with `components_index.py --check` and `jev_ask.py sync --check`). A new pattern needs its doc here, a record in the registry and a row below.

## Generic Primitives Index

The 99% Studio rule: compose and configure generic ServerUI primitives; hardcode only service-level/platform plumbing.

| Surface | Start here |
|---|---|
| Surface and navigation | [page-base](page-base.md), [page-backdrop](page-backdrop.md), [modal-sheet](modal-sheet.md), [modal-inventory](modal-inventory.md), [overlay](overlay.md), [routes](routes.md) |
| Grid and layout | [dynamic-grid](dynamic-grid.md), [hinge-avoidance](hinge-avoidance.md), [scroll-fit](scroll-fit.md), [scroll-frame-rate](scroll-frame-rate.md), [header-edge-fade](header-edge-fade.md) |
| Paging | [carousel](carousel.md), [page-indicator](page-indicator.md), [repeat-collection](repeat-collection.md) |
| Rows and tiles | [rows](rows.md), [module-list](module-list.md), [entity-tile](entity-tile.md), [action-tiles](action-tiles.md), [tile-swipe](tile-swipe.md), [check-row](check-row.md), [swipe-row](swipe-row.md), [list-row-removal](list-row-removal.md) |
| Tabs and form flow | [server-ui-tab-areas](server-ui-tab-areas.md), [server-ui-data-flow](server-ui-data-flow.md), [server-ui-form-flow](server-ui-form-flow.md), [settings-section](settings-section.md), [schedule-date-fields](schedule-date-fields.md), [option-picker](option-picker.md) |
| Controls | [continuous-commit](continuous-commit.md), [dial](dial.md), [thermostat-dial](thermostat-dial.md), [server-ui-chart-gauge](server-ui-chart-gauge.md), [floating-actions](floating-actions.md), [map-controls](map-controls.md) |
| Form inputs and schedules | [server-ui-form-flow](server-ui-form-flow.md), [schedule-editor](schedule-editor.md), [bound-inputs](bound-inputs.md), [schedule-date-fields](schedule-date-fields.md) |
| Feedback and presentation | [alerts](alerts.md), [state-message](state-message.md), [info-box](info-box.md), [status-rail](status-rail.md), [status-pill](status-pill.md), [server-ui-badges](server-ui-badges.md), [page-indicator](page-indicator.md), [tap-feedback](tap-feedback.md), [motion](motion.md), [design-tokens](design-tokens.md) |

### Superseded Domain Patterns (Do Not Extend)

> **Superseded — do not extend; delete when domain migrates to Studio.**

[bedroom-devices](bedroom-devices.md), [room-device-sheets](room-device-sheets.md), [room-overview-sheet](room-overview-sheet.md), [vacuum-sheet](vacuum-sheet.md), [valetudo-map](valetudo-map.md), [vacuum-lowering](vacuum-lowering.md), [media-remote](media-remote.md), [weather](weather.md).

## Pattern Registry

| Pattern | Canonical component | Web source |
|---|---|---|
| [tile-swipe.md](tile-swipe.md) | `HassUI/UIKitPort/Design/UKTileSwipeController.swift`, `HassDesign/TileSwipe.swift` | none (native only) |
| [continuous-commit.md](continuous-commit.md) | `HassDesign/ContinuousCommit.swift`, `HassUI/UIKitPort/ServerUI/UKServerUIContinuousCommit.swift` | Studio's generic drag and release slots |
| [map-controls.md](map-controls.md) | `HassUI/UIKitPort/Design/UKMapControlsView.swift`, `HassCore/Vacuums/MapControlFit.swift` | none (native only) |
| [dynamic-grid.md](dynamic-grid.md) | `HassDesign/DynamicGridLayout.swift` | `src/components/core/DynamicGrid.tsx` |
| [hinge-avoidance.md](hinge-avoidance.md) | `HassDesign/HingeAvoidance.swift`, `HassUI/UIKitPort/Design/UKFoldColumns.swift`, `HassUI/App/Layout/FoldColumns.swift` | none (iPhone Duo and iPad) |
| [action-tiles.md](action-tiles.md) | `HassDesign/TileActions/TileActionStrip.swift`, `HassDesign/TileActions/TileActionButtonStyle.swift`, `HassCore/TileActions/TileActionSpec.swift` | none (native convention) |
| [action-toast.md](action-toast.md) | `HassUI/UIKitPort/Design/UKActionToast.swift`, `UKNoticeCard.swift` | Studio Preview2 action toast |
| [entity-tile.md](entity-tile.md) | `HassUI/UIKitPort/Design/UKGlassTileView.swift` | `src/components/core/GlassTile.tsx` |
| [list-row-removal.md](list-row-removal.md) | `UIKitPort/Design/UKListUpdater.swift`; rules in `HassDesign/Motion/ListUpdateTransition.swift` | none (native) |
| [module-list.md](module-list.md) | `HassUI/UIKitPort/Design/UKModule.swift` | none (direction G inset list) |
| [check-row.md](check-row.md) | `HassDesign/CheckRow.swift` | `CheckboxRow` in `src/components/hass/` (chores, vacation) |
| [swipe-row.md](swipe-row.md) | `HassUI/UIKitPort/Design/UKSwipeActions.swift` | none (custom swipe row on a plain stack, iOS 18+; the List's swipe actions on iOS 17) |
| [scroll-frame-rate.md](scroll-frame-rate.md) | `HassUI/UIKitPort/Foundation/UKScrollRate.swift` | none (no app refresh-rate request while scrolling; scroll surfaces report to ScrollActivity) |
| [status-rail.md](status-rail.md) | `HassUI/UIKitPort/Design/UKLayoutViews.swift` | `src/components/hass/StatusRail.tsx` |
| [room-overview-sheet.md](room-overview-sheet.md) | `HassCore/Rooms/RoomOverview.swift` | `src/pages/AtAGlancePage.tsx` (`LightsSheet`, `OccupancySheet`, …) |
| [modal-sheet.md](modal-sheet.md) | `HassUI/UIKitPort/Design/UKHassModal.swift`, `HassUI/Common/ModalTabBar.swift` | `src/components/core/ModalSheet.tsx`, `ModalTabNav.tsx` |
| [scroll-fit.md](scroll-fit.md) | `HassUI/UIKitPort/App/Page/UKScrollFit.swift` | none (native scroll behavior) |
| [modal-inventory.md](modal-inventory.md) | `HassUI/UIKitPort/App/Page/UKShellSheet.swift` | none |
| [rows.md](rows.md) | `HassUI/UIKitPort/Design/UKRow.swift` | none |
| [page-base.md](page-base.md) | `HassUI/UIKitPort/App/Page/UKPageBody.swift`, `HassUI/UIKitPort/App/Page/UKPageViewController.swift` | none yet |
| [header-edge-fade.md](header-edge-fade.md) (pages and modals use the system soft scroll-edge effect, `headerSoftEdge()`; mask fallback before iOS 26, R10) | `HassDesign/HeaderEdgeFade.swift` | `src/hooks/ui/useScrollMask.ts` (FestivalNativeApps `ModalTopEdgeFade`) |
| [page-backdrop.md](page-backdrop.md) | `HassUI/Common/HouseBackdrop.swift` | `src/components/shell/AppShell.module.css` `.backdrop` |
| [media-remote.md](media-remote.md) | `HassUI/Features/MediaRemote/MediaRemoteControls.swift` | `src/components/hass/MediaRemoteModalContent.tsx` |
| [floating-actions.md](floating-actions.md) | `HassDesign/FloatingActionBar.swift`, `HassUI/UIKitPort/Design/UKForm.swift` | `src/components/core/FloatingActionButton.tsx`, `src/components/shell/DashboardFloatingAction.tsx` |
| [image-card.md](image-card.md) | `HassDesign/ImageCard.swift` | `src/components/hass/recipes/RecipeCard.tsx` |
| [vacuum-sheet.md](vacuum-sheet.md) | `HassUI/UIKitPort/ServerUI/UKServerUIVacuumView.swift` | `src/components/hass/VacuumCard.tsx` |
| [overlay.md](overlay.md) | `HassUI/UIKitPort/ServerUI/UKServerUIOverlay.swift` | none (native only) |
| [server-ui-tab-areas.md](server-ui-tab-areas.md) | `HassUI/UIKitPort/ServerUI/UKServerUITabAreas.swift` | none (native only) |
| [server-ui-badges.md](server-ui-badges.md) | `HassUI/UIKitPort/ServerUI/UKServerUIBadgeViews.swift` | none (native only) |
| [server-ui-data-flow.md](server-ui-data-flow.md) | `HassCore/ServerUIFlow/ServerUIFlowSession.swift` | none (native only) |
| [server-ui-form-flow.md](server-ui-form-flow.md) | `HassCore/ServerUIFormFlow/ServerUIFormFlowEngine.swift`, `HassUI/UIKitPort/ServerUI/UKServerUIFormFlowFactory.swift` | none (native only) |
| [server-ui-chart-gauge.md](server-ui-chart-gauge.md) | `HassUI/UIKitPort/Design/UKChartView.swift`, `UKLinearGaugeView.swift` | none (the Studio's `chart` and `gauge` nodes) |
| [dial.md](dial.md) | `HassUI/UIKitPort/Design/UKDialView.swift`, `UKDialControlView.swift`, `UKArcTrackView.swift` | none (the Studio's `dial`, `dial-control` and `arc-track` nodes) |
| [vacuum-lowering.md](vacuum-lowering.md) | `HassCore/ServerUIComposition/ServerUIVacuumLowering.swift` | `src/components/hass/VacuumCard.tsx` |
| [valetudo-map.md](valetudo-map.md) | `HassUI/UIKitPort/Features/Vacuums/UKValetudoMapView.swift`, `HassCore/Vacuums/ValetudoMap.swift` | `src/components/hass/ValetudoMapCard.tsx` |
| [thermostat-dial.md](thermostat-dial.md) | `HassDesign/ThermostatDial/ThermostatDial.swift` | `src/components/hass/CircularControlDial.tsx` |
| [schedule-date-fields.md](schedule-date-fields.md) | `HassUI/UIKitPort/Design/UKScheduleDateFields.swift` | `NativePickerField` in `ScheduleConfirmationForm` |
| [alerts.md](alerts.md) | `HassUI/Common/AlertCopy.swift` | none (native only) |
| [state-message.md](state-message.md) | `HassUI/UIKitPort/Design/UKStateMessage.swift` | `EmptyState` |
| [info-box.md](info-box.md) | `HassDesign/InfoBox.swift` | `src/components/core/InfoBox.tsx` |
| [page-indicator.md](page-indicator.md) | `HassDesign/PageIndicator.swift` | none (native only; web carousel dots) |
| [carousel.md](carousel.md) | `HassCore/ServerUIComposition/ServerUICarouselLayout.swift`, `HassUI/UIKitPort/Design/UKCarouselView.swift` | Studio CarouselTrack |
| [status-pill.md](status-pill.md) | `HassDesign/StatusPill.swift` | `src/components/core/StatusPill.tsx` |
| [option-picker.md](option-picker.md) | `HassDesign/OptionPickerSheet.swift` | `src/components/core/OptionPickerDialog.tsx` |
| [bedroom-devices.md](bedroom-devices.md) | `HassUI/Features/Bedroom/BedSideSheet.swift`, `HassUI/Features/Bedroom/WakeLightSheet.swift` | `src/components/hass/wakeLights/`, Bed in `DashboardViewPage.tsx` |
| [room-device-sheets.md](room-device-sheets.md) | `HassUI/UIKitPort/Features/RoomDevices/UKRoomDeviceSheets.swift`, `HassUI/UIKitPort/Features/RoomDevices/UKRoomDeviceSheets.swift` | `src/components/hass/*ModalContent.tsx` (fan, grill) |
| [settings-section.md](settings-section.md) | `HassUI/UIKitPort/Design/UKSettingsSection.swift` | `src/components/core/SettingsSection.tsx` |
| [derived-value.md](derived-value.md) | `HassCore/Derived/DerivedValue.swift` | none (web re-selects per consumer; native has Observation) |
| [optimistic-actions.md](optimistic-actions.md) | `HassCore/Optimism/OptimisticActions.swift` | `src/hooks/useOptimisticState.ts`, `src/components/hass/optimisticActionState.ts` |
| [tap-feedback.md](tap-feedback.md) | `HassDesign/TapFeedback.swift`, `HassDesign/TransientFailure.swift` | none (native only) |
| [content-gate.md](content-gate.md) | `HassUI/UIKitPort/Design/UKContentGate.swift` | `src/components/hass/recipes/useRecipeCollection.ts` (criteria phases) |
| [image-cache.md](image-cache.md) | `HassDesign/Images/ImagePipeline.swift`, `HassUI/UIKitPort/Design/UKImageViews.swift` | browser HTTP cache (`decoding="async"` images) |
| [avatar.md](avatar.md) | `HassCore/Profile/PersonAvatars.swift` | none (native only; Home Assistant `person.*` `entity_picture`) |
| [telemetry.md](telemetry.md) | `HassTelemetry/Telemetry.swift` | none (native only) |
| [weather.md](weather.md) | `HassUI/UIKitPort/Features/Home/UKWeatherCarousel.swift` | `src/components/hass/WeatherSummary.tsx`, `useWeatherForecasts.ts`, `weatherPresentation.ts`, `weatherDayBriefing.ts` |
| [video-player.md](video-player.md) | `HassUI/Features/Streams/StreamPool.swift`, `HassUI/Features/Streams/StreamLiveModel.swift`, `HassCore/Streams/StreamState.swift`, `HassUI/UIKitPort/Features/Streams/UKStreamVideoView.swift`, `HassUI/UIKitPort/Features/Streams/UKStreamVideoView.swift` | `go2rtc` `www/stream-manager.js`, `rtcStreamRetention.ts` |
| [routes.md](routes.md) | `HassCore/Routes/RouteRequest.swift`, `HassCore/Push/PushLink.swift`, `FentonActivityModel/RouteCatalog.swift`, `Apps/iOS/RouteEntity.swift` | none (native; authored by the Studio) |
| [resume-lifecycle.md](resume-lifecycle.md) | `HassTelemetry/ResourceCensus.swift`, `HassUI/Diagnostics/ResourceCensusProbe.swift`, `HassUI/UIKitPort/Design/UKPaging.swift` | none (native only) |
| [motion.md](motion.md) | `HassDesign/Motion/MotionTokens.swift` | none (native; rules in `design/motion.md`) |
| [ticker.md](ticker.md) | `HassDesign/TickerLabel.swift` | none (native only) |
| [design-tokens.md](design-tokens.md) | `HassDesign/HassTokens.swift` | `src/styles/tokens.css` |
| [copy.md](copy.md) | `HassCore/Weather/WeatherCopy.swift`, `HassCore/Text/PluralCopy.swift` | `src/i18n/copy.ts` |

## Reuse rules

Standing rules from the duplication audit (evidence: [archive/audit](../archive/audit/README.md)).

- Before writing a helper, grep `HassCore/Entities`, `HassCore/Connection` and `HassDesign` for it. Feature folders hold feature logic only; infrastructure types live in those three places.
- A second copy of anything a pattern record already covers is a major review finding. Extend the shared one instead.
- Every file in `HassUI/Features/Gallery` is wrapped in `#if DEBUG`. Production code reaches the galleries only through `ComponentGallery.requested` and `galleryLastCallBanner()`, which is a no-op in Release.
- Journeys subclass `JourneyTestCase` ([devices](../testing/apple/devices.md)).
- Warnings and errors use `InlineAlert`; Form section headers and footers use `FormHeader`/`FormFooter` (the system secondary label is about 3.3:1 on the sheet background).

See [repeat collection](repeat-collection.md) for keyed rows, section scope and retained actions, and [carousel](carousel.md) for static and repeating tracks.

- [House configuration facades](house-config-facade.md)
- [Scene ground](scene-ground.md)
