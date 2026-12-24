# Apple API lookup

> **What:** how to confirm an Apple API exists, and on which OS versions, before using it. **Read when:** writing or changing Swift that calls an Apple API you have not confirmed in this repository or the SDK, or writing a rung-0 note.

## Look it up

1. **Search the repository first.** Shipping code that already calls the API shows the house usage and its fallback.
2. **Sosumi, when its tools are available** (an MCP server named `sosumi`): `searchAppleDocumentation` finds the page, then `fetchAppleDocumentation` reads it by path, for example `/documentation/uikit/uibutton`. Read the page; a search result alone is not enough.
3. **The SDK decides.** Use it when Sosumi is missing, or when a page is unclear or disagrees with the compiler:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)   # Watch: --sdk watchsimulator
grep -rn 'glassButtonConfiguration' "$SDK/System/Library/Frameworks/UIKit.framework/Headers"
```

UIKit is mostly declared in `Headers/*.h`; SwiftUI is in `Modules/*.swiftmodule/*.swiftinterface`.

## Rules

- Use only symbols you have seen on a documentation page, in the SDK or in this repository. If you cannot find one, say so; never guess a name or a parameter.
- Compare each symbol's availability with the deployment targets in `apple/project.yml`. A newer symbol needs `if #available` (or `@available`) and a working fallback: calling it without one is a compile error, not a no-op. "No backwards compatibility" in [AGENTS.md](../../../AGENTS.md) is about our own superseded code, not supported OS versions.
- The page you read is the documentation precedent for a rung-0 note ([change-loop](../../workflow/change-loop.md#rung-0)). Check each later iOS major version too, as that note requires.
- Apple's pages often show a macOS variant. Do not add it: macOS is not a target.
- Search with Apple API names only. Sosumi is a public web service: never send it repository code, file paths, entity ids, house data or credentials ([security](../../workflow/security.md)).

## Compile what you changed

`swift test` compiles for the Mac host, so it skips every `#if os(iOS)` file. A pass there says nothing about UIKit code. After changing iOS code, build the app for iOS:

```bash
tools/uikit_build.sh
```

- The script waits for the shared build slot ([capacity](capacity.md)); let it wait rather than calling `xcodebuild` around it. You can skip it when `tools/ios_uitest.sh` already compiled the same change.
- `tools/uikit_typecheck.sh <DIR>` is a faster first pass while editing, not a replacement: a type check misses errors that only a full compile reports, such as changing a property of a `let` configuration that was assigned in an `if`/`else`.
- Fix the errors your change caused before reporting it done, and report errors that were already there. If you could not build, say so.
- The build comes on top of the [test tiers](../../testing/apple/README.md#test-tiers); it replaces none of them.
