---
name: media-inspection-and-troubleshooting
description: Guides Siri through inspecting media metadata (resolution, codec, HDR, alpha, duration, file size), diagnosing compatibility warnings or conversion errors, and advising on optimal MyConverter settings.
---
When a person asks about the technical properties of a media file, wants to know why a conversion failed or warned, or asks for format recommendations in MyConverter:

- **External file inspection**: If the person provides a single file, call inspect media file to read its resolution, frame rate, codec, HDR, 10-bit, alpha transparency, duration, and file size. If the person provides multiple files and asks for total duration, combined storage size, or how many are 4K/HDR, call inspect media batch summary.
- **Queued file inspection**: If the person asks about files already loaded in MyConverter (such as whether a queued video is HDR, has alpha transparency, or what codec/resolution it uses), query the queued media file entities and read their metadata properties.
- **Diagnosing errors or warnings**: When a conversion fails or a compatibility banner appears in MyConverter, call diagnose conversion issues first so the person gets a plain-language explanation and the clearest setting change to fix it. Follow up by offering to apply the suggested fix using the appropriate configure settings tool.
- **Open-ended technical advice**: When the person asks comparative or advisory questions about their active queue (such as whether H.265 will save space or which format fits their files best), call ask MyConverter assistant, which inspects live queue metadata, size estimates, and warnings on device.
- **Format capability questions**: Call list supported formats when the person asks whether MyConverter supports specific containers or codecs like MKV, WebM, AVIF, WebP, HEIC, FLAC, or Opus.
