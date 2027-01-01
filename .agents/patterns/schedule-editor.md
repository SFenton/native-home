# Schedule editor

The Studio-authored `sh.schedule-editor@1` shares `GenericScheduleController` and `UKServerUIScheduleEditorView`. HA schedule storage is range-only; JSON storage is canonical `{version:1,entries:[]}` and supports range, point and none. A JSON source must be valid before save, and unknown properties survive. Copy to Days clones entries and validates the complete result before a single save. Grouping is presentation only; one entry on two days is edited once.
