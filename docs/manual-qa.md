# OST 0.3.9 Manual QA

Use this checklist for a release candidate built on macOS 26 or later on Apple Silicon.

## Build record

- Commit/tag:
- macOS and Mac model:
- App path:
- ZIP SHA-256:
- Tester/date:
- Result and notes:

## Automated preflight

- Run `swift test` and confirm all Swift Testing suites pass.
- Run `script/test.sh` and confirm the Xcode unit tests pass.
- Run `script/verify_privacy.sh --static`.
- Build the Release configuration for `platform=macOS,arch=arm64`.
- Verify `CFBundleShortVersionString` is `0.3.9` and `CFBundleVersion` is `15`.
- Verify the app and embedded XPC with `codesign --verify --deep --strict`.
- Confirm the main app has no network client entitlement and the downloader XPC does.

## Launch and permissions

- Launch the packaged app and confirm the OST icon appears in the menu bar without a Dock icon.
- On a clean first launch, confirm the overlay is unlocked and can be moved or resized; after locking it, relaunch and confirm the saved lock choice is restored.
- Choose **Settings…** and confirm the Settings window opens in front as the active key window.
- Open Settings > General. Make sure that Version shows `0.3.9 (15)` and matches the app bundle.
- Select an MLX transcription model that is not downloaded, start capture, and confirm macOS requests System Audio Capture permission before opening Model settings.
- Switch to Apple Speech after selecting automatic input, then start capture and confirm the input is repaired to a fixed language instead of opening Model settings.
- Deny permission and confirm OST shows a clear error and a button to open the relevant System Settings page.
- Grant permission, restart capture, and confirm system audio is transcribed.

## Multilingual input

- Select Qwen3 ASR, automatic input, and Korean output. Restart capture and alternate English, Chinese, English, then Korean. Check that each first utterance after a switch uses the right translation pair and Korean passes through unchanged.
- Play English followed immediately by Chinese without a pause, then reverse the order. Check both scripts and their Korean translations in the overlay and session files. Repeat with the microphone set to transcribe and translate.
- With both Apple Translation packs missing, confirm each request is shown in turn. Decline the first and verify the next still works. Stop capture while waiting and confirm stale text is never replayed.
- Switch to fixed input and confirm the preview still updates and embedded names are preserved.

## Continuous subtitles

- Watch a video or join a meeting for at least 10 minutes.
- Confirm current text updates without blank flashes or disappearing confirmed text.
- Stop capture immediately after a short phrase and confirm its final words replace the volatile preview and remain visible.
- Confirm an identical sentence is not duplicated when Apple returns cumulative/final results.
- Pause after a phrase, then continue. If Apple Speech revises the punctuation, check that the overlay and session file each contain the corrected phrase once.
- Confirm a deliberately repeated sentence later in time is preserved.
- Confirm the current translation preview uses its reserved two lines and never covers confirmed translations.
- Confirm EPD stabilizes translation without forcing a new visible line after every pause.
- Confirm the newest content remains visible at the bottom of each area.
- Alternate short and wrapped translations with the combined overlay set to two confirmed lines. Check that two short translations fit above the preview even when the translation font is larger than the transcript font.
- Speak continuously, then stop during a short phrase. Check the last confirmed translation in the overlay and, if enabled, the session file.

## Long capture sessions

On a Mac, compile the isolated memory test from the repository root. Run the resulting executable.

```bash
xcrun swiftc -O -parse-as-library Sources/OSTCore/Domain/{Language,Transcript}.swift \
  Sources/OSTCore/Pipelines/{SegmentStore,SessionLogWriter,SpeakerDiarization}.swift script/test_long_session.swift -o /tmp/ost-long-session-test
/tmp/ost-long-session-test
```

The test processes 100,000 synthetic segments and delayed speaker labels on two independent input timelines. It measures peak resident memory after warm-up and counts lines in both session files.

