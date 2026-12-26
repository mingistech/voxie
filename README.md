# Voxie

![Illustration of Voxie listening during voice chat](docs/images/voxie-readme.png)

Voxie brings hands-free voice chat to Bionic for macOS.

## Install

Download the latest release ZIP, unzip it, and move Voxie to your Applications folder. Voxie requires an Apple silicon Mac running macOS 27.0 or later and Bionic. The integration has been tested with Bionic 1.2.9 and its English interface.

Open Bionic and open a new chat or select an existing chat with an empty composer. Open Voxie. Bionic handles transcription and playback.

## Voice chat

The header shows the active chat’s model selector in Bionic. Hover over it to check the chat title. Click **Start voice chat**. Allow microphone access in both apps. Bionic transcribes directly into its composer. Voxie meters the same input locally to detect a 1.25-second pause. Use **Send now** to finish early. Voxie stops transcription, waits for a stable draft, sends it, then triggers Bionic’s Read aloud on the completed reply. Listening resumes after playback. To type a message, stop voice chat and type directly in Bionic.

**Stop** ends the loop and leaves any unsubmitted transcript in Bionic. Listening times out after 15 seconds without detected speech or 60 seconds overall. Background noise can affect pause detection. Review any leftover draft before restarting.

Voxie uses macOS Accessibility with the Bionic app. In System Settings → Privacy & Security → System & App Protection Override, choose Voxie and allow only Bionic. This local build runs outside App Sandbox. No Bionic beta API or special agent settings are required. It uses English accessibility labels from Bionic 1.2.9. UI changes can break this integration.

- Bionic owns the history, model, tools and approvals. Select a local model for local inference. Bionic can use cloud services according to the chat settings.
- Keep the conversation visible, with no pending attachments or drafts. Avoid typing in Bionic while Voxie submits.
- If focus fails, click the empty Bionic message box and retry. Voxie checks the selected tab before submission and while waiting. Stop before switching tabs, then restart voice chat in the new conversation. Stop ends Voxie playback and listening. A turn already sent can still run in Bionic.
- Check Bionic for approvals or failures during long tasks. Voxie waits up to four minutes.
- Microphone capture uses the Mac’s selected input. Voxie measures levels in memory for pause detection and does not write microphone audio to disk.

## Mini Mode

Click the inward arrows in the lower-right corner to open the 120 × 140 floating widget. Drag the blue circle or background to reposition it. The lower-right outward arrows restore the full panel without ending your turn. Hover over the circle to check the Bionic chat name. Click **View issue** to expand an error or permission request. Voxie remembers the mode and widget position across launches.

## Voice circle

The circle responds to the microphone while listening and to Bionic’s playback while speaking. Conversation text stays in Bionic. Voxie uses a private Core Audio tap scoped to Bionic and its helpers during Read Aloud. It computes levels in memory and never saves the output audio. If asked, allow system audio recording for Voxie to enable playback animation. Without access, speech still works. Reduce Motion reduces the range of the circle.

## Development

Open the project and run the Voxie scheme in Xcode. Signing a personal build may require selecting your development team in Xcode. The optional launcher prefers the installed copy.
