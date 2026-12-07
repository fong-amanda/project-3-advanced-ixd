---
letter: G
title: Ethics and accessibility
short: Ethics
headline: Asking before scanning and making item decisions easier to read
---

### How the design supports our population

Our main users are parents in their 50s and 60s with a grown child’s room to deal with, and more broadly parents who want to repurpose a room. The design system describes the look as “calm, warm, and simple” and says readability matters more than decoration. In the app that means:

- Text gets bigger up to the largest accessibility sizes, and the buttons grow with it
- Every control is at least 44 × 44 pt, and main buttons and text fields are 52 pt tall
- Text and outline colors meet WCAG AA contrast, and the app supports Increase Contrast and Reduce Motion

Testers noticed that it was simple. P8 said setup was easy to follow and not crowded. But testing also showed where we fell short. Placeholder text looked like something already typed in (P8, P9, P10, P11, P12), and “View in your room” didn’t read as AR to people (P8, P9, P10, P11). Our contrast work made the text easier to read but not always easier to understand. We added clearer labels above the empty fields (WCAG 3.3.2) and rewrote the confusing buttons.

> **Limitation:** One problem with our evidence is that only P7 in Round 2 was an empty nester. P8 through P12 are parents of teenagers who still live at home. They tested the flow, but not the real situation of a room that sits empty.

### Language and tone

We didn’t want the app to sound like it’s judging what a parent keeps, or talk down to someone who isn’t good with apps.

- **Plain, warm wording:** the design system uses sentence case and no all-caps labels, so nothing looks like it’s shouting at the user
- **Honest about the AI:** the detection screen says what the app didn’t find. P8 saw the boxes and the guitar weren’t detected and tried to add them. We also stopped saying the app would look through your photo, since v1 was picking from a prepared list (P3.4 issue 4)
- **Sentimental items:** “Let go” and its color could feel judging (issue 8). P8 got rid of six items without commenting on it, but that was role-play for a made-up child, and P7, P10, P11, and P12 let go of nothing, so we still haven’t tested the wording on real sentimental items
- **Guidance without talking down:** P12 said “I expected it to hold my hand a little bit more,” and P10 wanted a clear sign of when a step is finished. We added more step guidance, written as plain instructions
- **Confusing phrases:** even native English speakers hesitated on “Nothing needs you right now” (P9), “Waiting for Alex” (P9) and “the AR button” (P8, P9). We rewrote these so people with less context don’t feel like they’re the problem

### Surveillance and consent

A room scan and photos of a child’s bedroom can show personal things: other people, mail, screens.

<div class="beside shotbeside">

- **Before the first scan or photo:** a consent sheet says who can see scans, photos, and items, asks users to keep people and private things out of view, and says the room can be deleted (P3.4 issue 1). P8, P9, and P10 read it, and P8 said “I really like that. That’s very considerate.”
- **Detection runs on the iPhone:** the photo screen says so, and that the photo isn’t uploaded for this
- **Consent didn’t last to the end of the flow:** P10 later wanted a reminder of what invitees can see, and a preview mode before anything is shared. We plan to add a visible reminder at the point where sharing happens
- **The other person’s consent:** the invited person (the adult child) shares the room but didn’t choose to take part. P8 and P9 asked why anyone would invite someone at all. Pressure can also build in the decisions. P9 assigned every item to Alex and then couldn’t delete anything (“Why can’t I delete? Is it because it belongs to Alex?”). We’re making the invite a separate, clearer step and making it easier to suggest a decision to the other person (P7 didn’t realize she could)
- **Our own testing:** P7 didn’t want to be recorded, so we didn’t record her. Everyone else agreed to our recording terms before their sessions, and only our team and instructors see the recordings

<div class="shots" style="--n:1"><figure><img src="assets/shot-consent.webp" alt="Before you continue sheet: who can see the scan, photo and items, a request to leave people and private things out of view, and Continue or Not now" loading="lazy"><figcaption><b>Before you continue</b>The consent sheet shown before the first scan or photo.</figcaption></figure></div>

</div>

