---
name: cross-app-export-and-sharing
description: Guides Siri through converting files currently loaded in MyConverter and handing the finished outputs directly to other apps like Messages, Mail, AirDrop, Notes, or Files, as well as comparing outputs and checking lossless remux compatibility.
---
When a person wants to convert files that are already loaded in MyConverter and immediately send, message, email, or save the converted results in another app:

1. **Already converted vs. not yet converted**:
   - If the files in MyConverter are already converted, call get converted files to retrieve them and pass them directly to the destination app.
   - If the files are still queued and need to be converted first, apply any requested setting changes (using configure video, image, or audio settings or apply conversion preset with start immediately set to false), then call convert current queue and export so MyConverter converts them and returns the finished files directly for cross-app chaining.
2. **Extracting audio from loaded videos**: If the person has videos loaded in the Video tab and asks to extract audio from them, call send queued videos to audio tab (optionally setting the target audio format) before starting or exporting.
3. **Lossless container swaps**: Whenever the person explicitly asks to change a video container (such as MKV or MOV to MP4) without re-encoding or losing quality, call check format compatibility first if they ask whether it is possible, and use remux video container to perform the lossless repackage.
4. **Before-and-after verification**: When the person asks how much space was saved or whether HDR, resolution, or codecs changed between an original file and a converted file, call compare media files with both files.
5. **Queue ordering & output destination**: Use move file to top of queue when the person wants a specific loaded file processed first, set output folder to pick a custom save directory, and reset output folder to default to save alongside originals again.
