---
letter: E
title: Feasibility and systems
short: Systems
headline: How room updates and item decisions sync between phones
---

### System diagram

| Phone 1 (Parent’s phone) | ⟷ | Database (Supabase) | ⟷ | Phone 2 (Kid’s phone) |
| :---: | :---: | :---: | :---: | :---: |
| LiDAR Scan for walls and furniture |  | Anonymous sign-in (no need to log in) |  | Join with code |
| AR preview to see plan |  | Data for sorting + photos stored here  |  | Gets to sort items scanned |
| Camera + AI suggests items |  | Synchronizes data between phones |  | Gets to see and approve or disapprove plan |


### User flows

<figure class="wide flowfig"><img src="assets/user-flows.svg" alt="Flowchart of the four stages: setting up a room, scanning and checking it, sorting between the parent's and child's phones, and planning, with each decision point and outcome."><figcaption><b>How a room moves through Shared Space</b>Sorting and planning run only if the parent chose them in step 1.</figcaption></figure>

### Technical constraints and how we resolved them

| Constraint | How we resolved it |
| :---- | :---- |
| **LiDAR only on iPhones that are Pro** | We built a feature where users can enter the size of the room manually. |
| **RoomPlan with LiDAR scanning misses smaller items** | There’s an additional step where you can take a photo, and AI gives suggestions on what the item is so you don’t have to enter it manually. Users can also add additional items manually.  |
| **YOLOv3 scanning only recognizes 80 kinds of objects. So sometimes objects are mislabeled or missed.**  | The user has to check over results and gets to fix them if they’re inaccurate. They can also add any items manually.  |
| **AR tracking doesn’t work well in darker lighting** | The application also includes a floor plan and 3D view to help plan the room. There are instructions on what to do when using the AR.  |
| **Syncing between two phones needs internet; otherwise, data won’t save** | The design addresses when the phone isn’t connected to the internet, and the changes won’t sync by sending the user an in-app banner. |

### Hardware

Only the iPhone hardware, nothing in addition

* **Size and Weight:** Depends on the model of the user’s iPhone
* **Battery:** Scanning and AR likely take up more battery compared to other features, but are not used for long periods of time.
* **Sensors:** Scanning, AR, and object detection are used (RoomPlan, YOLOv3 Core ML, RealityKit, and ARKit)
* **Durability:** Relies on iPhone durability
* **Where it lives and charges:** on the user’s phone, charging the phone as they always do
* **Gets maintained:** The user downloads any application updates through TestFlight. The data is stored in Supabase. The user has control over data they want to delete from the database through the application.
