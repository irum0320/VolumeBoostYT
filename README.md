# VolumeBoostYT

A powerful iOS tweak that provides an independent, gesture-based volume control for YouTube, completely separate from the system volume. It also works in [other apps](#using-it-in-other-apps) that use the standard iOS audio players.

## Features
- **Independent Audio Amplification:** Boost YouTube's own volume by up to +46 dB (200x amplitude) or lower it, without touching the iOS system volume. Large boosts are meant for quiet videos; on already loud videos, peaks hit full scale sooner and more gain mostly adds clipping.
- **Right-Edge Gesture:** Swipe inwards from the right edge of the screen, then drag up (louder) or down (quieter).
  - Only an inward swipe that starts within 25 pt of the right edge and begins within about 40° of horizontal activates it; steeper swipes stay normal scrolls.
  - Taps and scrolls near the edge still reach YouTube (buttons, Shorts actions, keyboard keys).
  - Volume moves in dB (12 pt of travel per dB), so up and down feel the same. 100% has a small detent with a haptic tick; the maximum and mute tick too.
- **HUD Indicator:** Shows perceived loudness and the gain in dB while you drag. Perceived loudness roughly doubles every +10 dB, so +10 dB reads 200%, +20 dB 400%, and the +46 dB maximum about 2429%.
- **Audio Diagnostics (test builds):** With `ENABLE_AUDIO_DIAGNOSTICS` set to 1 in `Tweak.x`, the HUD also shows which players carry audio, the format YouTube feeds its audio renderer, and the source/boosted peak level (the value turns orange when boosted peaks exceed full scale).
- **No Overlay Views:** A gesture recognizer on YouTube's window, not a view placed on top, so YouTube's fullscreen rotation and layout are untouched.
- **Respects YouTube's Own Volume:** The boost is applied on top of whatever volume YouTube sets (e.g. muted previews, ads), and turning the tweak off restores it.
- **In-App Settings Integration:** Enable or disable the tweak from YouTube Settings. With YouGroupSettings installed it appears in the shared "Tweaks" group.
- **Universal Compatibility:** Works with AVPlayer, AVAudioPlayer, AVAudioPlayerNode and AVSampleBufferAudioRenderer pipelines. Detects YouTube by its classes, so changed bundle IDs from sideloading (LiveContainer, Feather, ...) are fine.

## What's New
### 1.1.1
- **Works in other apps again:** the `.deb` loads into other apps, as it did in 1.0.2. 1.1.0 limited it to YouTube.
- **Easier to trigger:** the swipe can be up to about 40° off horizontal (27° in 1.1.0), and other gestures in the app should no longer cancel it.

### 1.1.0
- **The right edge works again:** taps and scrolls that start there now reach the app. 1.0.2 swallowed them.
- **New gesture detection:** only a one-finger swipe in from the right edge starts it.
- **Even sensitivity:** lowering the volume is much less sensitive than in 1.0.2, and 100% has a small detent.
- **New HUD numbers:** they show perceived loudness, not the old slider value. The maximum boost is still 200x (+46 dB).
- **The app's own volume is kept:** the boost is applied on top of it, so the same boost can sound quieter than in 1.0.2.

**Upgrading a sideloaded app:** remove the old `VolumeBoostYT.dylib` before adding the new one. Having both applies the boost twice.

If the new version doesn't work for you, [1.0.2](https://github.com/irum0320/VolumeBoostYT/releases/tag/v1.0.2) is still available.

## Using It in Other Apps
The same gesture works in other apps that play audio through AVPlayer, AVAudioPlayer, AVAudioPlayerNode or AVSampleBufferAudioRenderer inside the app itself.

- **Jailbroken:** install the `.deb`. It loads into every app except SpringBoard. To keep it out of an app, turn it off for that app in a tweak manager such as Choicy.
- **Sideloaded:** inject `VolumeBoostYT.dylib` into the app's IPA, the same way as for YouTube.
- **When the gesture is on:** outside YouTube it only responds once the app has created one of these players. Otherwise right-edge swipes are left alone.
- **What won't work:** apps with their own audio engine, and web pages in browsers, because their sound doesn't go through these players.
- The on/off switch exists only in YouTube Settings.

## Supported Environments
- **Rootless Jailbreaks:** Install the `.deb` with Sileo, Zebra, etc.
- **Sideloaded Targets:** Can be injected via tools like LiveContainer into decrypted YouTube IPAs.

## Installation (Self-Build via GitHub Actions)
To ensure you always have the latest version compiled from source, you can build the tweak yourself directly on GitHub without installing any local tools:

1. Click the **Fork** button at the top right of this repository to create your own copy.
2. Go to the **Actions** tab in your forked repository.
3. Click on the **"Build Tweak"** workflow on the left sidebar.
4. You may need to click a button that says *"I understand my workflows, go ahead and enable them"*.
5. Click **Run workflow** -> **Run workflow** (green button).
6. Wait 1-2 minutes for the virtual Mac to compile the code.
7. Go to the **Releases** tab on the right side of your forked repository.
8. Download the raw `.dylib` or `.deb` files directly from the latest generated release.

Releases are published only from the `main` branch. Builds from any other branch can be downloaded from the workflow run's **Summary** page (Artifacts).

- Use the `.dylib` file to inject into YouTube or other app IPAs via sideloading (LiveContainer, TrollStore, etc.)
- Use the `.deb` file to install on jailbroken rootless devices (Sileo, Zebra, etc.)