### Data stewardship

- Room sync through Supabase so two phones can share one room. Access is by room code
- Deleting a room requires confirmation, and archiving offers an undo. Guests see “Leave Room” instead of Delete. This is in the build, but no participant deleted a room, so we didn’t add that to the testing
- Room code gives full access, and P3.4 issue 9 pointed out that it never expires and the host can’t remove a guest. Testing showed the code is also confusing: “The room code is interesting. I’m not really sure what to do here” (P12)
- Photos and scans: YOLOv3 is used on the iPhone, so photos aren’t sent to a third-party AI service.
  - Location and other data about the photo are removed before a photo is uploaded
  - Photos are stored in a Supabase storage bucket that only the two users in a shared room can access
  - The LiDAR scan and the AR room map always stay on the phone
  - When a room is deleted, the photos are deleted from Supabase, along with everything associated with the room
- Test data: the web version used for [UserTesting.com](https://www.usertesting.com) sessions used mocked scan and photo data, so no real rooms were collected from those participants
- Furniture data: the catalog now uses real product data. It is public data, and we only use the dimensions, names, and AR images, so none of it comes from our users. The items link to the store, so tapping a link leaves our app and goes to the retailer; we don’t send them anything about the user’s room, and we don’t require them to buy anything

### Bias and uneven access

- **Detection bias:** photo detection uses YOLOv3, Apple Object Finder and Apple Image Classifier. As we noted in P3.4, a detector trained on common furniture will miss or mislabel objects from smaller homes and other cultures. We deal with that by making the user confirm every suggestion and letting them name items themselves. P12 did that “just in case there was like a recognition system that didn’t get things correct.” The risk is that people stop checking: P11 confirmed everything without checking
- **Assuming a spare room:** room presets and types assume a home with a spare room. P12 named the room after himself and skipped the planned use, and P11 assumed the redesign room was the same room when it asked him to name a new one. People in small homes or shared rooms don’t fit that frame well
- **Device access:** scanning needs LiDAR, which only some iPhones have. The beta is iOS only through TestFlight, so Android users can’t use it. The web version only has mocked data
- **Skill and comfort with apps:** the scan and photo steps worked for most people, but AR and the redesign confused almost everyone. P10 said she would probably measure the room by hand with a tape measure, so the app shouldn’t make people feel they have to use the AR part
- **Whose furniture is in the catalog:** a real data set comes from specific stores, so it favors those stores’ styles, price ranges and countries. A parent whose furniture or budget doesn’t match will find fewer options. The catalog is only a planning aid, and sorting doesn’t depend on it

### Who might be excluded or harmed, and how we mitigated it

| Risk | Who it affects | What we did | What’s left |
|---|---|---|---|
| Photos capture people, mail or screens | Parent, child, anyone in the photo | Consent sheet before first scan or photo, and a note that detection runs on the phone | A reminder of what invitees can see (P10) |
| Room code gives full access and never expires | Parent and child | Delete and archive room; guests can leave | — |
| One person pressures the other | Adult child, parent | Separate decisions per item; invitees can suggest or decide | Make suggesting easier to find; fix the host being locked out (P9) |
| Wording feels judging for sentimental items | Parents, grieving or sentimental users | Sentence case, no all-caps labels, status shown with symbol and words | “Let go” wording untested with real sentimental items |
| Detector misses items from other homes and cultures | People with smaller homes or different belongings | User confirms and can name items by hand | Users may stop checking (P11) |
| Status shown by color alone | Colorblind users | Color plus symbol plus words | Little real user evidence since only P8 sorted items |
| Small text, low contrast, tiny targets, motion | Older users, low vision, motion-sensitive users | WCAG AA contrast, 44 pt targets, Dynamic Type, Reduce Motion | 44 pt pins covered objects in photos (P7); placement warning unreadable (P9) |
| Placeholder text mistaken for entered values | Everyone, especially less confident app users | Clearer labels above empty fields | — |
| Needs a LiDAR iPhone and iOS | People without those devices | Web version with mocked data for testing | No Android or non-LiDAR route |
