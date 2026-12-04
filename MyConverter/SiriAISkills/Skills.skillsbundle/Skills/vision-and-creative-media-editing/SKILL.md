---
name: vision-and-creative-media-editing
description: Guides Siri through on-device Apple Vision and AVFoundation creative media tools in MyConverter, including background removal, OCR text extraction, AI aesthetics thumbnail picking, subject-aware smart cropping, and fast video clip trimming.
---
When a person asks for intelligent visual editing, text reading, or quick clip trimming with MyConverter:

- **Remove background / isolate subject / make sticker**: Call remove image background to produce transparent PNG cutouts using Apple's on-device Vision foreground mask. Set crop to subject to true if the person asks for a tight cutout or sticker.
- **Read text from an image, screenshot, or video**: Call extract text from media to run on-device Vision OCR with automatic language detection. If the file is a video and the person mentions a time (such as "at 10 seconds"), pass that video timestamp.
- **Best-looking thumbnail from a video**: Prefer pick best video thumbnail (powered by Vision Image Aesthetics scoring) when the person asks for the "best", "sharpest", or "nicest" thumbnail without specifying an exact timestamp. Use extract video thumbnail when they specify an exact timestamp, or extract multiple video frames when they want several frames to choose from.
- **Crop photos for social media or aspect ratios**: Call smart crop images with the matching aspect ratio (1:1 square, 16:9 widescreen, 9:16 vertical/Reels/Shorts, 4:3 classic, or 4:5 Instagram portrait) so Vision saliency keeps the main subject centered.
- **Trim or cut a video segment**: Call trim video clip with start and end times in seconds. If the person also wants the trimmed clip converted to GIF, compressed under a megabyte target, or shared in Messages/Mail, chain the returned trimmed file directly into the next tool.
