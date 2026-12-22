# Voice boost

What both apps do to the sound when voice boost is on: quiet shows and quiet guests
come up to one level, rumble goes, and speech stands out a little. The phone
(`:core:playback`, `VoiceBoost`) and the Mac (`SonicPlayback`, `VoiceBoost`) compute
the same thing, rather than use whatever effects their systems have. `cases.json`
holds tones and what level they should come out at; both apps make and measure them.

## The chain

For every frame (one sample of each channel, from -1 to 1), in this order. The two
filters are the "RBJ cookbook" biquads and run on each channel; from the level on, all
channels share one gain, so the stereo picture stays where it is.

1. **High-pass**, 80 Hz, Q 0.7071: rumble, handling noise, pops.
2. **Presence**, a peaking filter at 3 kHz (0.4 of the sample rate where that is
   less), Q 0.9, +3 dB: where consonants are.
3. **Level.** The mean square over the channels, smoothed with a time constant of
   0.4 s, is the level now. Every 10 ms (the sample rate / 100, rounded) the gain moves
   towards the one that would bring that level to **-18 dBFS**, held between -6 and
   +15 dB: by at most 3 dB a second up and 12 down. Below **-50 dBFS** it is a pause and
   not speech: the gain stays. It is not turned up either in a step in which the level
   fell by more than 0.08 dB: that is what the smoothed level does when the sound stops
   (10.9 dB a second), and otherwise every pause would be turned up by some 3 dB before
   it is below the gate. Between two such steps the gain goes in a straight line.
4. **Limiter.** A frame whose largest sample would pass 0.891 (-1 dBFS) is turned down
   to it at once, and that lets go with a time constant of 0.1 s.

The result does not depend on how the sound is cut into buffers. Turned on or off while
it plays, it is faded in or out over 20 ms, so there is no click; off, the samples
are untouched.

After a seek the filters and the level start afresh and the gain stays: it is the same
show. Another episode starts at 0 dB.

## The cases

`tones` are sines added up, each with its frequency, its level (`dbfs`, of its root
mean square) and the seconds it sounds `from` and `to`; in the second of two channels
they are the same. `level` is the output's level over the last second, within
`tolerance` dB. With voice boost on, no sample of any case passes 0.8913.
