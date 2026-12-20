# SyncTheater — Setup & Party Install Guide (Mac Host + Android Speakers)

Turn your MacBook and nearby Android phones into a synchronized local Wi-Fi home theater with **no cloud accounts** and **no USB cables needed for guests**.

---

## 1. Host Setup (macOS 14.2+)

1. Build or launch the standalone Mac app:
   ```bash
   ./native/host-mac/scripts/build-mac-app.sh
   open native/host-mac/dist/SyncTheaterHost.app
   ```
2. **Audio Permission (First Time Only):**
   - Start any music/video on your Mac, then click **Start Live Stream →** in **SyncTheater Host**.
   - If macOS shows a **Captured Silence** banner, click **Open Privacy Settings**, enable **SyncTheater Host** under **Privacy & Security → Screen & System Audio Recording** (*System Audio Recording Only*), then click Stop & Start once.
3. *(If another Mac warns "unidentified developer", right-click `SyncTheaterHost.app` → **Open** → **Open**.)*

---

## 2. Installing on Friends' Android Phones (Zero-USB Wi-Fi Share)

1. Connect the Android phone to the **same Wi-Fi or mobile hotspot** as your MacBook.
2. In **SyncTheater Host**, click the **QR icon** (top-right) and switch the toggle to **Get Android App**.
3. Point the friend's **phone camera** (or Google Lens) at the QR code and open the `http://<mac-ip>:9001/` page.
4. Tap **Download SyncTheater.apk** and install it (tap **Settings → Allow from this source** if Android prompts for unknown-app install permission).

---

## 3. Joining & Controlling a Room

- **1-Tap Auto-Join:** Open **SyncTheater** on Android — your Mac appears under **Nearby Hosts**. Tap it to connect!
- **Or In-App QR Scan:** Tap **Scan QR** inside SyncTheater and switch the Mac QR card back to **Join Room**.
- **Spatial Roles & Calibration:**
  - From **SyncTheater Host**, use presets (**All Full**, **Stereo Pair**, **Movie + HPF**) or set each speaker's **Role** (`FULL`, `LEFT`, `RIGHT`, `REAR-LEFT`, `REAR-RIGHT`), **Volume**, **220 Hz Bass Cut (HPF)**, and **Offset (`-150..+150 ms`)**.
  - Avoid Bluetooth headphones on synced speakers (Bluetooth adds `~150–250 ms` variable delay; SyncTheater warns automatically when Bluetooth is active).
