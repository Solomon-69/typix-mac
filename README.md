# Typix for Mac

A small Mac app for [Typix](https://typix.pages.dev), the typing trainer. It opens Typix in its own window with its own Dock icon, keeps you signed in, and keeps your plan and progress.

**Download:** [Typix.dmg](https://github.com/Solomon-69/typix-mac/releases/latest/download/Typix.dmg) (macOS 13 or later, Apple silicon and Intel). Open it and drag Typix into Applications. The app is signed and checked by Apple (notarized), so it opens like any normal app.

## What it does

- Shows the live Typix site, so new lessons arrive without a new download.
- Sign in with email, Google, Apple or GitHub. Google, Apple and GitHub open a secure Apple sign-in window. You stay signed in.
- Links to other websites open in your normal browser.
- Typing sounds work straight away, and unused keys never make the Mac beep.
- If the internet drops, it shows a Try again button.

## Build it yourself

Needs Xcode's command line tools.

```sh
./build.sh      # makes build/Typix.app (not signed)
./release.sh    # signs, notarizes and makes dist/Typix.dmg, dist/Typix-mac.zip, dist/SHA256SUMS.txt
```

`release.sh` needs a Developer ID certificate and a `notary` keychain profile for `xcrun notarytool`.

Files: `Sources/main.swift` (the whole app), `Resources/` (Info.plist, icon, entitlements), `icon/` (how the icon is made), `tools/` (install window background).
