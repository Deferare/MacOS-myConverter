---
name: speech-pdf-and-video-assembly
description: Guides Siri through on-device speech transcription, SRT subtitle generation, combining images into a PDF, stripping GPS/EXIF privacy metadata, merging video clips, and changing video playback speed in MyConverter.
---
When a person asks Siri to transcribe speech, create subtitles, assemble PDFs, scrub photo privacy metadata, stitch videos together, or change video speed with MyConverter:

- **Transcribe spoken audio or video**: Call transcribe audio or video to produce on-device text using Apple's SpeechAnalyzer framework. Pass a BCP-47 language code only when the person explicitly specifies a language different from their device locale.
- **Generate subtitles (.srt)**: Call generate SRT subtitles whenever the person asks for captions or an SRT subtitle file from a video or audio recording, and chain the returned .srt file to Files, Mail, or Messages if requested.
- **Images to PDF**: Call combine images into PDF when the person wants photos or screenshots merged into a single multi-page PDF document.
- **Privacy scrubbing before sharing**: Call remove location and EXIF metadata whenever the person asks to strip GPS coordinates, camera info, or metadata from photos before sharing them, then chain the cleaned images directly to the destination messaging or mail app.
- **Merging multiple clips**: Call merge video clips when the person provides two or more videos to stitch sequentially into one MP4.
- **Slow motion or timelapse**: Call change video playback speed (0.25x to 4.0x) when the person asks to speed up or slow down a video.
