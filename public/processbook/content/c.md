---
letter: C
title: Technology
short: Technology
headline: How LiDAR, on-device detection, and AR shaped the app
---

### Why this technology

We decided to build Shared Space as an iPhone app using Swift. It made the most sense for this application to be on the phone so users can easily access it at any time to make quick sorting decisions, and the features we needed were compatible with our phones and the chosen software, Swift. LiDAR was used to scan and measure the room and detect objects; the camera was used to take photos, where AI was used to suggest objects in those photos; and the AR allowed people to preview their new room. These three features use Apple frameworks such as RoomPlan, YOLOv3 Core ML, RealityKit, and ARKit and work best with Swift.

### Real capabilities and limitations, and how they shaped our design

* **LiDAR room scanning** uses Apple RoomPlan to measure dimensions of the room, including walls, doors, and windows. It can also detect large furniture such as desks, tables, chairs, sofas, and TVs.
  * It can’t detect smaller objects such as water bottles, clothes, or books.
  * LiDAR is also more successful when scanning the room at a slower pace
  * LiDAR is only supported for iPhone Pros
  * **Shaped Design:** If an iPhone is not a Pro, the user can enter the size of the room manually. There’s another feature where, when you take a photo, it can detect the smaller objects in the photo. Because the scanned items can also be inaccurate, there’s a step for users to check that the items scanned are accurate, with the ability to fix those that aren’t.
* **Object detection from photos** uses YOLOv3, Apple’s Core ML version.
  * This feature can recognize 80 common objects like chairs, bottles, laptops, and TVs.
  * **Shaped Design:** Because this feature can be inaccurate at times, the design has a suggested label where the user gets to confirm, rename, or remove the object. If an object isn’t detected, users can add items manually.
* **AR preview (ARKit and RealityKit)**
  * This lets users place furniture at true size; however, it doesn’t work well in darker environments and can’t remove existing objects in the room.
  * **Shaped Design:** It also includes a floor plan and 3D view to help plan the room. There are instructions on what to do when using the AR. There’s also a red warning notification when pieces overlap or don’t fit.
* **Supabase Database**
  * This allows for two users to communicate with one another; this includes making decisions on items and making room plans together. This syncs the data between the two different iPhones.
  * The data won’t save if the user doesn’t have internet
  * **Shaped Design:** The design addresses when the phone isn’t connected to the internet, and the changes won’t sync by sending the user an in-app banner.


### Evidence it works

It’s a live beta on TestFlight: [testflight.apple.com/join/2kR1fV3P](https://testflight.apple.com/join/2kR1fV3P)

You can download Shared Space to test the features out or look at our demo to see how it works! If you download the application on two phones, you can share the invite link with the second phone and see how the synchronization works.

### Anything Wizard-of-Oz, disclosed

> **Disclosure:** The furniture catalog uses a sample dataset; the furniture has real dimensions, but there are no prices and only limited store links since retailers like IKEA or Amazon don’t have this data publicly available. This was approved by our instructors.

### Getting to beta on TestFlight

Amanda enrolled in the Apple Developer Program to be able to get the App into TestFlight. She vibecoded the application in VS Code using Claude Code and in the language Swift, which supports iPhone application development. She used Xcode to build and install the app locally on her phone. She had to submit a Beta App Review for the first external build, and it took 2 days to get approved. Any external builds after that only took around 5 minutes to get approved.
