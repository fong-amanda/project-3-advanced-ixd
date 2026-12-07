---
letter: F
title: Testing and iteration
short: Testing
headline: Scanning was easier to follow than planning in our tests
---

### Who we tested with and when

Round 1 of our testing (P3.2) evaluated whether our problem was realistic and what part of our scope mattered the most. On November 3rd and 4th, we ran six remote, moderated sessions with parents whose adult children have moved out. These are P1–P6, with ages ranging from 56 to 63. Five of these connections came through referrals, while P6 came through [UserTesting.com](https://www.usertesting.com). Since our initial prototype was rough, participants clicked through a 27-slide demo of the app while they talked through what they expected to happen at each step and how they would use it. We wanted to judge when and if parents would ask their child to decide on their belongings, and whether they also wanted help planning the room’s new design afterward.

For Round 2 (P3.5), on November 23rd, we tested six participants on five hands-on tasks in our app, including creating a room, scanning, trusting AI object suggestions, sorting, inviting, and planning. P7 had already participated as P3 in the previous round and asked that we not record her second session. Our five new participants, P8–P12, ages 43–56, were all sourced from UserTesting and completed their sessions without a moderator.

> **Limitation:** P8–P12 had children who were still living at home, and we were testing UI usability rather than empty-nester and room-clearing scenarios. We also used a prototype with mock scan and object identification data rather than the actual TestFlight build. So how parents and adult children would use Shared Space on separate phones remains untested.

| Round | Dates | Participants | Format | What they saw |
|---|---|---|---|---|
| Round 1 (P3.2) | Nov 3–4 | P1–P6, parents of adult children who moved out, ages 56–63 | Remote, moderated (5 via referral, P6 via UserTesting) | 27-slide laptop demo clicked through by facilitator; participants did not click |
| Round 2 (P3.5) | Nov 23 | P7–P12 | P7 via referral (unrecorded at her request); P8–P12 unmoderated on UserTesting on web prototype with mocked scan and photo data | Five hands-on tasks |

### Round 1

Since participants did not click through the prototype directly, but instead through auto-filled demo steps, Round 1 mostly sought to find out whether users understood the product and its value, rather than to test usability, which we tried in Round 2.

- **Where the concept clicked:** P1 clicked through the sorting flow and said she saw value in getting her child’s input without needing to FaceTime her. P3 also viewed it as easier than texting her daughter for her decisions item by item. Furthermore, P6 described it as “a partnership with your offspring,” and P5 and P6 described the scan-to-model behavior accurately in their own words.
- **Where expectations deviated:** When comparing our app’s intended purpose with its walkthrough, there were some mismatches in expectations. P4 envisioned using the app purely to repurpose belongings, whereas P2, P3, and P5 intentionally kept their child’s room unchanged. P1 reversed the demo flow and said she would actually buy furniture before clearing the room. Furnishing-only features also appealed most to parents without an immediate need to sort a room (P2, P3, P5).
- **Early concerns about usability and product:** P1 wasn’t clear if the opening screen was a home page, and was confused about why the room design appeared before selecting a room. P4 wanted their child’s name as the room label, found text like “left wall” and “right wall” ambiguous, and wanted an almost Google Earth-style rotation. P6 asked three times how the scanning feature would work without LiDAR, and whether something less conspicuous in the room, like a radiator closet, would be scanned successfully. P3 said about undecided items, “Not sure, that’s the most popular one in my house,” and asked for a feature to “keep, but move it elsewhere.” On the redesign side, P5 wanted free placement of items with real dimensions, while P1 and P4 asked if furniture items were AI-selected and wanted actual store links and measurements for them.

### Round 2

In Round 2, the experience was split between our sorting and planning features. Scanning, photo confirmation, and item sorting worked best for P7, P8, P10, P11, and P12, while the AR and room redesign steps that followed confused most testers. P11 even rated planning as “seven to nine out of 10 annoying” and said he would only keep the scan-and-clear section, while P9 ran into issues across both stages. Scanning the room proved to be the smoothest part, contrary to our expectation that it would be the hardest.

- **What worked well:** P7, P10, P11, and P12 all found the scan feature unassisted and reached the room dimensions step successfully. Our photo confirmation with item detection made sense. P12 liked being able to correct the items himself and understood the visible sharing permissions, P9–P11 liked the 3D floor plan, and P8 liked the consent sheet unprompted.
- **Issue severity breakdown:**
  - **Blocker:** “View in your room” was not recognized as an AR feature. Five participants missed or misunderstood it, and P10 and P11 couldn’t complete the task.
  - **Major:** No guidance on next steps (6). Placeholder text read as prefilled (5). Difficulty figuring out how to add items from an image (4). The assign items step read as already completed (4). Trouble telling the current room apart from the redesign (4). No way to empty the room of objects (3). Adding furniture by size required dimensions that participants did not have (2). Assigning items to an invitee locked the host out of editing those items (P9).
- **Surprising findings:** P7–P9 asked to see the room empty of objects, and P10 said she preferred to use “pen and paper… get a tape measure out,” which highlighted traditional methods like a tape measure as a competitor to the app. People also treated item suggestions in photos differently: P12 checked every single item, while P11 confirmed all items with little review.
- **Study mechanics:** P12 happened to go through the whole flow before reading our task card, underscoring the need for a more defined UserTesting setup next time, since the unmoderated sessions prevented any live follow-up questions.

### What testing changed: before and after

After Round 1 and our concept check-in, we narrowed our planning scope to focus primarily on sorting for users clearing items.

<div class="changes">
<div class="chg"><div class="chg-find"><span class="chg-k">Round 1 finding</span>

  Professors’ check-in feedback; P2 and P3 only wanted sorting; P2, P3 and P5 keep the room as it is

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

Full flow with cross-retailer furniture search

</div><div class="chg-col after"><span class="chg-lbl">After</span>

Sort first with lightweight planning, plus a goals selector that lets users choose sorting, planning, or both for the room

</div></div><div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-wt-furniture.webp" alt="Round 1 walkthrough: Try in the space, with IKEA, Target and Wayfair pieces and prices" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/hero-goal.webp" alt="Current app: choose sort, plan, or both" loading="lazy"></div></div></div>
<div class="chg"><div class="chg-find"><span class="chg-k">Round 1 finding</span>

  P1 unsure of the starting context

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

The walkthrough opened straight into a demo, with no rooms page

</div><div class="chg-col after"><span class="chg-lbl">After</span>

Opens on the Rooms page, where users can pick or create a room first

</div></div><div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-wt-start.webp" alt="Round 1 walkthrough: first slide, Start with a room" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/ba/a-add-room.webp" alt="Current app: Rooms page with Add a room: Create a room or I’m invited" loading="lazy"></div></div></div>
<div class="chg"><div class="chg-find"><span class="chg-k">Round 1 finding</span>

  P4 wanted the child’s name explicitly on the room

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

Generic room labels

</div><div class="chg-col after"><span class="chg-lbl">After</span>

Ownership is made clearer when adding a person (theirs, mine, mixed), with tags like “Sam’s” and “Waiting for Sam”

</div></div><div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-wt-room.webp" alt="Round 1 walkthrough: Which room? Your child’s old room, with Mine or Someone else’s" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/ba/a-select-ones.webp" alt="Current app: Select the ones that are Mine, Vivian’s or Shared" loading="lazy"></div></div></div>

<div class="chg"><div class="chg-find"><span class="chg-k">Round 1 finding</span>

  P6 was concerned about scanning a radiator closet

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

Photo-based scan on any phone

</div><div class="chg-col after"><span class="chg-lbl">After</span>

LiDAR RoomPlan scan added, with manual dimensions as a fallback; doors can now also be marked as closets or windows

</div></div><div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-wt-scan.webp" alt="Round 1 walkthrough: camera scan with Doorway, Left wall and Right wall views" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/ba/a-scan-or-size.webp" alt="Current app: scan with LiDAR or enter the size by hand" loading="lazy"></div></div></div>
<div class="chg"><div class="chg-find"><span class="chg-k">Round 1 finding</span>

 P4 wanted rotation features, and P5 wanted free placement with real sizes

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

Fixed left and right wall views

</div><div class="chg-col after"><span class="chg-lbl">After</span>

Rotatable 3D model added, with a floor plan that has free placement and real dimensions for furniture

</div></div></div>
<div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-wt-scan.webp" alt="Round 1 walkthrough: Doorway, Left wall and Right wall views" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/ba/a-3d.webp" alt="Current app: Dan’s Room in 3D with a new bed placed" loading="lazy"></div></div></div>

Our changes in Round 2 involved more specific fixes through our code and commits.

<div class="changes">
<div class="chg"><div class="chg-find"><span class="chg-k">Round 2 finding</span>

  “View in your room” missed by P7–P11 (blocker)

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

“View in your room” label for AR access

</div><div class="chg-col after"><span class="chg-lbl">After</span>

Renamed to “View in AR” with an ARKit icon, plus Plan, 3D, and AR controls more in view

</div></div><div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-view-in-room.webp" alt="Round 2 prototype: Redesign tab with a View in your room button" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/ba/a-view-in-ar.webp" alt="Current app: selected desk with Rotate, Nudge, View in AR and Remove" loading="lazy"></div></div></div>
<div class="chg"><div class="chg-find"><span class="chg-k">Round 2 finding</span>

  Placeholder text read as filled-in input (P8–P12)

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

Gray “Alex’s old room” inside the field

</div><div class="chg-col after"><span class="chg-lbl">After</span>

Empty room fields with the label above

</div></div><div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-placeholder.webp" alt="Round 2 prototype: gray placeholder names in the fields" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/hero-details.webp" alt="Current app: empty fields with labels above" loading="lazy"></div></div></div>
<div class="chg"><div class="chg-find"><span class="chg-k">Round 2 finding</span>

  Couldn’t add items a scan missed with another photo (P7–P10)

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

Skippable photo step in the flow

</div><div class="chg-col after"><span class="chg-lbl">After</span>

“Check the scan” step added, with numbered items and scan photos to rename, re-type, remove, and add missed items. Rooms scanned with LiDAR skip the photo step

</div></div><div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-skip-photo.webp" alt="Round 2 prototype: Skip photos for now" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/ba/a-check-objects.webp" alt="Current app: Check the objects" loading="lazy"></div></div></div>
<div class="chg"><div class="chg-find"><span class="chg-k">Round 2 finding</span>

  Wanted the room without leaving items (P7–P9)

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

Leaving items shown in place

</div><div class="chg-col after"><span class="chg-lbl">After</span>

Leaving items show see-through with a dashed outline, and any kept item can be hidden from a layout with Hide

</div></div><div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-leaving-fit.webp" alt="Round 2 prototype: floor plan with leaving items still drawn in place with dashed outlines" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/ba/a-hide.webp" alt="Current app: Hide on a selected chair" loading="lazy"><img class="chg-img" src="assets/ba/a-hidden.webp" alt="Current app: chair hidden, eye button to show it again" loading="lazy"></div></div></div>
<div class="chg"><div class="chg-find"><span class="chg-k">Round 2 finding</span>

  Unclear next step after sorting and redesigning (all six: P7–P12)

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

The end-of-sort summary only appeared once every item was decided, which testers never reached

</div><div class="chg-col after"><span class="chg-lbl">After</span>

“See the room” button once everything is decided

</div></div><div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-sort-summary.webp" alt="Round 2 prototype: You decided on 8 of 8 things, with Plan the room and Done, shown only once everything was decided" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/ba/a-see-the-room.webp" alt="Current app: Everything’s decided summary with See the room" loading="lazy"></div></div></div>
<div class="chg"><div class="chg-find"><span class="chg-k">Round 2 finding</span>

  Lost first-screen details after leaving the flow (P8, P9)

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

Progress discarded once you click out of a room

</div><div class="chg-col after"><span class="chg-lbl">After</span>

“Save as draft” button

</div></div><div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-placeholder.webp" alt="Round 2 prototype: Room details with Cancel and Continue, and no way to save a draft" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/hero-goal.webp" alt="Current app: Save as draft at the bottom of setup" loading="lazy"></div></div></div>
<div class="chg"><div class="chg-find"><span class="chg-k">Round 2 finding</span>

  Too many furniture filters, and the fit filter was hard to understand (class critique)

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

A separate fit filter above the catalog, plus freed-up areas drawn on the floor plan

</div><div class="chg-col after"><span class="chg-lbl">After</span>

Removed the fit filter and the freed-up areas. The catalog’s filter sheet now has one “Only what fits this room” switch

</div></div><div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-leaving-fit.webp" alt="Round 2 prototype: floor plan above the Fit filter" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/ba/a-fit-filter.webp" alt="Current app: Only what fits this room filter" loading="lazy"></div></div></div>
<div class="chg"><div class="chg-find"><span class="chg-k">Round 2 finding</span>

  Assign step read as already completed, so participants made no decisions (P7, P10–P12)

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

Every object tagged Me or Alex in the same list as the decisions

</div><div class="chg-col after"><span class="chg-lbl">After</span>

Ownership is asked in setup (“Whose things are in this room?”), and Sort opens on “Select the ones that are,” with chips for the invitee, the inviter, or shared items. Users now cannot continue until belongings are assigned to someone

</div></div><div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-assign.webp" alt="Round 2 prototype: every item tagged Waiting for Alex" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/ba/a-select-ones.webp" alt="Current app: Find objects with Select the ones that are Mine, Vivian’s or Shared" loading="lazy"></div></div></div>
<div class="chg"><div class="chg-find"><span class="chg-k">Round 2 finding</span>

  Current room and redesign versions looked identical (P8–P11)

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

Current room and Proposed layout buttons, but the plan looked the same in both

</div><div class="chg-col after"><span class="chg-lbl">After</span>

Added a layout chip that names the version on screen, like Original or Draft. Sort also gets a photo and 3D view switch

</div></div><div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-view-in-room.webp" alt="Round 2 prototype: Redesign tab with Current room and Proposed layout buttons" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/ba/a-layout.webp" alt="Current app: Layout sheet with Original and Draft" loading="lazy"></div></div></div>
<div class="chg"><div class="chg-find"><span class="chg-k">Round 2 finding</span>

  Unclear why you’d invite someone (P8, P9)

</div><div class="chg-cols"><div class="chg-col"><span class="chg-lbl">Before</span>

“Invite someone” with no reason given

</div><div class="chg-col after"><span class="chg-lbl">After</span>

The invite message now names the room, what it’s becoming, and how many of their things are in it. The People tab shows each person’s items and whether they’ve decided.

</div></div><div class="chg-shots"><div class="chg-s"><img class="chg-img" src="assets/ba/b-invite.webp" alt="Round 2 prototype: Who’s helping? Invite someone" loading="lazy"></div><div class="chg-s"><img class="chg-img" src="assets/ba/a-invite.webp" alt="Current app: invite message with the room and item count" loading="lazy"></div></div></div>
</div>

Some things we kept unchanged on purpose:

- **No store links or buying:** this was left out even though P1 and P4 asked for store links, since we wanted to avoid a decluttering app that pushes purchases, and our furniture dataset was limited.
- **No “keep, but move it” option:** P3 asked to keep something but move it to another room. Our first iOS build had a “Keep, but move it” choice, and we took it out the same day when we switched to the five decisions in our new design. Moving things around is handled in Redesign instead.
- **No separate empty-room mode:** P7, P8, and P9 asked for this, wanting to see the room with things removed. Leaving belongings show see-through in the plan, and you can hide any kept object in a layout, which covers most of this request.

### What we'd test next

For future testing, we’d want to see how people handle Shared Space in the actual rooms they mean to change.

- **End-to-end parent-child sync:** run our TestFlight build across two phones, with a parent and an adult child sorting a real shared room.
- **Blocker task re-test:** re-run task 5, planning with AR and adding a piece of furniture to the room, with new participants to see if “View in AR,” the 3D view, and step guidance let them open the app’s AR feature unassisted.
- **AI-suggestion acceptance:** include a couple of items that may be wrongly detected, and see if any users catch them during scan review.
- **Realistic sentiment on decisions:** see how participants react to decisions like “Donate or sell” and “Throw out” when they decide on their real belongings instead of role-playing.
- **Untested features and sharing boundaries:** test features like room deletion, save as draft, decision and status labels, and whether sharing permissions work as expected.
- **Accessibility testing live:** run usability tests with an older participant using large Dynamic Type or VoiceOver, to see if our accessibility audits hold up with real users.
- **Sorting only vs. sorting and planning:** compare participants’ opinions after using just sorting versus sorting and planning, to see if one feature has more value on its own (given P10’s preference for measuring her room with physical tools, and other participants’ interest in just the scan-and-clear feature).
- **Tighter user testing protocol:** keep future sessions moderated and present clear task cards before opening the app.
