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

Absolutely Invisible is a native macOS menu bar app that groups app icons into sections. Keep everyday tools visible and bring the rest back when you need them. It leaves system controls alone.

Click the double chevron to search, drag down to choose a section, or right-click to open settings. Release outside the picker to cancel.

## What It Can Do

- **Organize icons.** In **Settings → Sections**, drag icons between sections. Dragging within a section changes the order in the inspector, not in the menu bar.
- **Shared menu bar switches.** When macOS controls several icons with one switch, they hide together only when all running members should be hidden. Revealing one shows the group.
- **Organize apps without opening them.** Drag a dimmed icon out of Settings or choose **Remove from List** to hide it until the app runs again. Its placement is preserved. Use the undo button to bring it back.
- **Show a section on demand.** Drag down from the double chevron to expand or collapse a section. In **General**, you can choose to show only the selected section. Select it again to return to your usual layout.
- **Show icons automatically.** Choose **Smart** to show icons briefly when they appear, while an app is running or in front, or when an external display is connected. Set a delay to keep icons visible during brief app switches.
- **Group related apps.** Choose **Edit Automatic Placement…** and enter one keyword per row. The first section with a keyword matching the app name or bundle ID wins. Preview moves before saving. Manual placement takes priority until you right-click the icon and choose **Use Automatic Placement**.
- **Find a hidden app.** Search by app or section and use the arrow keys to select a result. Press Return to open its menu, <kbd>⌥</kbd>+Return to show its icon temporarily, or <kbd>⌘</kbd>+Return to pin or unpin it. Esc clears the query, then closes search. Set a global shortcut in **General**.
- **Keep icons out of suggestions.** A **Search Only** section stays out of the picker. Type a query to find its apps. You can’t pin them from search.
- **Pause without losing your sections.** Right-click the double chevron and choose **Pause Management** to restore managed icons. Choose **Resume Management** to apply your rules again. Changes you make in System Settings take priority until you explicitly reassign the icon.

## Requirements

- macOS 27 or later
- Access to Control Center preferences to show and hide icons
- Optional System & App Protection Override access to open menus from search and collapse sections after using a menu

## Install

1. Download a build from [GitHub Releases](https://github.com/deltaiota/AbsolutelyInvisible/releases) when available. Move `Absolutely Invisible.app` to `/Applications` and open it.
2. In **General → Permissions**, click **Allow Access…** beside Control Center. Keep the preselected `Preferences` folder and click **Allow Access**.
3. When **Sections** opens, drag an icon from **Always Visible** to **Infrequent** to hide it. Click the double chevron and type the app’s name to find it again.

## Uninstall

Choose **Pause Management**, check that your icons are back, then choose **Quit Absolutely Invisible** and move the app to the Trash.

If restoration fails, choose **Cancel** instead of **Quit Anyway**. Check Control Center access and free disk space, then retry. After a crash, reopen the app to recover pending changes before uninstalling. Keep its Application Support files until recovery finishes.

## Build from Source

Open `AbsolutelyInvisible.xcodeproj` in Xcode 27 or later and run the **AbsolutelyInvisible** scheme on My Mac. To build and test from Terminal:

```sh
xcodebuild build -project AbsolutelyInvisible.xcodeproj -scheme AbsolutelyInvisible -destination 'platform=macOS'
xcodebuild test -project AbsolutelyInvisible.xcodeproj -scheme AbsolutelyInvisible -destination 'platform=macOS'
```
