FREE ENVY: a player for films and music
=======================================

Nothing to install. This folder IS the player.

FIRST THREE STEPS
  1. Double-click mpv.exe. An empty window with a start card opens.
  2. Drop a film, a song or a whole folder onto the window. Or press o and pick a file.
  3. Press m (or right-click) for the menu: every mode is a button there.
     Press F2 for the sheet with all keys.

Optional: run Setup.cmd. It makes a shortcut on the desktop and in the Start menu and, if you
say yes, adds Free Envy to "Open with" for music and video. No administrator rights, Windows
defaults are not taken over. Uninstall.cmd removes exactly that; the folder itself you just delete.

MUSIC
  Open any song: the music screen comes up by itself (cover, spectrum analyser, level meters,
  queue, lyrics from a .lrc file next to the track).
  Tab LIBRARY: the player looks through your disks for music by itself and leaves out system
  sounds, voice notes and game effects. Click RESCAN any time. Press / to search.
  Right-click a track: play it next. Stars: click to rate. SAVE AS PLAYLIST keeps the queue.
  Enter on the empty window plays the whole library, shuffled.
  Nothing is downloaded and nothing is sent anywhere: the player works on your own files.

FILMS
  The video rate is matched to your display, so 24 fps films do not judder.
  n   a wide 2.35:1 film fills a 16:9 screen, faces in the centre stay round
  1-5 deband, 0 off
  A   against halos on local-dimming TVs (HDR), S dark film in SDR
  HDR goes to the display untouched when Windows HDR is on.

IF IT STUTTERS
  Press F1: the frame meter shows whether the picture keeps up.
  Menu (m), group PLAYER, "quality: fast". The choice is remembered.
  The music screen checks itself: on a card that cannot keep up it switches to a plain view.
  Menu (m), group MUSIC, "stage: full view" brings the full one back.

NEURAL UPSCALING AND FRAME INTERPOLATION
  Not in this package: they need VapourSynth, TensorRT and several gigabytes of models, and an
  NVIDIA card. Keys r, u, e, 8, L say so when pressed. The full recipe is in the repository:
  https://github.com/GoldenSample/mpv-god-preset

WHERE THINGS ARE
  portable_config\mpv.conf     settings, commented line by line
  portable_config\input.conf   keys
  portable_config\library\     the music library, ratings and playlists (.m3u8, open anywhere)
  portable_config\state\       remembered choices; delete the folder to start over
  Screenshots (key s) go to the desktop.

CREDITS AND LICENSES
  mpv (GPL), mpv.io. Windows build by shinchiro/mpv-winbuild-cmake.
  Python (PSF license) runs the library scanner.
  Fonts: Days One, Play, DSEG7 Classic (SIL Open Font License), see portable_config\licenses.
  Background photo: see portable_config\licenses\PHOTOS.md.
  NLS principle: sickgreg/Realtime-Superview-Stretch.
  The configs and scripts of Free Envy: public domain (Unlicense).
