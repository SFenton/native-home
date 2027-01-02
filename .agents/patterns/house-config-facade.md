# House configuration facades

`HouseConfig*.swift` owns typed access to the live house document. Computed facade properties must stay computed: a static `let` freezes the first value across a house configuration flip. `Dictionary(uniqueKeysWithValues:)` is forbidden in facade readers because server data can repeat a key; use `uniquingKeysWith: { first, _ in first }`.

The `house-config-facade` pattern owns both guards. `tools/tests/test_pattern_guard.py` seeds violations and verifies that unrelated code is not reported.

## Guards

- `house-config-facade/static-let-reads-house-facade`
- `house-config-facade/unique-keys-in-facade-files`
