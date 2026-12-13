# Option picker

> **What:** picking one value from a short list in a sheet. **Read when:** a control opens a list of options (input_select modes, HVAC modes).

- `OptionPickerSheet(title:options:selected:identifierPrefix:choose:)` (`HassDesign/OptionPickerSheet.swift`, web `OptionPickerDialog` with `presentation="sheet"`). Present it with `.presentationDetents([.medium, .large])`.
- Rows are 44 pt or taller, show the label, an optional `GradientSwatch`, and a checkmark on the current value; the current row carries `.isSelected`. Choosing calls `choose` only for a new value, then dismisses.
- The sheet has an opaque grouped background at every detent. At the medium detent, the default glass let a page's colored tiles show through the rows and fail text contrast.
- Row identifiers are `<prefix>.<value>`.
- Use `UKSegmentedChoice` for two to four short inline choices. At accessibility sizes its native pop-up grows past 44 pt
  to wrap the current choice without shrinking ([HIG Dynamic Type](https://developer.apple.com/design/human-interface-guidelines/typography#Supporting-Dynamic-Type)).
  At default sizes use `segmentedControls[identifier].buttons[title]`. Use `modalTabBar` for sheet sections and this picker for swatches or longer choices.
- Choose-one rows are `FilterOptionRow(title:subtitle:swatch:isSelected:action:)` (`HassDesign/FilterSheet.swift`): this sheet, the sort/filter sheets and the inventory sheets all draw it, so the checkmark, 44 pt height and `.isSelected` trait exist once. `SelectableOptionRow` (`SettingsSection.swift`) is the card variant with an icon and detail, used by the presence override. Moving either onto a system `Picker` changes the drawn row and needs a propose-first.
- Options may carry a symbol and a hint (`sh.choice-icons@1`): segments draw images, each is an accessibility element with the hint after, and the menu shows both.
- Form-flow date presets use the same single-choice checkmark row rule; [server-ui-form-flow](server-ui-form-flow.md) owns their evaluation and placement.
