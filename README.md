<blockquote>
  <details>
    <summary>
      <code>あ ←→ A</code>
    </summary>
    <!--Head-->
    &emsp;&ensp;<sub><b>Absolutely Invisible</b> supports the following languages.</sub>
    <br />
    <!--Body-->
    <br />
    &emsp;&ensp;English
    <br />
    &emsp;&ensp;<a href="/Docs/简体中文.md">简体中文</a>
  </details>
</blockquote>

### <div><!--Empty Lines--><br /><br /></div>

# <p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="/AbsolutelyInvisible/Icon/Absolutely%20Invisible-iOS-Dark-1024@1x.png?raw=true" /><img width="172" src="/AbsolutelyInvisible/Icon/Absolutely%20Invisible-iOS-Default-1024@1x.png?raw=true" /></picture><br />Absolutely Invisible</p><br />

###### <p align="center">Keep the menu bar icons you need in sight.</p>

### <div><!--Empty Lines--><br /><br /></div>

Absolutely Invisible groups macOS menu bar apps into sections. Keep everyday tools visible, bring others back when you need them, or find a hidden app by name.

## What It Can Do

- **Click** the double chevron to search. Press Return to open a menu or Option-Return to reveal its icon.
- **Drag down** and release over a section to toggle it. Release outside to cancel.
- **Right-click** for sections, settings and quit.

In **Settings → Sections**, drag icons between sections. Choose **Smart** to show a section while a selected app is running or in front, or when an external display is connected. Set a delay to keep icons visible during brief app switches. **Search Only** keeps icons out of the section picker and search suggestions.

## Requirements

macOS 27 or later. Absolutely Invisible manages supported app icons, not system controls.

## Install

Download a build from [Releases](https://github.com/deltaiota/AbsolutelyInvisible/releases) when available, move Absolutely Invisible to Applications and open it.

In **General → Permissions**, click **Allow Access…** next to Control Center. Keep the preselected Control Center `Preferences` folder and click **Allow Access**. Sections opens once access is verified.

Accessibility is optional. It lets you open menus from search and automatically collapse a section after using a menu.

## Build from Source

Open `AbsolutelyInvisible.xcodeproj` in Xcode 27 or later and run the **AbsolutelyInvisible** scheme on My Mac. To build and test from Terminal:

```sh
xcodebuild build -project AbsolutelyInvisible.xcodeproj -scheme AbsolutelyInvisible -destination 'platform=macOS'
xcodebuild test -project AbsolutelyInvisible.xcodeproj -scheme AbsolutelyInvisible -destination 'platform=macOS'
```
