# Weather sheet (modal)
> **What:** the full-height forecast sheet the Home weather card opens: hero, Today briefing, hourly Conditions in three modes, seven days and the Highlights tiles over the condition gradient. **Read when:** you change `WeatherSheet` or any `Weather*Panel`, or need the sheet's states.
- Mockup: [weather-sheet.html](weather-sheet.html) · status shipped · reviewed 2026-10-23
- Source: `apple/Sources/HassUI/UIKitPort/Features/Home/UKWeatherSheet.swift`, `UKWeatherViews.swift`, `UKWeatherAtmosphereView.swift`, `UIKitPort/Design/UKHassModal.swift` · Spec: `.agents/patterns/weather.md`, `.agents/pages/home/spec.md` · Patterns: weather, modal-sheet, dynamic-grid
- States covered: default (rain), loading, error, empty, offline, stale-error, scenes (sunny, clouds, fog, storm with hazard, snow, night), air-quality hazard, no AQI, AQI unavailable, precipitation and wind modes, calm wind, scrolled to the seven days and the Highlights, long text, large, closed (presenter), ax5
- Motion: rain and snow streaks (still under Reduce Motion, no decoration under Reduce Transparency), compass needle (short way round), mode switch (quick), rail marker (standard), page dots. Transitions: present from the card, dismiss
- Reopen: an opted-in sheet returns to its authored initial mode after completed dismissal. Back or a canceled dismissal keeps the selected mode.
- Devices: iPhone, Duo folded, Duo unfolded landscape, iPad portrait and landscape (704 pt page sheet). Always dark in either system appearance
- Open notes: the sheet has no medium or fitted detent (only `.full`); patterns/weather.md says `scrollTargetBehavior(.paging)` but the code hosts a UIKit PagedRow; sun times and glyphs are stand-ins; unfolded Duo placement not run on a simulator
