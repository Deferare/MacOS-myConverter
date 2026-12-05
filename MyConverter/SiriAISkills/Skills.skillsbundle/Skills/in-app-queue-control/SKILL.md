---
name: in-app-queue-control
description: Guides Siri through inspecting, configuring, estimating, starting, canceling, and managing queued files inside an open MyConverter window.
---
When MyConverter is open in the foreground or the person refers to files already loaded in MyConverter:

1. **Orient first when state is unclear**: Call the get queue summary tool first if the person asks what is loaded, what is running, or gives an ambiguous request without naming Video, Image, or Audio.
2. **Prefer typed setting tools for exact adjustments**:
   - Use configure video settings, configure image settings, or configure audio settings whenever the person specifies exact parameters (format, H.265/H.264/ProRes encoder, resolution, FPS, bitrate, quality, PNG compression, sample rate, or mono/stereo). Leave unmentioned parameters unset so existing settings stay intact.
   - Use apply conversion preset for common scenarios like Discord compact, YouTube 1080p, Apple HEVC, animated GIF, web WebP, transparent PNG, podcast voice, or lossless FLAC.
   - Use configure and convert current files only when the request is open-ended natural language.
3. **Estimate before starting when size matters**: If the person asks how big the output will be or wants to check savings before converting, configure the requested settings with start immediately set to false, then call estimate output file size, and only call start conversion if they asked to proceed.
4. **Act on onscreen or named queued files**: Use the queued media file entity search to locate a specific loaded file by name, extension, or media type. Use convert queued media files or remove files from queue for targeted actions, and open queued media file to jump straight to that file's tab.
5. **Respect active conversions**: Never clear the queue, remove files, change output folder, or reset settings while a conversion is actively running. Use clear all conversion queues when the person explicitly asks to empty every tab (it safely asks for confirmation and skips busy tabs). Check status or ask before canceling an in-progress job.
6. **Sharing finished outputs**: After a conversion completes, use get converted files to retrieve the finished outputs for sharing to another app, or show output folder to reveal them in Finder.
