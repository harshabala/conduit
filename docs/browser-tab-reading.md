# Reading browser tabs: what is possible

Checked 2026-11-17 by reading the scripting dictionaries inside the installed apps
(`Brave Browser.app/Contents/Resources/scripting.sdef`, `Safari.app/Contents/Resources/Safari.sdef`;
the `sdef` tool itself needs full Xcode, so the files were read directly). Nothing was run against either browser.

| | Brave (Chromium) | Safari |
|---|---|---|
| Tab title, URL | yes (`title`, `URL` of `tab`) | yes (`name`, `URL` of `tab`) |
| Private window flag | yes, `mode` of `window` is `normal` or `incognito` | not in the dictionary. Whether private windows are listed at all is unverified |
| Selected tab | `active tab` / `active tab index` | `current tab` |
| Page text | only via `execute ... javascript`, which also needs the browser setting "Allow JavaScript from Apple Events" | `text of tab` (no extra browser setting) |
| macOS permission | Automation consent for the browser (prompted on first use) | same |

## Mechanism chosen
Browser scripting (AppleScript through `NSAppleScript`) with read-only commands. It needs only the per-browser
Automation prompt. Accessibility scraping would need the broad Accessibility grant, and browser extensions or
the Chrome DevTools port need installs or a debug flag; both are more permission for less control.

## Rules built in (`ConduitCore/BrowserSensor.swift`)
- Off by default. Consent is per browser and is an R3 `browserConsent` action in the normal approval flow and audit log.
  Each read is an R1 `readBrowserTabs` audit row holding counts only.
- Page text is a second opt-in, front tab of the front window only, Safari only (Brave would need the JavaScript setting; not used).
- Excluded sites (host and subdomains) are dropped before anything is kept, and an excluded front tab never triggers a text read.
- Brave private windows are skipped. Safari cannot report private windows, so the audit row says so; the owner should treat Safari private windows as unprotected until verified.
- Only http(s) tabs; credentials and fragments removed from URLs (query strings are kept, so a link with a secret token in its query would be kept).
- The browser is never launched; a browser that is not running yields no tabs.

## Chat answers from a snapshot, not from a live read

A question that asks about open tabs (`TabGrounding`) is answered from the last snapshot the sensor already produced. Each line cites that tab's URL. Front-tab text is included only when that tab was kept and page text was opted in. A reply that names a URL which is not in the snapshot is replaced by a refusal; the rejected sentence is not shown. This path does not call a model and does not launch a browser. It is not scenario 3.

## Exercised and not
Tested with a fake source: consent, exclusions, private windows, text opt-in, truncation, parser, settings persistence,
app-side consent and audit. **The real `AppleScriptTabSource` has never been run**: its scripts are untested,
and the macOS Automation prompt and Safari's private-window behaviour are unverified. The owner should try it once with a
harmless window open.
