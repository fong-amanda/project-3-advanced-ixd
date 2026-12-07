---
letter: H
title: Edge cases and error states
short: Edge cases
headline: How the app handles failed scans, missed items, and lost connections
---

### What happens when the technology fails

1. When the phone doesn’t have LiDAR, the user won’t see the option for scanning. Instead, they’ll only see a way to input the dimensions manually.
2. When the LiDAR scan measures incorrectly or mistakes what is a wall, window, or door, the user can manually adjust these things or rescan.
3. When the scan misses small items, the user will see they’re not in the list, but have the opportunity to add them manually.
4. When the AI mislabels items, that’s fine because the user has to confirm them first. If the user sees that an item is mislabeled, they can easily rename it themselves.
5. Because users likely don’t know how to use AR correctly, there are instructions on what to do when using the AR feature.
6. When the internet isn’t connected, there’s a banner to alert the user that changes won’t be synced. Changes stay local and retry when connected to the internet.
7. When sharing isn’t set up, the app still works, but there’s a banner alerting the user that sharing is currently unavailable.

### What happens when the user makes a mistake

1. When the user makes a wrong decision, they can always go back to change something, redo an action, or edit their input. Even if they invite the wrong person, they can unsend the text or remove the person from the room and generate a new code.
2. If the user deletes an item by accident, there’s an undo banner that pops up for a few seconds.
3. If the user accidentally clicks the delete button for a room, there’ll be another confirmation message for the user to verify they want to delete it.
4. If the user enters the wrong room code, they can easily retype it and retry
5. If a user exits in the middle of creating a room, it’ll save as a draft
6. If the user denies camera access, the app will explain why it needs the camera for those features, but there are still manual alternatives for the user.
7. If the user overlaps furniture in the plan, the furniture shape outline turns red, and there’s an error banner that alerts the user.
8. Empty states have text to notify the user, instead of the screen being blank

### What happens when the environment gets in the way

1. When LiDAR is not working due to poor lighting or other factors, there are prompts to guide the user throughout the scanning process. But there are also manual alternatives for when LiDAR isn’t available.
2. If there’s no internet, there’s a banner alerting the user that sharing won’t work. But synchronization will retry when it’s connected to the internet again; changes are saved to the phone first.
