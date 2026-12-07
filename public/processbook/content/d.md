---
letter: D
title: The design system we authored
short: Design system
headline: How we built shared components and checked contrast in SwiftUI
---

Our design system lives in our Xcode project rather than a Figma file, spread across four areas of the code.

- **`Shared/UI/Theme.swift`**: role-based color tokens, spacing steps, corner radii, component sizes, stroke widths and dash patterns, two-layer elevation, and motion curves
- **`Resources/Assets.xcassets/Colors`**: 50 semantic colors, each with four variants (light, dark, light Increase Contrast, and dark Increase Contrast)
- **`Shared/UI`**: reusable components (e.g., `Buttons.swift`, `Controls.swift`, `Containers.swift`, `ItemViews.swift`, and `PhotoPins.swift`) and two debug views (`DesignSystemGallery.swift` and `AccessibilityCheckView.swift`)
- **`ios/DESIGN_SYSTEM.md` and `ios/design/screenshots/`**: the written specification, change history, and light and dark gallery captures

### Branding

We built Shared Space for parents and adult children to sort through the belongings in a room remotely. Across our testing rounds, our parents ranged from 43 to 63 years old, and several participants in our first round spoke English as their second language. We therefore aimed for an interface that is calm yet easy to follow. Most of our screens follow the same mental model: a single main action with an explanatory title, brief one-sentence instructions, an info button (i) for extra guidance, and color only where it is needed (icons, progress, and selected states).

<div class="brandrows">
<div class="brow"><div class="bvis logo"><svg viewBox="0 0 28 28" width="96" height="96" aria-hidden="true"><rect x="2" y="6" width="16" height="16" rx="4" fill="#7A6352"/><rect x="10" y="2" width="16" height="16" rx="4" fill="#4E6B53" opacity=".9"/></svg></div><div class="btxt"><b>Logo</b><p>Two overlapping, rounded squares, one brown and one sage, reflecting two people in a shared space and our emphasis on joint decisions.</p></div></div>
<div class="brow"><div class="bvis surface"><div class="mini-card"><b>Dan’s room</b><span>Bedroom to guest room</span><em>3 of 7 decided</em><i><i></i></i></div><div class="mini-card ghost"></div></div><div class="btxt"><b>Background and surface</b><p>Across the app, our UI uses white cards with soft shadows on top of a cream-to-white background.</p></div></div>
<div class="brow"><div class="bvis themes"><div class="sw brown"><span>Cream</span></div><div class="sw sage"><span>Sage</span></div></div><div class="btxt"><b>Theme switching</b><p>The app has two background variants, one with a warm cream tint and one with a soft sage tint. The gradient is defined in <code>Theme.background</code> and reused across screens.</p></div></div>
</div>

A design audit we conducted at the end showed that several of our controls looked too similar, with inconsistent styling and recognizable AI-design habits. Some fields, choices, and buttons looked so alike that it was difficult to tell what each one did. Selected chips sometimes combined a gradient with an outline, while a primary action on the same screen was sometimes just an outlined button.

In response, we set structural rules for a more refined visual design. Gradients are used only in the page background; selected states cannot have both a gradient fill and an outline; primary action buttons are sage with white text; padding is standardized; fields, choice pills, and action buttons are visually distinct; and long copy sits behind an (i) button when extra detail is needed. We also reserved our orange accent color strictly for count badges.

### Color

Our asset catalog defines 50 colors, such as `textPrimary`, `outline`, and `keep`, which are named for how they are used in the interface. Our screens reference these roles through `Theme.swift`, so updating a color token in the catalog updates every screen that uses it.

<div class="beside">

