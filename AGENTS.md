# Banana Intelligence

macOS 27+ menu bar translator: local MLX model (Hy-MT2) + OpenAI-compatible cloud fallback, with Chrome / Safari extensions.
Design decisions live in `docs/DECISIONS.md` (binding) and `docs/ARCHITECTURE.md`.

## Build and test

Requires XcodeGen and an Xcode that ships a macOS 27+ SDK plus its Metal Toolchain
(`xcodebuild -downloadComponent MetalToolchain`). `scripts/build.sh` picks the right Xcode.

```bash
scripts/build.sh build Debug          # xcodegen generate + xcodebuild
scripts/build.sh test Debug           # BananaCore unit tests (Swift Testing)
node --test WebExtension/tests/*.test.js   # extension unit tests (no dependencies)
```

Opt-in integration tests (environment is forwarded with the `TEST_RUNNER_` prefix):

```bash
TEST_RUNNER_BANANA_MLX_E2E=1 scripts/build.sh test Debug     # real Hy-MT2 from ~/.cache/huggingface/hub
TEST_RUNNER_BANANA_NET_E2E=1 scripts/build.sh test Debug     # both download endpoints
TEST_RUNNER_BANANA_OPENAI_KEY=... TEST_RUNNER_BANANA_OPENAI_BASE_URL=... TEST_RUNNER_BANANA_OPENAI_MODEL=... scripts/build.sh test Debug
scripts/test-native-host.py <Banana.app>    # Chrome native messaging protocol against the real binary
<Banana.app>/Contents/MacOS/Banana --ocr <image.png> [--source en]   # OCR child mode: prints recognized lines as JSON
node scripts/e2e-chrome.mjs <Banana.app>    # headless Chrome: page translation (needs the cloud API configured)
BANANA_E2E_URL=https://… node scripts/e2e-chrome.mjs <Banana.app>   # survey: list what gets translated on a real page
```

Notes:

- Build products go to `~/Library/Developer/Xcode/DerivedData/Banana-build-<Xcode build>` on purpose: test runners
  under `~/Documents` hang on a folder-access prompt. Tests must not read repo files at runtime for the same reason.
- Signing uses "Apple Development" (Debug) / "Developer ID Application" (Release). On a locked keychain append
  `CODE_SIGN_IDENTITY=-` for an ad-hoc build.
- Screenshot OCR switches to the `--ocr` child process after the first in-process Vision failure (macOS 27 bug, see
  `docs/ARCHITECTURE.md`); the first run of a newly built binary compiles the Neural Engine models (~6-12 s).
- `swift test` does not work for MLX code (no Metal shader bundle); always go through `scripts/build.sh`.
- Regenerate icons with `swift scripts/make-icons.swift`; package the Chrome zip with `scripts/package-extension.sh zip`.

## Release

```bash
NOTARY_PROFILE=banana scripts/release.sh    # Developer ID build, notarized + stapled dmg and the Chrome zip in dist/
```

- `banana` is the `notarytool store-credentials` keychain profile. Without `NOTARY_PROFILE` the dmg is not notarized
  and must not be published.
- Bump `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml` and `version` in both `WebExtension/manifest.*.json`.
- Then tag `v<version>`, push the tag and `gh release create` with both files from `dist/`; the notes follow the previous
  release (changes, system requirements, SHA-256 checksums).
- A CodeSign failure with "A timestamp was expected but was not found" is Apple's timestamp server timing out: retry.

## Conventions

- The Xcode project is generated: edit `project.yml`, never commit `Banana.xcodeproj`.
- `BananaCore` stays free of MLX and AppKit UI so the sandboxed Safari appex can link it; MLX code goes in `BananaMLX`.
- `WebExtension/` is plain JS with no bundler and no third-party code.
- Web page batches always use the cloud API (`CloudOnlyEngine`); only the popup routes between local and cloud.
- Never commit secrets. The API key lives only in the Keychain (`com.yanyu.banana-intelligence` / `openai-api-key`).
- Code, comments and commit messages in English; `type(scope): description` commits.