- Record continuously with session files enabled for at least one hour.
- Record memory use in Activity Monitor after warm-up and every 15 minutes.
- Scroll back after 1,000 confirmed segments and inspect both live previews.
- Continue past 3,000 segments with alternating short and long translations. Check for blank history or a frozen scroll position as old rows expire. Scroll up to read earlier results, then return to the bottom and verify automatic following resumes.
- In the combined overlay, scroll up in just one track. Verify the other track keeps following new captions. Return to the bottom and confirm that a late translation wrapping onto more lines leaves the newest caption visible.
- Compare the first and last saved lines with the corresponding spoken phrases.
- Stop and restart ten times. Look for a rising memory baseline after each stop.
- Repeat with Apple Speech, Qwen3 ASR, and both audio inputs. Record the model and hardware.

## Overlay and appearance

- In Settings > Overlay, confirm the window preview immediately reflects combined/split layout, confirmed-line count, alignment, text styles, and background appearance.
- Test combined and split windows.
- Test 2, 3, 5, and 10 confirmed lines per area. Confirm the window grows and shrinks when the value changes.
- Confirm two preview lines are added independently of the configured confirmed-line count.
- Test left, center, and right alignment; verify left is the default.
- Unlock, move, and resize the overlay; lock it and verify click-through behavior.
- Test transcript, confirmed translation, and preview font sizes/colors plus background color/opacity.

## Menu bar subtitle actions

- With no subtitles, verify that saving and clearing are unavailable. A live preview should enable only clearing. Check all four app languages.
- Move and resize windows, then choose **Reset overlay position and size** in the menu bar. Test combined and split layouts, including hidden and locked windows. Verify that captions, lock state and visibility survive. Relaunch and check that the old position does not return.
- With automatic recording off, save each of the three **Save Subtitles** options during capture and after stopping. Check UTF-8 text, microphone and speaker labels, missing translations, and identical source and translation. Verify that no session files were created.
- Leave the save panel open while new speech arrives. Verify that the file reflects the confirmed text at menu selection. Cancel a save, try a read-only location, and retry. Confirm that an active session file cannot be overwritten.
- Cancel **Clear Subtitles**, then confirm it. Confirm that cleared text stays out of the overlay and subsequent exports when late translations arrive. New speech should appear normally and automatic session files should retain both old and new text.
- Cancel the next startup and check that the previous subtitles are still available to save.

## Models and languages

- Confirm the app display language defaults to English.
- Switch the app UI among English, Chinese, Japanese, and Korean and confirm the menu, settings, and overlay guidance update immediately.
- Confirm Apple Speech and Apple Translation remain the default providers.
- Confirm Apple Speech offers English, Chinese, Japanese, and Korean only, with both Simplified and Traditional Chinese selectable.
- Download one available MLX model, confirm progress/cancel/resume, then test **Show in Finder** and **Delete Downloaded Model**.
- For MLX translation, confirm only translated text is displayed and prompt/prefix echoes are removed.
- Edit the MLX translation prompt and restore the default prompt.

## Speaker diarization

- In General, check Off, Microphone only, System audio only, and Both independently of Quiet audio boost. Restart capture after changing the selection. Selecting an input must not enable the microphone.
- Start with no model installed. Check the menu notice and confirm transcription continues. Download Sortformer in Models and restart capture.
- With two speakers taking turns, compare confirmed source and translation rows. A label can arrive later. Check that text is neither duplicated nor retranslated and the scroll position is preserved. Numbers are local to each input. Check that short and overlapping turns can stay unlabeled.
- Stop midway through a two-second window, restart, and check for stale labels. Under memory pressure, confirm the notice appears and transcription continues.
- To exercise the Metal model with the public 30 s fixture, set the following variables for the test runner. Use a verified model directory containing config.json and model.safetensors. No live capture is required.

```bash
TEST_RUNNER_OST_TEST_SORTFORMER_DIR="/path/to/verified/model" \
TEST_RUNNER_OST_TEST_SORTFORMER_MINUTES=20 script/test.sh
```