- For text, we primarily used Ink (#2A221C) and Graphite (#555555), or `surface` (white) on a sage button.
- For more neutral icons and labels, we used Brown (#7A6352) and Deep Brown (#5C4A3D).
- Sage (#4E6B53) is the accent, marking primary actions and progress.
- Icon circles, room tiles, and selected fills use Sage, Brown, Slate, and Brick tints.
- The 3D room view has its own palette for floors, walls, windows, and doors through `roomFloor`, `roomWall`, `roomWindow`, and `roomDoor`.

<div data-widget="colors"></div>

</div>

We also wanted people to recognize their earlier decision on an item when they come back to it. Sorting decisions were matched to three deliberate colors, with distinct symbols and labels. The more “friendly” actions (Keep, Send) were kept away from red, while the more “destructive” actions on belongings (Throw out, Donate) use Brick.

<div class="beside">

- **Keep:** Sage with a checkmark
- **Send:** Slate (#3E5A70) with a box icon
- **Donate or sell:** Brick (#8E2F2A) with a gift (`gift`) icon
- **Throw out:** Brick with a trash can (`trash`) icon
- **Not sure and undecided:** Deep Brown with a question mark circle or an empty circle

<div data-widget="decisions"></div>

</div>

After measuring some of our original pale outlines, with contrast ratios as low as 1.3:1, we darkened our selected-state borders. Each token now has a light, dark, and Increase Contrast variant for both appearances.

![Fig. D1. All 50 color tokens on one sheet, named by role.](assets/d1-color-tokens.webp "wide")

### Type scale

Shared Space uses SF Pro through Dynamic Type text styles rather than fixed text sizes, so text scales with each person’s iPhone text-size setting. We chose this native behavior because it supports older adults and ESL readers. These are our default sizes:

| Style | Size | Weight and notes |
|---|---|---|
| Large Title | 34 pt | Semibold |
| Title | 22 pt | Semibold |
| Section Title | 20 pt | Semibold |
| Headline | 20 pt | Medium |
| Body | 17 pt | Regular; Medium for names and labels |
| Button | 17 pt (compact 16 pt) | Medium |
| Secondary | 16 pt | Regular |
| Badge | 13 pt | Medium |
| Room and invite code | 34 pt (compact 22 pt) | Semibold, 6 pt character tracking |

The text weights are sorted into clear roles: semibold for titles and large figures, medium for buttons, names, labels, and tags, and regular for body text. We avoided thin or light weights that could strain older eyes. We used sentence case rather than all caps, and handled potential edge cases. Our room invite code uses `Tracking.code` letter spacing, since a capital I and a lowercase l look similar in SF Pro. Icons inside fixed circular frames stop scaling at `xxxLarge` (`Size.iconTypeLimit`), which keeps them within bounds as text scales up. At larger accessibility sizes, the status lines on our room cards move below the tags, and the bottom navigation bar switches to icons with enlarged long-press labels to make more room.

![Fig. D2. The type scale, SF Pro through Dynamic Type, at default sizes.](assets/d3-type-scale.webp)

### Components

We built one shared button style, so each screen picks the action type and how much space each button takes up. Choices like Keep and Send have full and compact layouts, so they fit on different screens of the app and stay legible. We also defined the colors for the label, icon, background, and border together, so the same decision uses the same shade wherever it appears.

- `AppButtonStyle(role: .primary / .neutral / .destructive, size: .regular / .compact, width: .fill / .hug)` controls regular buttons.
  - Role tells the app what kind of action it is: a main action, a neutral action, or a destructive action like Delete. Size sets how tall and padded the button is. Width determines whether it stretches across the available space (`.fill`) or fits around its label (`.hug`).
- `DecisionButton(layout: .full / .compact)` handles choices like Keep and Send, which appear in a full or compact layout depending on how much room the screen has.
- `Tone` (`.sage`, `.slate`, `.brick`, `.brown`) is a set of colors that go together, coordinating text, fill, outline, and icon colors.

The SwiftUI components share spacing, corner radii, shadows, and motion settings from `Theme.swift`.

- **Spacing:** 4, 8, 12, 16, 20, 24, and 32 pt steps (with 24 pt as the standard screen padding)
- **Corner radii:** 6 pt for drawings, 12 pt for thumbnails, 20 pt for tiles, 24 pt for cards, 28 pt for large cards, 32 pt for sheets, and capsules for buttons, chips, and tags
- **Strokes:** 1, 1.5, 2, and 3 pt widths, and a [6, 5] dash pattern for new or leaving furniture pieces
- **Elevation and motion:** two-layer ink shadows for card and floating elevations

![Fig. D3. Foundations: spacing, radii, strokes, elevation and the button roles.](assets/d4-foundations.webp "wide")

Across our 22 components, the groups cover:

<div class="beside">

- **Action:** filled sage primary buttons with white text, icon buttons, a 36 pt back button in a 44 pt tap area, a Sage capsule floating action button (56 pt tall) with a white symbol and label, and decision buttons
- **Choice and status:** chips, non-tappable 32 pt tags, switches with a visible off-state outline, progress bars, and avatars
- **Sorting:** 30 pt photo pins with a 44 pt tap area, expandable item rows with decision buttons, and “Suggested — check this” labels until confirmed
- **Rooms:** room cards (rotating tints, goal rows, ⋯ menu), the room goals selector, the bottom bar, and the archive and delete menu
- **Trust:** the “Before you scan” consent sheet, the “How this works” ⓘ pop-up, and note bars (Sage for info, Brick for warnings)
- **Planning:** floor plan conventions, where existing items use a Brown tint with a solid outline, new items use a Sage tint with a solid Sage outline, windows use Slate, and leaving items are translucent with dashed strokes in their decision color

<div data-widget="components"></div>

</div>

Some of our components directly answer questions raised during the project. The “Before you scan” sheet helps people understand what they are scanning in the room, and P8 said, “That’s very considerate.” Items detected in a scan or photo carry a “Suggested — check this” label, reflecting the P3.5 assumption that AI detections should not be blindly accepted. We wanted that distinction to be visible because we saw participants who either accepted every suggestion or checked each item individually.

Existing furniture has a Deep Brown outline and new furniture has a Sage outline, while anything leaving the room has a dashed outline, so the difference doesn’t rely on the tints alone.

### Component documentation

Documentation and verification happen in three places.

- **`ios/DESIGN_SYSTEM.md`**: a written document covering tokens, typography, shape, components, accessibility rules, build rules, and a dated change log
- **Xcode `#Preview`s**: show component states in code, such as default, pressed, selected, disabled, dark mode, and large text
- **In-app Design System screen (`DesignSystemGallery.swift`)**: available in debug builds from a room’s ⋯ menu, by long-pressing the logo, or by launching with `-designSystem`. It puts every component on one page, with controls to change the appearance or text size, so you can see how they look together.

### WCAG 2.2 AA compliance

- **Contrast (1.4.3 text, 1.4.11 non-text):** We used the debug accessibility screen, `AccessibilityCheckView.swift`, to check live contrast ratios from our asset catalog. It marks each pair ✓ AA or ✗, and lets us test Reduce Motion, text size, Increase Contrast, and VoiceOver settings. We checked 23 color pairs across four appearance settings, for 92 checks, and every tested pair met its contrast threshold.

In light mode, the lowest ratios for Ink and Graphite text were 13.1:1 and 6.6:1. White text on the filled Sage button measured 5.9:1, selected borders ranged from 3.7:1 to 4.1:1, and the text field border measured 3.3:1.

| Pair | Worst ratio | Target |
|---|---|---|
| Primary text (Ink) | 13.1:1 | 4.5:1 |
| Secondary text (Graphite) | 6.6:1 | 4.5:1 |
| Sage label on white, Mist, Cloud | 4.96:1 | 4.5:1 |
| White text on filled Sage button | 5.9:1 | 4.5:1 |
| Destructive label (Brick) | 6.8:1 | 4.5:1 |
| Tag text across all four tones | 5.6–6.1:1 | 4.5:1 |
| Icons on tint circles | 4.6–7.1:1 | 3.0:1 |
| Selected outlines | 3.7–4.1:1 | 3.0:1 |
| Button and chip border | 3.4:1 | 3.0:1 |
| Text field border | 3.3:1 | 3.0:1 |

- **Non-color cues (1.4.1):** Item decisions also have labels and symbols, so users can tell their meaning without relying on color (P3.4 issue 3).
- **Target size (2.5.8):** Controls meet a 44 pt minimum, with 52 pt buttons and fields and 60 pt rows. The audit screen visualizes tap areas. Photo pins are drawn at 30 pt inside a 44 pt tap target, and shift apart on screen when they are closer than 44 pt, without changing their saved coordinates.
- **Text resize and reflow (1.4.4):** Dynamic Type scales up to the largest accessibility sizes, and layouts rearrange based on screen space rather than clipping text. For example, room card status moves below the tags, and the tab bar switches to icons only on smaller screens.
- **VoiceOver labels and status (4.1.2):** Icon-only buttons have explicit labels (“How this works”, “Close AR view”), and items, pins, and plan objects announce their status (“1, Chair, undecided”, “Desk, staying”). Undo banners are also announced when VoiceOver is on, and stay visible longer.
- **Labels and redundant entry (3.3.2, 3.3.7):** P8 to P12 read the placeholder text in our New room name field as a pre-filled entry, so all New room fields now start empty, with the label above and a matching VoiceOver label. Some other fields still show example text under their label, like “Sewing machine”, “Desk”, “For example, Alex”, and “Grandma’s dresser”, which VoiceOver reads instead of the label. Join a room still uses a sample code without a label, and we intentionally kept “Search, like desk or lamp” as example text, since it is a standard search pattern. For redundant entry, leaving a room partway through used to delete its content, forcing P8 and P9 to retype their details. Now closing a room prompts “Save as draft?”, and it reopens at the same step later on that device. Shared links also fill in the room code automatically, and guests don’t have to re-enter names the host already set.
- **Motion (beyond AA, toward 2.3.3 AAA):** With Reduce Motion on, `Motion.animation` and `withMotion` remove sliding, scaling, and spring motion. Sheets appear without a slide animation, decisions update instantly, and the 3D camera stops without inertia.

> **Limitation:** Photo pins at 44 pt covered objects in photos for P7. P9 couldn’t read our placement warning (“I can’t even read what this says”), and P8 was the only participant who completed item sorting in our usability testing, which gives us limited real evidence for our later color-and-symbol fix. Furthermore, none of our testers used larger text or VoiceOver, so these behaviors were verified through code and the audit screen rather than real user sessions.

![Fig. D4. WCAG evidence from the in-app accessibility check: contrast, target size and text size.](assets/d5-wcag.webp "wide")
