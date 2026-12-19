# VolumeBoostYT

A powerful iOS tweak that provides an independent, gesture-based volume control for the YouTube app, completely separate from the system volume.

## Features
- **Independent Audio Amplification:** Boost YouTube's own volume up to 2000% (20x, +26 dB) or lower it, without touching the iOS system volume. The HUD shows the gain that is actually applied.
- **Right-Edge Gesture:** Swipe inwards from the right edge of the screen, then drag up (louder) or down (quieter).
  - Only a near-horizontal inward swipe that starts within 25 pt of the right edge activates it; vertical or diagonal swipes stay normal scrolls.
  - Taps and scrolls near the edge still reach YouTube (buttons, Shorts actions, keyboard keys).
  - Volume moves in dB (12 pt of travel per dB), so up and down feel the same. 100% has a small detent with a haptic tick; the maximum and mute tick too.
- **HUD Indicator:** Shows the current level as a percentage and in dB while you drag.
- **No Overlay Views:** A gesture recognizer on YouTube's window, not a view placed on top, so YouTube's fullscreen rotation and layout are untouched.
- **Respects YouTube's Own Volume:** The boost is applied on top of whatever volume YouTube sets (e.g. muted previews, ads), and turning the tweak off restores it.
- **In-App Settings Integration:** Enable or disable the tweak from YouTube Settings. With YouGroupSettings installed it appears in the shared "Tweaks" group.
- **Universal Compatibility:** Works with AVPlayer, AVAudioPlayer, AVAudioPlayerNode and AVSampleBufferAudioRenderer pipelines. Detects YouTube by its classes, so changed bundle IDs from sideloading (LiveContainer, Feather, ...) are fine.

## Tested Environments
- **Rootless Jailbreak Targets:** Compatible with standard Theos build processes.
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

- Use the `.dylib` file to inject into YouTube IPAs via sideloading (LiveContainer, TrollStore, etc.)
- Use the `.deb` file to install on jailbroken rootless devices (Sileo, Zebra, etc.)