The opt-in test checks both input clocks, turn bounds, active memory after warm-up, cache size and restoration of the previous MLX cache limit. A second test forces a queue overflow and compares cancellation with a normal drain across consecutive sessions. Audio is processed faster than real time.

## Quiet audio boost

- Confirm Settings > General > Quiet audio boost defaults to Off on a new install and after upgrading from 0.3.6.
- With microphone capture disabled, select Both. Restart capture and confirm there is no microphone permission prompt.
- With headphones and both inputs enabled, try Off, Microphone only, System audio only, and Both. Restart capture after each change. Compare the same quiet phrase on each input, followed by normal speech and silence.
- Verify that device volume stays unchanged and check for unwanted captions during background noise. Relaunch OST and check that the selected inputs persist.

## Keyword boosting

- In Settings > Models, enter a product name and a technical term under Keyword boosting, one term per line.
- Relaunch OST and make sure that the terms remain in the editor.
- Select Apple Speech and make sure that the interface states that keyword boosting requires Qwen3 ASR.
- With an installed Qwen3 ASR model, restart capture and play audio that contains the terms.
- Compare confirmed transcripts with and without the terms for both fixed input and automatic language detection.
- Record recognition differences and any incorrect insertions. Live previews do not use the terms.
- Clear the list and restart capture to make sure that transcription still works without hints.

## Microphone input

- With no microphone connected, enable microphone input and start capture. Make sure that OST reports an unavailable microphone and stays open.
- Start capture with Microphone input set to Off. Make sure that macOS does not request microphone permission.
- Select Transcribe only in Settings > General > Microphone. Restart capture and grant microphone permission.
- Play system audio and speak into the microphone. Make sure that both transcripts appear and only system audio receives translations.
- Select Transcribe and translate, then restart capture. Make sure that both inputs receive transcripts and translations.
- Speak while system audio plays. Make sure that both live previews remain visible until their own final results arrive.
- Repeat the same words on both inputs. Make sure that OST keeps both results with separate source identities.
- Change the microphone text color in Appearance. Make sure that microphone history and both previews use the new color and microphone symbol.
- Test combined and separate windows. Make sure that neither input covers the other preview or confirmed history.
- Test Apple Speech and Qwen3 ASR with fixed input and automatic detection where supported.
- Deny microphone permission. Make sure that the error names the microphone and that its permission settings button opens System Settings.
- Change the default input device during capture. Make sure that capture restarts with the new device.
- Sleep and wake the Mac. Make sure that both inputs resume, then stop and restart capture.
- Enable session files. Make sure that saved microphone transcripts and translations start with `[Microphone]`.
- Return microphone input to Off, then restart capture. Make sure that OST releases the microphone and still transcribes system audio.
- Use headphones for source separation tests. Record duplicate microphone text when speakers play near the microphone.

## Optional session files

- Confirm **Save each session to text files** is off by default.
- Enable it, select a local folder, capture two confirmed segments, and stop.
- Confirm exactly one `yyyy-MM-dd-HH-mm-ss-transcript.txt` and one matching `-translation.txt` file are created.
- Confirm corrected results update in place instead of creating duplicate lines.
- Confirm no audio file is created.
- Disable session files and confirm the next capture creates no text files.
- Disable session files mid-capture and verify that neither file receives new text. Re-enable saving and verify that recording resumes only with the next capture. Test the menu link to Privacy settings if the selected folder becomes unavailable.

## Privacy and network

- Confirm the Privacy tab uses plain language and states that user content is not sent outside the Mac.
- During capture, inspect connections and confirm the main OST process opens no network connection.
- Start a model download and confirm only the downloader XPC makes a network connection.
- Confirm no logs contain audio, transcript, or translation content.

## Packaging

- Extract `OST-0.3.9-macos-arm64.zip` to a clean directory.
- Confirm the executable is arm64 and the app contains `en`, `zh-Hans`, `ja`, and `ko` resources.
- Re-run strict code-sign verification on the extracted app.
- Launch the extracted app. If quarantine blocks the ad-hoc build, follow the README note and record the exact Gatekeeper message.
