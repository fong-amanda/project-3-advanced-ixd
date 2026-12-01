## Which device

- **iPhone 16 Pro**, or any iPhone with a LiDAR scanner (iPhone 12 Pro or newer Pro models), running **iOS 18** or later.

## How to open it

You'll need a Mac with **Xcode 16** or later (free from the App Store; open it once and let it install the iOS components). 

1. Download the repo (**Code › Download ZIP**, then unzip, or clone it) and double-click `ios/SharedSpace.xcodeproj`. Xcode downloads the supabase-swift package the first time it opens
   -  If Xcode doesn't open, open Xcode yourself. In the welcome window, click **Open…**, go to the unzipped folder, open the **ios** folder, select **SharedSpace.xcodeproj**, and click **Open**.

   The first time the project opens, Xcode downloads the supabase-swift package. Wait for it to finish before running the app.

### Option A: on a Mac, in the Simulator

2. In Xcode's toolbar, click the run destination menu (next to the SharedSpace scheme) and choose an iPhone Simulator, such as **iPhone 16 Pro**.
   
3. Click the **Run** button (▶) in the top-left corner of Xcode, or press **Command (⌘) + R**. The Simulator opens and launches the app. The first build takes a minute or two.

### Option B: on your iPhone
2. **Add your Apple ID to Xcode:** in the menu bar, choose **Xcode › Settings › Accounts**, click **+**, choose **Apple ID**, and sign in.
3. **Set up signing:** in the left sidebar, click **SharedSpace** with the blue icon at the top, then **SharedSpace** under **TARGETS**.
   - In the **General** dropdown, change **Bundle Identifier** from `com.example.sharedspace` to something unique, like `com.yourname.sharedspace`.
   - Switch the dropdown to **Signing & Capabilities**, open the **Signing** section, check **Automatically manage signing**, and choose **Your Name (Personal Team)** under **Team**.
4. **Connect your iPhone** with the cable, unlock it, and tap **Trust** if it asks "Trust This Computer?"
5. **Choose your iPhone** in Xcode's run destination menu, at the top of the list. If Xcode says it's preparing the phone, let it finish. If Signing & Capabilities shows a warning about no devices or no profiles, click **Try Again** now.
6. **Turn on Developer Mode** on the iPhone: Settings › Privacy & Security › **Developer Mode**, then restart the phone and tap **Turn On** when asked.
7. Click **Run** (▶) or press **Command (⌘) + R**. If your Mac asks for permission for "codesign" to use your keychain, enter your Mac password and click **Always Allow**.
8. **Trust yourself as a developer** the first time the app opens: on the iPhone, go to Settings › General › **VPN & Device Management**, tap your Apple ID under **Developer App**, and tap **Trust**. The phone must be online for this, and a VPN can block it, so turn any VPN off first. Then open Shared Space from your home screen and allow camera access when asked.

## What's faked
- **Live AR view of a design in the room:** [not built yet]
- **Furniture catalogue, prices and store links:** [not built yet]

## Change log
1. People said sort vs repurpose feel like two apps; testers wanted the Sort tab only when the room has things in it.
-  The user can now determine if they only want the room for sorting, planning, or both. 

2. People said to show the sorting and planning state on the Home room card
-  Room cards now show sorting and planning tags with their status

3. Actually implement Apple's RoomPlan scanning
-  Detected furniture actually becomes added items now, before it wasn't fully working

4. People said suggestions should automatically update after a photo is added
-  AI photo detection now suggests items from the photo and the user has to confirm each one rather than it being added automatically.

5. People said to make scanning more obvious
-  The photo step now has a pop up that explains AI detection with how it works. 

6. Ethical Audit: Photo step offers camera, upload or example with no text about storage or sharing
-  Green notice above the choice: who can see the photo, what to leave out, how to delete

7. Ethical Audit: There is no delete option, so a room and its photo stays forever
-  Host sees Delete room and photos. A confirmation sheet removes the room, photo, decision, and code. Tested: the home screen shows 0 rooms afterwards

8. Ethical Audit: Pin border is green, blue or orange; screen reader says only the item name
-  Pin label shows the name and status now; so screen reader will read that too

9. Ethical Audit: 9 distinct text color pairs below 4.5:1(ex. gray size text on green background), most controls under 44 px, animation ran with reduce motion 
-  All screens pass AA in light and dark mode except disabled buttons; controls are at least 44px except the numbered photo pins, which keep a small look with a 44px tap area; reduce motion stops CSS animation and the 3D camera movement
10. People couldn't tell scanned things apart ("which table is which?") or fix the scan
-  "Check the scan" numbers each thing on the plan and in the list, with a photo the camera took of it during the scan. Things can be renamed, changed to another kind, removed, or added by hand. The photo stays with the item in Sort.

11. The scan read a closet as a door
-  Doors, closets and windows are listed after a scan and each can be switched (or removed). Closets are also in "Walls, doors & windows" and draw as folding doors.

12. The photo step repeated what the LiDAR scan already did
-  Scanned rooms skip it; rooms drawn by hand get a clearer explanation of why the photo is needed.

13. After closing "Everything's decided" there was no way to the room
-  "See the room" is now also at the bottom of the Sort list once everything is decided.

14. Things marked to leave still showed in the room
-  They're hidden in every view, including "Current room"; "Show them" brings them back as outlines.

15. Furniture: tabs, search, pictures, fit
-  Tabs start with what the planned use needs (a home office starts with Desks), with a search box. Every piece has a picture (drawn from its 3D model, or a real photo if `<id>.jpg` is added to Resources/Furniture), a 3D view to turn around, and a link to the real product. Only pieces that fit in the room are shown. The fit filter (and the dashed freed-up areas on the plan) was removed: testers found it confusing.

16. Furniture already in the room couldn't be moved, and looked like boxes
-  Kept things can be dragged in the floor plan and 3D (saved in Proposed layout; "Put it back" undoes it). In 3D they're drawn as a bed, desk, chair, shelf and so on.

17. In 3D, turning the room left the wrong walls in the way
-  The walls between you and the room are always cut low and the far walls stand full height; they swap as you turn the room.
